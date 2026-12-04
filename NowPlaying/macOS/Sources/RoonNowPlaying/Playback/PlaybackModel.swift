import AppKit
import Combine
import RoonAPI

@MainActor
final class PlaybackModel: ObservableObject {
    @Published private(set) var cores: [PlaybackChoice] = []
    @Published private(set) var zones: [PlaybackChoice] = []
    @Published private(set) var selectedCoreID: String?
    @Published private(set) var selectedZoneID: String?
    @Published private(set) var status = "Looking for Roon Server…"
    @Published private(set) var isVisible = false
    @Published private(set) var track = PlaybackTrack()

    private struct ZoneReading {
        var zone: RoonZone
        var position: Double?
        var date: Date
        var duration: Double?

        init(_ zone: RoonZone, at date: Date) {
            self.zone = zone
            self.date = date
            position = zone.nowPlaying?.seekPosition ?? zone.seekPosition
            duration = zone.nowPlaying?.length
        }
    }

    private let defaults: UserDefaults
    private var host: RoonExtensionHost?
    private var connections: [String: RoonCoreConnection] = [:]
    private var client: RoonClient?
    private var readings: [String: ZoneReading] = [:]
    private var eventsTask: Task<Void, Never>?
    private var subscriptionTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var imageTask: Task<Void, Never>?
    private var imageKey: String?
    private var gate = PlaybackVisibility()
    private var scheduledDeadline: ContinuousClock.Instant?
    private var savedZones: [String: String] {
        defaults.dictionary(forKey: "ZonesByCore") as? [String: String] ?? [:]
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        selectedCoreID = defaults.string(forKey: "SelectedCore")
        selectedZoneID = selectedCoreID.flatMap { savedZones[$0] }
    }

    func start() {
        guard host == nil else { return }
        do {
            let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true)
                .appendingPathComponent("RoonNowPlaying", isDirectory: true)
            let config = RoonExtension(extensionID: "org.swiftroon.now-playing", displayName: "Roon Now Playing",
                                       displayVersion: "1.0", publisher: "Roon Now Playing", email: "app@example.invalid",
                                       requiredServices: ["com.roonlabs.transport:2", "com.roonlabs.image:1"],
                                       optionalServices: [])
            let host = RoonExtensionHost(configuration: config,
                                         tokenStore: RoonFileTokenStore(url: directory.appendingPathComponent("tokens.json")))
            start(using: host)
        } catch { status = error.localizedDescription }
    }

    func start(using host: RoonExtensionHost) {
        guard self.host == nil else { return }
        self.host = host
        status = "Looking for Roon Server. Enable Roon Now Playing in Settings → Extensions."
        eventsTask = Task { [weak self] in
            let events = await host.events()
            guard !Task.isCancelled else { return }
            await host.startDiscovery()
            for await event in events {
                guard !Task.isCancelled, let self, self.host === host else { break }
                self.handle(event)
            }
        }
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
        let closing = host
        host = nil
        if let closing { Task { await closing.stopDiscovery(); await closing.disconnectAll() } }
        connections.removeAll()
        cores = []
        detach()
        status = "Disconnected"
    }

    func selectCore(_ id: String) {
        guard let connection = connections[id] else { return }
        if selectedCoreID != id {
            selectedCoreID = id
            defaults.set(id, forKey: "SelectedCore")
            selectedZoneID = savedZones[id]
        }
        if client !== connection.client { observe(connection) }
    }

    func selectZone(_ id: String) {
        guard let core = selectedCoreID, readings[id] != nil else { return }
        if selectedZoneID != id { clearPresentation() }
        selectedZoneID = id
        var saved = savedZones
        saved[core] = id
        defaults.set(saved, forKey: "ZonesByCore")
        render()
    }

    private func handle(_ event: RoonHostEvent) {
        switch event {
        case .found(let connection):
            let id = connection.core.coreID
            connections[id] = connection
            cores = choices(connections.mapValues { $0.core.displayName })
            if selectedCoreID == nil || selectedCoreID == id { selectCore(id) }
            else if client == nil { status = "Waiting for the selected Roon Server" }
        case .lost(let connection):
            let id = connection.core.coreID
            guard connections[id]?.client === connection.client else { return }
            connections[id] = nil
            cores = choices(connections.mapValues { $0.core.displayName })
            if client === connection.client {
                detach()
                status = "Selected server disconnected. Waiting to reconnect…"
            }
        case .discoveryFailed(let error), .connectionFailed(_, _, let error):
            if client == nil { status = error.localizedDescription }
        case .paired, .unpaired: break
        }
    }

    private func choices(_ names: [String: String]) -> [PlaybackChoice] {
        names.map { PlaybackChoice(id: $0.key, name: $0.value) }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    private func observe(_ connection: RoonCoreConnection) {
        detach()
        let current = connection.client
        client = current
        status = "Loading zones…"
        subscriptionTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let stream = try await current.subscribeZones()
                    for try await event in stream {
                        guard !Task.isCancelled, let self, self.client === current else { return }
                        self.handle(event)
                    }
                } catch {
                    guard !Task.isCancelled, self?.client === current else { return }
                    self?.status = "Zone subscription interrupted: " + error.localizedDescription
                }
                guard !Task.isCancelled, self?.client === current else { return }
                self?.readings.removeAll()
                self?.zones = []
                self?.clearPresentation()
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    private func handle(_ event: RoonZoneEvent) {
        let now = Date()
        switch event {
        case .subscribed(let snapshot):
            readings = Dictionary(snapshot.map { ($0.id, ZoneReading($0, at: now)) }, uniquingKeysWith: { _, last in last })
        case .changed(let changes):
            for id in changes.removedIDs { readings[id] = nil }
            for zone in changes.added + changes.changed { readings[zone.id] = ZoneReading(zone, at: now) }
            for change in changes.seekChanged {
                if let position = change.seekPosition {
                    readings[change.zoneID]?.position = position
                    readings[change.zoneID]?.date = now
                }
                if let length = change.length { readings[change.zoneID]?.duration = length }
            }
        case .unsubscribed:
            readings.removeAll()
        case .unrecognized: return
        }
        let available = choices(readings.mapValues { $0.zone.displayName })
        if zones != available { zones = available }
        if selectedZoneID == nil, zones.count == 1, let id = zones.first?.id { selectZone(id) }
        else { render() }
    }

    private func render() {
        guard let selectedZoneID, let reading = readings[selectedZoneID] else {
            clearPresentation()
            status = selectedZoneID == nil ? "Select a playback zone" : "Waiting for the selected zone"
            return
        }
        let zone = reading.zone
        let now = zone.nowPlaying
        if now == nil && gate.isVisible && (zone.state == .paused || zone.state == .loading) {
            // Some streams omit metadata while buffering or pausing. Keep the last cover.
            if track.playing {
                track.anchorPosition = track.position(at: reading.date)
                track.positionDate = reading.date
                track.playing = false
            }
        } else {
            let title = now?.threeLine?.line1 ?? now?.twoLine?.line1 ?? now?.oneLine?.line1 ?? ""
            let preserveArt = imageKey == now?.imageKey
            let position = reading.position ?? (preserveArt && track.title == title ? track.position(at: reading.date) : nil)
            track = PlaybackTrack(title: title, artist: now?.threeLine?.line2 ?? now?.twoLine?.line2 ?? "",
                                  album: now?.threeLine?.line3 ?? "", artwork: preserveArt ? track.artwork : nil,
                                  duration: reading.duration.flatMap { $0 > 0 ? $0 : nil }, playing: zone.state == .playing,
                                  anchorPosition: position, positionDate: reading.date)
            loadArtwork(now?.imageKey)
        }
        gate.update(zone.state, now: .now)
        syncVisibility()
        let message = switch zone.state {
        case .playing: "Playing"
        case .paused: "Paused"
        case .loading: "Loading"
        case .stopped: "Stopped"
        case .unknown: "Waiting"
        }
        if status != message { status = message }
    }

    private func syncVisibility() {
        if isVisible != gate.isVisible { isVisible = gate.isVisible }
        guard scheduledDeadline != gate.deadline else { return }
        scheduledDeadline = gate.deadline
        hideTask?.cancel()
        guard let instant = gate.deadline else { return }
        hideTask = Task { [weak self] in
            do { try await Task.sleep(until: instant, clock: .continuous) } catch { return }
            guard let self, self.gate.deadline == instant else { return }
            self.gate.expire(at: .now)
            self.syncVisibility()
        }
    }

    private func loadArtwork(_ key: String?) {
        guard key != imageKey else { return }
        imageTask?.cancel()
        imageKey = key
        guard let key, let client else { return }
        imageTask = Task { [weak self] in
            var delay = 2
            while !Task.isCancelled {
                do {
                    let response = try await client.image(key)
                    guard !Task.isCancelled, let self, self.client === client, self.imageKey == key else { return }
                    if let image = NSImage(data: response.data) {
                        self.track.artwork = image
                        return
                    }
                } catch { if Task.isCancelled { return } }
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                delay = min(60, delay * 2)
            }
        }
    }

    private func detach() {
        subscriptionTask?.cancel()
        subscriptionTask = nil
        client = nil
        readings.removeAll()
        zones = []
        clearPresentation()
    }

    private func clearPresentation() {
        imageTask?.cancel()
        imageTask = nil
        imageKey = nil
        track = PlaybackTrack()
        gate = PlaybackVisibility()
        syncVisibility()
    }
}
