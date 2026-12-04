import Foundation
import RoonAPI
import SwiftUI

@MainActor
struct AudioInputPanel: View {
    @EnvironmentObject private var workspace: DemoWorkspace
    @StateObject private var model = AudioInputSession()
    @State private var displayName = "Explorer Audio Input"
    @State private var iconAddress = ""
    @State private var mediaAddress = ""
    @State private var streamType: StreamType = .channel
    @State private var slot: Slot = .play
    @State private var trackID = ""
    @State private var title = "Live stream"
    @State private var artist = ""
    @State private var artworkAddress = ""
    @State private var allowsSeek = false
    @State private var allowsPause = true
    @State private var allowsPrevious = false
    @State private var allowsNext = false
    @State private var confirmOpen = false

    private enum StreamType: String, CaseIterable, Identifiable {
        case channel = "Channel", track = "Track"
        var id: Self { self }

        var apiValue: RoonAudioInputMediaType { self == .channel ? .channel : .track }
    }

    private enum Slot: String, CaseIterable, Identifiable {
        case play = "Current", next = "Next"
        var id: Self { self }

        var apiValue: RoonAudioInputSlot { self == .play ? .play : .next }
    }

    private struct Context: Equatable {
        let sessionID: UUID
        let zoneID: String?
    }

    private var context: Context {
        Context(sessionID: workspace.sessionID, zoneID: workspace.selectedZoneID)
    }

    private var canOpen: Bool {
        workspace.client != nil && context.zoneID != nil && !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && isURLValidOrEmpty(iconAddress)
    }

    private var trackInfo: RoonAudioInputTrackInfo {
        let display = RoonDisplayLines(line1: title, line2: artist.isEmpty ? nil : artist)
        return RoonAudioInputTrackInfo(
            isSeekAllowed: allowsSeek,
            isPauseAllowed: allowsPause,
            imageURL: webURL(artworkAddress),
            oneLine: RoonDisplayLines(line1: title),
            twoLine: display,
            threeLine: display
        )
    }

    private var trackKey: String? {
        let value = trackID.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                sessionSection
                if let error = model.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                streamSection
                metadataSection
                eventSection
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .frame(maxWidth: 850, alignment: .leading)
        }
        .task(id: context) {
            confirmOpen = false
            model.reset()
            model.report = { [weak logger = workspace] message in logger?.log(message) }
            if workspace.isDemo && mediaAddress.isEmpty {
                mediaAddress = "https://example.test/stream.mp3"
            }
        }
        .onDisappear { model.reset() }
        .confirmationDialog("Open audio input in this zone?", isPresented: $confirmOpen) {
            Button("Open Session") { open() }
        } message: {
            Text("Opening an audio input can take over playback in \(workspace.selectedZone?.displayName ?? "the selected zone").")
        }
    }

    private var sessionSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(model.status, systemImage: model.isOpen ? "waveform.circle.fill" : "waveform.circle")
                        .foregroundStyle(model.isOpen ? Color.accentColor : Color.secondary)
                    Spacer()
                    if model.isOpening {
                        ProgressView().controlSize(.small).accessibilityLabel("Opening audio input session")
                    }
                    if let zone = workspace.selectedZone {
                        Text(zone.displayName).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    TextField("Display Name", text: $displayName)
                        .textFieldStyle(.roundedBorder)
                    TextField("Icon URL (optional)", text: $iconAddress)
                        .textFieldStyle(.roundedBorder)
                }
                .disabled(model.isOpen || model.isOpening)
                HStack {
                    Button("Open Session") {
                        if workspace.isDemo {
                            open()
                        } else {
                            confirmOpen = true
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canOpen || model.isOpen || model.isOpening || model.isSending)

                    Button("End Session") { model.end() }
                        .disabled(!model.isOpen || model.isSending)

                    Spacer()
                    if !isURLValidOrEmpty(iconAddress) {
                        Text("Use an HTTP or HTTPS icon URL.")
                            .foregroundStyle(.red)
                            .font(.caption)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        } label: {
            Label("Audio Session", systemImage: "waveform")
                .font(.headline)
        }
    }

    private var streamSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Media URL", text: $mediaAddress)
                    .textFieldStyle(.roundedBorder)
                Text(workspace.isDemo ? "The demo simulates playback from this URL." : "Use a media URL the Roon Server can reach.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 14) {
                    Picker("Type", selection: $streamType) {
                        ForEach(StreamType.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .fixedSize()
                    Picker("Slot", selection: $slot) {
                        ForEach(Slot.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .fixedSize()
                    Spacer()
                    Button(slot == .play ? "Play" : "Load Next") {
                        guard let url = webURL(mediaAddress) else { return }
                        model.play(
                            url: url,
                            type: streamType.apiValue,
                            slot: slot.apiValue,
                            trackID: trackKey,
                            info: trackInfo
                        )
                    }
                    .disabled(webURL(mediaAddress) == nil || !isURLValidOrEmpty(artworkAddress))
                    Button("Clear Slot") { model.clear(slot: slot.apiValue) }
                }
                .disabled(!model.isOpen || model.isSending)
            }
            .padding(6)
        } label: {
            Label("Media Stream", systemImage: "dot.radiowaves.left.and.right")
                .font(.headline)
        }
    }

    private var metadataSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    TextField("Track Title", text: $title)
                    TextField("Artist", text: $artist)
                }
                HStack {
                    TextField("Track ID (optional)", text: $trackID)
                    TextField("Artwork URL (optional)", text: $artworkAddress)
                }
                HStack(spacing: 14) {
                    Toggle("Seek", isOn: $allowsSeek)
                    Toggle("Pause", isOn: $allowsPause)
                    Spacer()
                    Button("Update Track Info") {
                        model.updateTrack(trackID: trackKey, slot: slot.apiValue, info: trackInfo)
                    }
                    .disabled(!model.isOpen || model.isSending || !isURLValidOrEmpty(artworkAddress))
                }
                Divider()
                HStack(spacing: 14) {
                    Toggle("Previous", isOn: $allowsPrevious)
                    Toggle("Next", isOn: $allowsNext)
                    Spacer()
                    Button("Update Controls") {
                        model.updateControls(.init(isPreviousAllowed: allowsPrevious, isNextAllowed: allowsNext))
                    }
                    .disabled(!model.isOpen || model.isSending)
                }
            }
            .padding(6)
        } label: {
            Label("Track Info & Controls", systemImage: "slider.horizontal.3")
                .font(.headline)
        }
    }

    private var eventSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 7) {
                if let position = model.positionMilliseconds {
                    Text("Position  \((position / 1_000).formatted(.number.precision(.fractionLength(1)))) s")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if model.events.isEmpty {
                    Text("Audio input replies will appear here.").foregroundStyle(.secondary)
                }
                ForEach(model.events) { event in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(event.origin)
                            .foregroundStyle(.secondary)
                            .frame(width: 92, alignment: .leading)
                        Text(event.name).fontWeight(.medium)
                        Spacer(minLength: 3)
                        Text(event.isComplete ? "COMPLETE" : "CONTINUE")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("Audio Events", systemImage: "list.bullet.rectangle")
                .font(.headline)
        }
    }

    private func open() {
        guard canOpen, let client = workspace.client, let zoneID = context.zoneID else { return }
        model.open(
            client,
            zoneID: zoneID,
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            iconURL: webURL(iconAddress)
        )
    }

    private func webURL(_ address: String) -> URL? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = components.host, !host.isEmpty else { return nil }
        return components.url
    }

    private func isURLValidOrEmpty(_ address: String) -> Bool {
        address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || webURL(address) != nil
    }
}

@MainActor
private final class AudioInputSession: ObservableObject {
    struct EventRow: Identifiable {
        let id = UUID()
        let origin: String
        let name: String
        let isComplete: Bool
    }

    private struct Session {
        let client: RoonClient
        let id: RoonAudioInputSessionID
    }

    @Published private var session: Session?
    @Published private(set) var isOpening = false
    @Published private(set) var isSending = false
    @Published private(set) var events: [EventRow] = []
    @Published private(set) var error: String?
    @Published private(set) var positionMilliseconds: Double?

    var report: ((String) -> Void)?
    var isOpen: Bool { session != nil }
    var status: String {
        if isOpening { return "Opening session…" }
        return isOpen ? "Session open" : "No audio session"
    }

    private var generation = UUID()
    private var openingTask: Task<Void, Never>?
    private var commandTask: Task<Void, Never>?
    private var playbackTasks: [RoonAudioInputSlot: Task<Void, Never>] = [:]

    func open(_ client: RoonClient, zoneID: String, displayName: String, iconURL: URL?) {
        guard !isOpening, !isOpen, !isSending else { return }
        generation = UUID()
        let current = generation
        isOpening = true
        error = nil
        positionMilliseconds = nil
        openingTask = Task { [weak self] in
            do {
                let replies = try await client.beginAudioInputSession(
                    zoneID: zoneID,
                    displayName: displayName,
                    iconURL: iconURL
                )
                for try await event in replies {
                    guard let self, self.generation == current, !Task.isCancelled else {
                        // A request sent before the panel closed can still create a session.
                        // Release that session as soon as the Core tells us its identifier.
                        if event.kind == .sessionBegan, let id = event.sessionID {
                            _ = try? await client.endAudioInputSession(sessionID: id)
                            return
                        }
                        if event.isComplete { return }
                        continue
                    }
                    self.receiveSession(event, client: client)
                }
                self?.finishedOpening(generation: current)
            } catch {
                guard let self, self.generation == current, !Task.isCancelled else { return }
                self.finishedOpening(generation: current, error: error)
            }
        }
    }

    func end() {
        command("End") { session in
            try await session.client.endAudioInputSession(sessionID: session.id)
        } after: { model, reply in
            if reply.kind == .sessionEnded || reply.kind == .success || reply.kind == .zoneLost {
                model.closeLocalSession()
            }
        }
    }

    func play(
        url: URL,
        type: RoonAudioInputMediaType,
        slot: RoonAudioInputSlot,
        trackID: String?,
        info: RoonAudioInputTrackInfo
    ) {
        guard let session, !isSending else { return }
        let current = generation
        let origin = slot == .play ? "Play" : "Load Next"
        isSending = true
        error = nil
        if slot == .play { positionMilliseconds = nil }
        playbackTasks[slot]?.cancel()
        playbackTasks[slot] = Task { [weak self] in
            do {
                let replies = try await session.client.playAudioInput(
                    sessionID: session.id, mediaURL: url, type: type, slot: slot, trackID: trackID, info: info
                )
                guard !Task.isCancelled, self?.generation == current else { return }
                self?.isSending = false
                for try await reply in replies {
                    guard let self, !Task.isCancelled, self.generation == current else { return }
                    self.record(reply, origin: origin)
                    if reply.kind == .zoneLost { self.closeLocalSession() }
                }
                guard !Task.isCancelled, self?.generation == current else { return }
                self?.playbackTasks.removeValue(forKey: slot)
            } catch {
                guard let self, !Task.isCancelled, self.generation == current else { return }
                self.isSending = false
                self.playbackTasks.removeValue(forKey: slot)
                self.showError(error)
            }
        }
    }

    func clear(slot: RoonAudioInputSlot) {
        command("Clear") { session in
            try await session.client.clearAudioInput(sessionID: session.id, slot: slot)
        } after: { model, reply in
            if reply.kind == .cleared || reply.kind == .success {
                model.playbackTasks.removeValue(forKey: slot)?.cancel()
                if slot == .play { model.positionMilliseconds = nil }
            }
        }
    }

    func updateTrack(trackID: String?, slot: RoonAudioInputSlot, info: RoonAudioInputTrackInfo) {
        command("Track Info") { session in
            try await session.client.updateAudioInputTrackInfo(
                sessionID: session.id, trackID: trackID, slot: slot, info: info
            )
        }
    }

    func updateControls(_ controls: RoonAudioInputTransportControls) {
        command("Controls") { session in
            try await session.client.updateAudioInputTransportControls(sessionID: session.id, controls: controls)
        }
    }

    func reset() {
        generation = UUID()
        if let session {
            let report = report
            // Disconnect also releases audio input. This explicit command covers
            // changing panel, window, or zone while the connection stays open.
            Task {
                do {
                    let result = try await session.client.endAudioInputSession(sessionID: session.id)
                    report?("Audio input · \(result.kind.rawValue)")
                } catch {
                    if await session.client.state != .disconnected {
                        report?("Audio input · \(error.localizedDescription)")
                    }
                }
            }
        }
        closeLocalSession(cancelOpening: session != nil || !isOpening)
        commandTask?.cancel()
        commandTask = nil
        isSending = false
        error = nil
        events = []
    }

    private func receiveSession(_ event: RoonAudioInputEvent, client: RoonClient) {
        record(event, origin: "Session")
        if event.kind == .sessionBegan {
            isOpening = false
            if let id = event.sessionID {
                session = Session(client: client, id: id)
            } else {
                error = "Roon opened an audio session without a usable session identifier."
            }
        }
        if event.kind == .zoneLost || event.kind == .sessionEnded {
            closeLocalSession()
        }
    }

    private func finishedOpening(generation: UUID, error: Error? = nil) {
        guard self.generation == generation else { return }
        isOpening = false
        openingTask = nil
        if let error { showError(error) }
    }

    private func closeLocalSession(cancelOpening: Bool = true) {
        if cancelOpening { openingTask?.cancel() }
        openingTask = nil
        for task in playbackTasks.values { task.cancel() }
        playbackTasks.removeAll()
        positionMilliseconds = nil
        session = nil
        isOpening = false
        if commandTask == nil { isSending = false }
    }

    private func command(
        _ origin: String,
        send: @escaping (Session) async throws -> RoonAudioInputEvent,
        after: ((AudioInputSession, RoonAudioInputEvent) -> Void)? = nil
    ) {
        guard let session, !isSending else { return }
        let current = generation
        isSending = true
        error = nil
        commandTask = Task { [weak self] in
            defer {
                if let self, self.generation == current {
                    self.commandTask = nil
                    self.isSending = false
                }
            }
            do {
                let reply = try await send(session)
                guard let self, !Task.isCancelled, self.generation == current else { return }
                self.record(reply, origin: origin)
                after?(self, reply)
            } catch {
                guard let self, !Task.isCancelled, self.generation == current else { return }
                self.showError(error)
            }
        }
    }

    private func record(_ event: RoonAudioInputEvent, origin: String) {
        if let position = event.seekPositionMilliseconds {
            positionMilliseconds = position
        }
        if event.kind == .time, events.first?.name == event.kind.rawValue, events.first?.origin == origin { return }
        events.insert(EventRow(origin: origin, name: event.kind.rawValue, isComplete: event.isComplete), at: 0)
        if events.count > 16 { events.removeLast() }
        if event.kind != .time {
            report?("Audio input · \(origin) · \(event.kind.rawValue)")
        }

        let normalCompletion: Set<RoonAudioInputEvent.Kind> = [
            .success, .sessionBegan, .sessionEnded, .cleared, .stoppedByUser, .endedNaturally
        ]
        if event.isComplete, !normalCompletion.contains(event.kind) {
            error = "Roon returned \(event.kind.rawValue)."
        }
    }

    private func showError(_ error: Error) {
        self.error = error.localizedDescription
        report?("Audio input · \(error.localizedDescription)")
    }
}
