import Foundation

/// A registered Core together with the live client for its services.
public struct RoonCoreConnection: Sendable {
    public let core: RoonCore
    public let client: RoonClient
}

public enum RoonHostEvent: Sendable {
    case found(RoonCoreConnection)
    case lost(RoonCoreConnection)
    case paired(RoonCoreConnection)
    case unpaired(RoonCoreConnection)
    case connectionFailed(host: String, port: Int, error: any Error)
    case discoveryFailed(any Error)
}

/// Owns the client connections of one extension across multiple Roon Servers.
public actor RoonExtensionHost {
    private struct Endpoint: Hashable, Sendable {
        let host: String
        let port: Int

        init(_ host: String, _ port: Int) {
            self.host = host.lowercased()
            self.port = port
        }
    }

    private struct Entry {
        let client: RoonClient
        let task: Task<Void, Never>
        var endpoints: Set<Endpoint>
        var serverIDs: Set<String> = []
        var discovered = false
        var connection: RoonCoreConnection?
        var waiters: [UUID: CheckedContinuation<RoonCoreConnection, Error>] = [:]
    }

    private let newClient: @Sendable () -> RoonClient
    private let pairing: RoonPairing?
    private let announcements: @Sendable (@escaping @Sendable () -> Bool) -> AsyncThrowingStream<RoonDiscoveredServer, Error>
    private let queryGate = HostQueryGate()
    private var entries: [UUID: Entry] = [:]
    private var discoveryTask: Task<Void, Never>?
    private var discoveryID: UUID?
    private var pairingTask: Task<Void, Never>?
    private var selectedID: String?
    private var observers: [UUID: AsyncStream<RoonHostEvent>.Continuation] = [:]

    /// Currently available, registered Cores.
    public var connections: [RoonCoreConnection] {
        entries.values.compactMap(\.connection).sorted { $0.core.coreID < $1.core.coreID }
    }

    public private(set) var pairedConnection: RoonCoreConnection?

    public init(
        configuration: RoonExtension, tokenStore: any RoonTokenStore = RoonMemoryTokenStore(),
        providedServices: [any RoonServiceProvider] = [], pairing: RoonPairing? = nil,
        makeTransport: @escaping @Sendable (URL) -> any RoonWebSocketTransport = { RoonURLSessionWebSocket(url: $0) },
        announcements: @escaping @Sendable (@escaping @Sendable () -> Bool) -> AsyncThrowingStream<RoonDiscoveredServer, Error> = {
            RoonDiscovery.announcements(shouldQuery: $0)
        }
    ) {
        self.pairing = pairing
        self.announcements = announcements
        self.newClient = {
            RoonClient(configuration: configuration, tokenStore: tokenStore,
                       providedServices: providedServices, pairing: pairing, makeTransport: makeTransport)
        }
    }

    deinit {
        discoveryTask?.cancel()
        pairingTask?.cancel()
        for entry in entries.values {
            entry.task.cancel()
            for waiter in entry.waiters.values { waiter.resume(throwing: RoonClientError.disconnected) }
            let client = entry.client
            Task { await client.disconnect() }
        }
        for observer in observers.values { observer.finish() }
    }

    /// Replays the current Cores and pairing, then reports subsequent transitions.
    public func events() -> AsyncStream<RoonHostEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<RoonHostEvent>.makeStream()
        continuation.onTermination = { [weak self] _ in Task { await self?.removeObserver(id) } }
        for connection in connections { continuation.yield(.found(connection)) }
        if let pairedConnection { continuation.yield(.paired(pairedConnection)) }
        observers[id] = continuation
        return stream
    }

    /// Listens for announcements, connects once per Core and retries discovery after socket errors.
    public func startDiscovery() {
        guard discoveryTask == nil else { return }
        observePairing()
        let generation = UUID()
        discoveryID = generation
        discoveryTask = Task { [weak self, announcements, queryGate] in
            while !Task.isCancelled {
                do {
                    let stream = announcements { queryGate.enabled }
                    for try await server in stream {
                        guard !Task.isCancelled else { return }
                        await self?.discovered(server, generation: generation)
                    }
                    break
                } catch {
                    guard !Task.isCancelled else { return }
                    await self?.discoveryFailed(error, generation: generation)
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                }
            }
            await self?.discoveryEnded(generation)
        }
    }

    /// Stops automatic connection attempts. Existing connections and pending authorizations stay open.
    public func stopDiscovery() {
        discoveryID = nil
        discoveryTask?.cancel()
        discoveryTask = nil
    }

    /// Connects to a known endpoint. Concurrent callers share the same registration.
    public func connect(host: String, port: Int) async throws -> RoonCoreConnection {
        try Task.checkCancellation()
        observePairing()
        let id = ensureEntry(endpoint: Endpoint(host, port), serverID: nil)
        if let connection = entries[id]?.connection { return connection }
        let waiterID = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                entries[id]?.waiters[waiterID] = continuation
            }
        } onCancel: {
            Task { await self.cancelWaiter(waiterID, entryID: id) }
        }
    }

    /// Closes connections and pending registrations. Stop discovery first to stay disconnected.
    public func disconnectAll() async {
        let closing = Array(entries.keys)
        var clients: [RoonClient] = []
        for id in closing {
            if let entry = removeEntry(id, error: RoonClientError.disconnected) {
                entry.task.cancel()
                clients.append(entry.client)
            }
        }
        await withTaskGroup(of: Void.self) { group in
            for client in clients { group.addTask { await client.disconnect() } }
        }
    }

    private func discovered(_ server: RoonDiscoveredServer, generation: UUID) {
        guard discoveryID == generation else { return }
        _ = ensureEntry(endpoint: Endpoint(server.host, server.port), serverID: server.uniqueID)
    }

    private func discoveryFailed(_ error: any Error, generation: UUID) {
        if discoveryID == generation { publish(.discoveryFailed(error)) }
    }

    private func discoveryEnded(_ generation: UUID) {
        if discoveryID == generation { discoveryTask = nil; discoveryID = nil }
    }

    private func ensureEntry(endpoint: Endpoint, serverID: String?) -> UUID {
        if let id = entries.first(where: { _, entry in
            entry.endpoints.contains(endpoint) || serverID.map(entry.serverIDs.contains) == true
        })?.key {
            if let serverID {
                entries[id]?.serverIDs.insert(serverID)
                entries[id]?.endpoints.insert(endpoint)
                entries[id]?.discovered = true
            }
            return id
        }

        let id = UUID()
        let client = newClient()
        let task = Task { [weak self] in
            do {
                let core = try await client.connect(host: endpoint.host, port: endpoint.port)
                guard await self?.registered(core, id: id) == true else {
                    await client.disconnect()
                    return
                }
                // The initial snapshot also detects a disconnect between register and observe.
                for await state in await client.connectionStates() {
                    if Task.isCancelled || state == .disconnected { break }
                }
                await self?.connectionEnded(id, endpoint: endpoint, error: nil)
            } catch {
                await self?.connectionEnded(id, endpoint: endpoint, error: error)
            }
        }
        var entry = Entry(client: client, task: task, endpoints: [endpoint])
        if let serverID { entry.serverIDs.insert(serverID); entry.discovered = true }
        entries[id] = entry
        return id
    }

    private func registered(_ core: RoonCore, id: UUID) -> Bool {
        guard var entry = entries[id] else { return false }
        // A server can be reached through different interfaces or through a manual endpoint.
        if let existing = entries.first(where: { $0.value.connection?.core.coreID == core.coreID }),
           let connection = existing.value.connection {
            entries[existing.key]?.endpoints.formUnion(entry.endpoints)
            entries[existing.key]?.serverIDs.formUnion(entry.serverIDs)
            entries.removeValue(forKey: id)
            for waiter in entry.waiters.values { waiter.resume(returning: connection) }
            return false
        }
        let connection = RoonCoreConnection(core: core, client: entry.client)
        entry.connection = connection
        for waiter in entry.waiters.values { waiter.resume(returning: connection) }
        entry.waiters.removeAll()
        entries[id] = entry
        publish(.found(connection))
        updatePairedConnection()
        return true
    }

    private func connectionEnded(_ id: UUID, endpoint: Endpoint, error: (any Error)?) {
        guard let entry = removeEntry(id, error: error ?? RoonClientError.disconnected) else { return }
        if entry.connection == nil, let error {
            publish(.connectionFailed(host: endpoint.host, port: endpoint.port, error: error))
        }
    }

    private func removeEntry(_ id: UUID, error: any Error) -> Entry? {
        guard let entry = entries.removeValue(forKey: id) else { return nil }
        for waiter in entry.waiters.values { waiter.resume(throwing: error) }
        if let connection = entry.connection {
            updatePairedConnection()
            publish(.lost(connection))
        }
        return entry
    }

    private func cancelWaiter(_ id: UUID, entryID: UUID) async {
        guard let waiter = entries[entryID]?.waiters.removeValue(forKey: id) else { return }
        waiter.resume(throwing: CancellationError())
        guard let entry = entries[entryID], entry.waiters.isEmpty, !entry.discovered, entry.connection == nil else { return }
        entries.removeValue(forKey: entryID)
        entry.task.cancel()
        await entry.client.disconnect()
    }

    private func observePairing() {
        guard let pairing, pairingTask == nil else { return }
        pairingTask = Task { [weak self] in
            for await event in await pairing.events() {
                if Task.isCancelled { return }
                await self?.pairingChanged(event)
            }
        }
    }

    private func pairingChanged(_ event: RoonPairingEvent) {
        switch event {
        case .paired(let core): selectedID = core.coreID
        case .unpaired(let core):
            if selectedID == core.coreID { selectedID = nil }
        }
        updatePairedConnection()
    }

    private func updatePairedConnection() {
        let next = entries.values.compactMap(\.connection).first { $0.core.coreID == selectedID }
        guard next?.client !== pairedConnection?.client else { return }
        if let pairedConnection { publish(.unpaired(pairedConnection)) }
        pairedConnection = next
        queryGate.setEnabled(next == nil)
        if let next { publish(.paired(next)) }
    }

    private func publish(_ event: RoonHostEvent) {
        for observer in observers.values { observer.yield(event) }
    }

    private func removeObserver(_ id: UUID) { observers.removeValue(forKey: id) }
}

/// The UDP polling thread reads this flag while pairing changes on the host actor.
private final class HostQueryGate: @unchecked Sendable {
    private let lock = NSLock()
    private var value = true
    var enabled: Bool { lock.withLock { value } }
    func setEnabled(_ enabled: Bool) { lock.withLock { value = enabled } }
}
