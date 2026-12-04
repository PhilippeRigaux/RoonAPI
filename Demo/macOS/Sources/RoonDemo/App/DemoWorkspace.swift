import Foundation
import RoonAPI
import SwiftUI

enum ExplorerMode: String, CaseIterable {
    case demo = "Demo"
    case live = "Live"
}

struct ExplorerEvent: Identifiable {
    let id = UUID()
    let date = Date()
    let message: String
}

/// Records protocol headers. Authorization tokens, settings, and media payloads stay out of the log.
private struct ExplorerTransport: RoonWebSocketTransport {
    let base: any RoonWebSocketTransport
    let record: @Sendable (String) -> Void

    func send(_ message: Data) async throws {
        record("→ " + header(message))
        try await base.send(message)
    }

    func receive() async throws -> Data {
        let message = try await base.receive()
        record("← " + header(message))
        return message
    }

    func close() async { await base.close() }

    private func header(_ message: Data) -> String {
        let prefix = String(decoding: message.prefix(512), as: UTF8.self)
        let header = prefix.components(separatedBy: "\n\n")[0]
        let lines = header.split(separator: "\n")
        guard let first = lines.first, first.hasPrefix("MOO/1 ") else { return "Unrecognized MOO frame" }
        let name = first.dropFirst("MOO/1 ".count)
        let id = lines.dropFirst().first(where: { $0.hasPrefix("Request-Id: ") })
            .flatMap { UInt64($0.dropFirst("Request-Id: ".count)) }
        return String(name) + (id.map { "  #\($0)" } ?? "")
    }
}

@MainActor
final class DemoWorkspace: ObservableObject {
    static let identifier = "org.swiftroon.api-explorer"
    static let configuration = RoonExtension(
        extensionID: identifier, displayName: "Roon API Explorer", displayVersion: "1.0",
        publisher: "Roon API Explorer", email: "demo@example.invalid"
    )

    @Published private(set) var providers = DemoProviders()
    @Published private(set) var mode: ExplorerMode = .demo
    @Published private(set) var client: RoonClient?
    @Published private(set) var demoCore: DemoCore?
    @Published private(set) var connections: [RoonCoreConnection] = []
    @Published private(set) var pairedCoreID: String?
    @Published private(set) var activeCore: RoonCore?
    @Published private(set) var sessionID = UUID()
    @Published private(set) var zones: [RoonZone] = []
    @Published var selectedZoneID: String?
    @Published private(set) var servers: [RoonDiscoveredServer] = []
    @Published private(set) var isScanning = false
    @Published private(set) var isAutoDiscovering = false
    @Published private(set) var connectingEndpoint: String?
    @Published private(set) var events: [ExplorerEvent] = []
    @Published private(set) var issue: String?
    @Published private(set) var ready = false
    @Published var followPairing = true {
        didSet {
            if followPairing {
                activate(connections.first(where: { $0.core.coreID == pairedCoreID }))
            } else if client == nil {
                activate(connections.first)
            }
        }
    }

    var isDemo: Bool { mode == .demo }
    var selectedZone: RoonZone? { zones.first { $0.id == selectedZoneID } }

    private var host: RoonExtensionHost?
    private var generation = UUID()
    private var startTask: Task<Void, Never>?
    private var eventTask: Task<Void, Never>?
    private var connectTask: Task<Void, Never>?
    private var connectID: UUID?
    private var scanTask: Task<Void, Never>?
    private var zoneTask: Task<Void, Never>?
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        switchMode(to: .demo)
    }

    func switchMode(to next: ExplorerMode) {
        let previous = clearSession()
        let id = generation
        mode = next
        servers = []
        issue = nil
        log(next == .demo ? "Opening the local demo." : "Live mode selected.")
        let liveFolder: URL?
        if next == .live {
            do {
                liveFolder = try FileManager.default.url(
                    for: .applicationSupportDirectory, in: .userDomainMask,
                    appropriateFor: nil, create: true
                ).appendingPathComponent(Self.identifier, isDirectory: true)
            } catch {
                providers = DemoProviders()
                if let previous { Task { await previous.stopDiscovery(); await previous.disconnectAll() } }
                report(error)
                return
            }
        } else {
            liveFolder = nil
        }
        let currentProviders = DemoProviders(settingsStore: liveFolder.map {
            RoonConfigurationStore(url: $0.appendingPathComponent("extension-settings.json"))
        })
        providers = currentProviders
        startTask = Task { [self] in
            if let previous { await previous.stopDiscovery(); await previous.disconnectAll() }
            guard id == generation, !Task.isCancelled else { return }
            do {
                try await currentProviders.prepare()
                guard id == generation, !Task.isCancelled else { return }
                let store: any RoonTokenStore
                let pairing: RoonPairing
                let simulator: DemoCore?
                if let folder = liveFolder {
                    store = RoonFileTokenStore(url: folder.appendingPathComponent("tokens.json"))
                    pairing = try RoonPairing(persistingTo: folder.appendingPathComponent("pairing.json"))
                    simulator = nil
                } else {
                    store = RoonMemoryTokenStore()
                    pairing = RoonPairing()
                    simulator = DemoCore()
                }
                demoCore = simulator
                let record: @Sendable (String) -> Void = { [weak self] text in
                    Task { @MainActor in
                        guard let self, self.generation == id else { return }
                        self.log(text)
                    }
                }
                let host = RoonExtensionHost(
                    configuration: Self.configuration, tokenStore: store,
                    providedServices: currentProviders.services, pairing: pairing,
                    makeTransport: { url in
                        let base: any RoonWebSocketTransport
                        if let simulator { base = simulator } else { base = RoonURLSessionWebSocket(url: url) }
                        return ExplorerTransport(base: base, record: record)
                    }
                )
                self.host = host
                let stream = await host.events()
                guard id == generation, !Task.isCancelled else { return }
                eventTask = Task { [weak self] in
                    for await event in stream {
                        guard let self, id == self.generation, !Task.isCancelled else { return }
                        self.handle(event)
                    }
                }
                ready = true
                if next == .demo { connect(to: "offline.invalid", port: 9330) }
            } catch {
                if id == generation { report(error) }
            }
        }
    }

    func connect(to address: String, port: Int) {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, (1...65535).contains(port), let host else { return }
        cancelConnect()
        let id = UUID()
        let generation = self.generation
        connectID = id
        issue = nil
        connectingEndpoint = "\(address):\(port)"
        log("Connecting to " + (connectingEndpoint ?? address))
        connectTask = Task {
            do {
                let connection = try await host.connect(host: address, port: port)
                guard generation == self.generation, connectID == id, !Task.isCancelled else { return }
                add(connection)
                if !followPairing || pairedCoreID == connection.core.coreID { activate(connection) }
            } catch {
                if generation == self.generation, connectID == id, !Task.isCancelled { report(error) }
            }
            if connectID == id {
                connectingEndpoint = nil
                connectTask = nil
                connectID = nil
            }
        }
    }

    func cancelConnect() {
        connectID = nil
        connectTask?.cancel()
        connectTask = nil
        connectingEndpoint = nil
    }

    func scan() {
        guard !isDemo, !isScanning else { return }
        isScanning = true
        issue = nil
        let id = generation
        scanTask = Task {
            do {
                let found = try await RoonDiscovery.discover()
                guard id == generation, !Task.isCancelled else { return }
                servers = found.sorted { ($0.name ?? $0.host) < ($1.name ?? $1.host) }
                log("Network scan found \(servers.count) server(s).")
            } catch {
                if id == generation, !Task.isCancelled { report(error) }
            }
            if id == generation { isScanning = false }
        }
    }

    func setAutoDiscovery(_ enabled: Bool) async {
        guard !isDemo, let host else { return }
        isAutoDiscovering = enabled
        if enabled {
            await host.startDiscovery()
        } else {
            await host.stopDiscovery()
        }
    }

    func selectCore(_ id: String) {
        guard let connection = connections.first(where: { $0.core.coreID == id }) else { return }
        activate(connection)
        followPairing = false
    }

    func disconnectAll() {
        if isDemo {
            switchMode(to: .demo)
        } else {
            // Replace the host so in-flight authorizations and late events cannot repopulate the UI.
            switchMode(to: .live)
        }
    }

    func shutdown() async {
        if let closing = clearSession() {
            await closing.stopDiscovery()
            await closing.disconnectAll()
        }
    }

    func clearIssue() { issue = nil }
    func clearEvents() { events.removeAll() }

    func log(_ message: String) {
        events.insert(ExplorerEvent(message: message), at: 0)
        if events.count > 240 { events.removeLast(events.count - 240) }
    }

    private func report(_ error: any Error) {
        issue = error.localizedDescription
        log("Error · " + error.localizedDescription)
    }

    private func clearSession() -> RoonExtensionHost? {
        generation = UUID()
        startTask?.cancel()
        eventTask?.cancel()
        scanTask?.cancel()
        cancelConnect()
        ready = false
        isAutoDiscovering = false
        isScanning = false
        connections = []
        pairedCoreID = nil
        activate(nil)
        demoCore = nil
        let previous = host
        host = nil
        return previous
    }

    private func add(_ connection: RoonCoreConnection) {
        guard !connections.contains(where: { $0.client === connection.client }) else { return }
        connections.append(connection)
        connections.sort { $0.core.displayName < $1.core.displayName }
    }

    private func handle(_ event: RoonHostEvent) {
        switch event {
        case .found(let connection):
            add(connection)
            if (followPairing && connection.core.coreID == pairedCoreID) || (!followPairing && client == nil) {
                activate(connection)
            }
            log("Registered with " + connection.core.displayName)
        case .lost(let connection):
            connections.removeAll { $0.client === connection.client }
            if client === connection.client {
                let next = followPairing ? connections.first(where: { $0.core.coreID == pairedCoreID }) : connections.first
                activate(next)
            }
            log("Disconnected from " + connection.core.displayName)
        case .paired(let connection):
            pairedCoreID = connection.core.coreID
            if followPairing { activate(connection) }
            log("Paired with " + connection.core.displayName)
        case .unpaired(let connection):
            if pairedCoreID == connection.core.coreID {
                pairedCoreID = nil
                if followPairing { activate(nil) }
            }
            log("Unpaired from " + connection.core.displayName)
        case .connectionFailed(let host, let port, let error):
            log("Connection to \(host):\(port) failed · \(error.localizedDescription)")
            if connectingEndpoint == nil { issue = error.localizedDescription }
        case .discoveryFailed(let error):
            report(error)
        }
    }

    private func activate(_ connection: RoonCoreConnection?) {
        guard client !== connection?.client else { return }
        zoneTask?.cancel()
        sessionID = UUID()
        zones = []
        selectedZoneID = nil
        client = connection?.client
        activeCore = connection?.core
        guard let client else { return }
        let id = sessionID
        zoneTask = Task {
            do {
                let stream = try await client.subscribeZones()
                for try await event in stream {
                    guard sessionID == id, !Task.isCancelled else { return }
                    switch event {
                    case .subscribed(let snapshot): updateZones(snapshot)
                    case .changed(let delta):
                        var updated = zones.filter { !delta.removedIDs.contains($0.id) }
                        for zone in delta.added + delta.changed {
                            updated.removeAll { $0.id == zone.id }
                            updated.append(zone)
                        }
                        for seek in delta.seekChanged {
                            if let index = updated.firstIndex(where: { $0.id == seek.zoneID }),
                               let current = await client.zone(withID: seek.zoneID) {
                                updated[index] = current
                            }
                        }
                        guard sessionID == id, !Task.isCancelled else { return }
                        updateZones(updated)
                    case .unsubscribed: updateZones([])
                    case .unrecognized: break
                    }
                }
            } catch {
                if sessionID == id, !Task.isCancelled { report(error) }
            }
        }
    }

    private func updateZones(_ updated: [RoonZone]) {
        zones = updated.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        if !zones.contains(where: { $0.id == selectedZoneID }) { selectedZoneID = zones.first?.id }
    }
}
