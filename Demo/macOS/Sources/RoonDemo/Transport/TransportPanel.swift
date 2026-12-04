import Foundation
import RoonAPI
import SwiftUI

struct TransportPanel: View {
    @EnvironmentObject private var workspace: DemoWorkspace
    @State private var outputs: [String: RoonOutput] = [:]
    @State private var outputID: String?
    @State private var groupPartnerID: String?
    @State private var transferZoneID: String?
    @State private var seekSeconds = ""
    @State private var targetVolume = ""
    @State private var queue = RoonQueueSnapshot()
    @State private var activeQueueScope: QueueScope?
    @State private var activeOutputScope: OutputScope?
    @State private var queueStatus = "Waiting for a zone"
    @State private var outputStatus = "Waiting for a server"
    @State private var queueRestart = 0
    @State private var outputsRestart = 0
    @State private var inspection: String?
    @State private var feedback: Feedback?
    @State private var command: Task<Void, Never>?
    @State private var pendingGlobalAction: GlobalAction?

    private var zone: RoonZone? { workspace.selectedZone }

    private var selectedOutput: RoonOutput? {
        guard let fallback = zone?.outputs.first(where: { $0.id == outputID }) ?? zone?.outputs.first else {
            return nil
        }
        let updated = currentOutputs[fallback.id]
        return updated?.zoneID == fallback.zoneID ? updated : fallback
    }

    private var allOutputs: [RoonOutput] {
        let known = Dictionary(workspace.zones.flatMap(\.outputs).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return known.merging(currentOutputs, uniquingKeysWith: { _, latest in latest }).values.sorted {
            $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
    }

    private var compatibleOutputs: [RoonOutput] {
        guard let selectedOutput else { return [] }
        let compatibleIDs = Set(selectedOutput.canGroupWithOutputIDs ?? [])
        return allOutputs.filter { compatibleIDs.contains($0.id) && $0.zoneID != selectedOutput.zoneID }
    }

    private var transferTargets: [RoonZone] { workspace.zones.filter { $0.id != zone?.id } }

    private var queueScope: QueueScope {
        QueueScope(session: workspace.sessionID, zoneID: workspace.selectedZoneID, revision: queueRestart)
    }

    private var outputScope: OutputScope {
        OutputScope(session: workspace.sessionID, revision: outputsRestart)
    }

    private var currentOutputs: [String: RoonOutput] {
        activeOutputScope == outputScope ? outputs : [:]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                overview
                if let zone {
                    playback(zone)
                    if let output = selectedOutput {
                        outputCard(output)
                    } else {
                        TransportCard("Output", symbol: "speaker.wave.2") {
                            Text("This zone has no outputs.").foregroundStyle(.secondary)
                        }
                    }
                    queueCard(zone)
                    settings(zone)
                    grouping(zone)
                } else {
                    TransportCard("Playback", symbol: "play.circle") {
                        Text(workspace.client == nil ? "Connect to a server to load playback zones." : "Select a zone to control playback.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 850, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .task(id: queueScope) { await observeQueue() }
        .task(id: outputScope) { await observeOutputs() }
        .onChange(of: workspace.sessionID) { _ in
            cancelCommand()
            feedback = nil
            inspection = nil
        }
        .onChange(of: workspace.selectedZoneID) { _ in
            cancelCommand()
            outputID = nil
            groupPartnerID = nil
            transferZoneID = nil
            seekSeconds = ""
            targetVolume = ""
            inspection = nil
        }
        .onChange(of: selectedOutput?.id) { _ in
            targetVolume = ""
            groupPartnerID = nil
        }
        .onDisappear(perform: cancelCommand)
        .confirmationDialog("Apply to all zones?", isPresented: showGlobalConfirmation, presenting: pendingGlobalAction) { action in
            Button(action.rawValue) { runGlobalAction(action) }
        } message: { _ in
            Text("This command applies across the connected server.")
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    perform("Transport snapshots") { client in
                        let zones = try await client.getZones()
                        let outputs = try await client.getOutputs()
                        try Task.checkCancellation()
                        inspection = "\(zones.count) zones · \(outputs.count) outputs"
                    }
                } label: {
                    Label("Refresh Snapshots", systemImage: "arrow.clockwise")
                }
                Button {
                    inspectSelection()
                } label: {
                    Label("Inspect Selection", systemImage: "info.circle")
                }
                .disabled(zone == nil)
                Spacer(minLength: 4)
                Menu("All Zones") {
                    ForEach(GlobalAction.allCases) { action in
                        Button(action.rawValue) {
                            if workspace.isDemo {
                                runGlobalAction(action)
                            } else {
                                pendingGlobalAction = action
                            }
                        }
                    }
                }
                .fixedSize()
            }
            .disabled(workspace.client == nil || command != nil)
            if let inspection {
                Text(inspection).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let feedback {
                Label(feedback.text, systemImage: feedback.layer == .error ? "exclamationmark.circle" : "checkmark.circle")
                    .font(.callout)
                    .foregroundStyle(feedback.layer == .error ? Color.red : Color.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private func playback(_ zone: RoonZone) -> some View {
        TransportCard("Playback", symbol: "play.circle") {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(zone.nowPlaying?.threeLine?.line1 ?? zone.nowPlaying?.oneLine?.line1 ?? "No track playing")
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                    if let detail = zone.nowPlaying?.threeLine?.line2 ?? zone.nowPlaying?.twoLine?.line2 {
                        Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text(playbackState(zone.state)).font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                playbackButton("Previous", icon: "backward.end.fill", command: .previous, zone: zone, available: zone.isPreviousAllowed)
                playbackButton("Play", icon: "play.fill", command: .play, zone: zone, available: zone.isPlayAllowed)
                playbackButton("Pause", icon: "pause.fill", command: .pause, zone: zone, available: zone.isPauseAllowed)
                playbackButton("Play / Pause", icon: "playpause.fill", command: .playPause, zone: zone,
                               available: zone.state == .playing || zone.state == .loading ? zone.isPauseAllowed : zone.isPlayAllowed)
                playbackButton("Stop", icon: "stop.fill", command: .stop, zone: zone, available: zone.state != .stopped)
                playbackButton("Next", icon: "forward.end.fill", command: .next, zone: zone, available: zone.isNextAllowed)
            }
            seekControls(zone)
        }
    }

    private func playbackButton(
        _ title: String, icon: String, command control: RoonTransportControl, zone: RoonZone, available: Bool?
    ) -> some View {
        Button {
            perform(title) { client in try await client.control(control, zoneOrOutputID: zone.id) }
        } label: {
            Label(title, systemImage: icon).labelStyle(.iconOnly).frame(minWidth: 22)
        }
        .accessibilityLabel(title)
        .help(title)
        .disabled(available == false || command != nil)
    }

    private func seekControls(_ zone: RoonZone) -> some View {
        let elapsed = zone.nowPlaying?.seekPosition ?? zone.seekPosition
        let duration = zone.nowPlaying?.length
        return VStack(alignment: .leading, spacing: 6) {
            if let duration, duration.isFinite, duration > 0 {
                ProgressView(value: min(max(elapsed ?? 0, 0), duration), total: duration)
                    .accessibilityLabel("Playback position")
            }
            HStack {
                Text("\(time(elapsed)) / \(time(duration))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button("−15 s") { seek(zone, by: -15) }
                    .help("Seek backward 15 seconds")
                    .disabled(zone.isSeekAllowed == false || command != nil)
                Button("+15 s") { seek(zone, by: 15) }
                    .help("Seek forward 15 seconds")
                    .disabled(zone.isSeekAllowed == false || command != nil)
                TextField("Seconds", text: $seekSeconds)
                    .frame(width: 76)
                    .accessibilityLabel("Playback position in seconds")
                Button("Seek") {
                    guard let seconds = seekTarget(duration) else { return }
                    perform("Seek") { client in try await client.seek(zoneOrOutputID: zone.id, seconds: seconds) }
                }
                .disabled(zone.isSeekAllowed == false || seekTarget(duration) == nil || command != nil)
            }
        }
    }

    private func queueCard(_ zone: RoonZone) -> some View {
        let currentItems = activeQueueScope == queueScope ? queue.items : []
        let status = activeQueueScope == queueScope ? queueStatus : "Subscribing to the queue…"
        return TransportCard("Queue", symbol: "list.bullet") {
            HStack {
                Text(status).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { queueRestart += 1 } label: { Label("Reconnect Queue", systemImage: "arrow.clockwise") }
                    .labelStyle(.iconOnly)
                    .help("Reconnect to the queue subscription")
            }
            if currentItems.isEmpty {
                Text("No queued tracks.").foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(currentItems) { item in
                        queueRow(item, zone: zone)
                        if item.id != currentItems.last?.id { Divider() }
                    }
                }
            }
        }
    }

    private func queueRow(_ item: RoonQueueItem, zone: RoonZone) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.twoLine?.line1 ?? item.oneLine?.line1 ?? "Queue item")
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                if let subtitle = item.twoLine?.line2 {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Text(time(item.length)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Button("Play from Here") {
                perform("Play from Queue") { client in
                    try await client.playFromHere(zoneOrOutputID: zone.id, queueItemID: item.id)
                }
            }
            .disabled(command != nil)
        }
        .padding(.vertical, 7)
    }

    private func outputCard(_ output: RoonOutput) -> some View {
        TransportCard("Output", symbol: "speaker.wave.2") {
            HStack {
                if let zone {
                    Picker("Output", selection: Binding(
                        get: { selectedOutput?.id },
                        set: { outputID = $0 }
                    )) {
                        ForEach(zone.outputs) { item in Text(item.displayName).tag(Optional(item.id)) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 260)
                    .accessibilityLabel("Output")
                }
                Spacer()
                Text(activeOutputScope == outputScope ? outputStatus : "Subscribing to outputs…")
                    .font(.caption).foregroundStyle(.secondary)
                Button { outputsRestart += 1 } label: { Label("Reconnect Outputs", systemImage: "arrow.clockwise") }
                    .labelStyle(.iconOnly)
                    .help("Reconnect to the outputs subscription")
            }
            if let volume = output.volume {
                volumeControls(volume, output: output)
            } else {
                Text("Volume control is unavailable for this output.").foregroundStyle(.secondary)
            }
            sourceControls(output)
        }
    }

    private func volumeControls(_ volume: RoonVolume, output: RoonOutput) -> some View {
        HStack {
            if let value = volume.value {
                let unit = volume.type == "db" ? " dB" : ""
                Text("\(value.formatted(.number.precision(.fractionLength(0...2))))\(unit)")
                    .font(.callout.monospacedDigit())
                    .accessibilityLabel("Current volume")
            }
            Button { stepVolume(output, by: -1) } label: { Label("Lower Volume", systemImage: "speaker.minus") }
                .labelStyle(.iconOnly)
                .help("Lower volume")
            Button { stepVolume(output, by: 1) } label: { Label("Raise Volume", systemImage: "speaker.plus") }
                .labelStyle(.iconOnly)
                .help("Raise volume")
            if volume.type != "incremental" && volume.min != nil && volume.max != nil {
                TextField(volume.type == "db" ? "dB" : "Volume", text: $targetVolume)
                    .frame(width: 66)
                    .accessibilityLabel("Target volume")
                Button("Set Volume") {
                    guard let value = volumeTarget(volume) else { return }
                    changeVolume(output, value: value, mode: .absolute)
                }
                .disabled(volumeTarget(volume) == nil)
            }
            if let isMuted = volume.isMuted {
                Button(isMuted ? "Unmute" : "Mute") {
                    perform(isMuted ? "Unmute Output" : "Mute Output") { client in
                        try await client.setMuted(!isMuted, outputID: output.id)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .disabled(command != nil)
    }

    @ViewBuilder
    private func sourceControls(_ output: RoonOutput) -> some View {
        if let sourceControls = output.sourceControls, !sourceControls.isEmpty {
            ForEach(Array(sourceControls.enumerated()), id: \.offset) { _, source in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.displayName ?? "Source").font(.callout.weight(.medium))
                        if let status = source.status {
                            Text(status.capitalized).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Select Source") {
                        perform("Select Source") { client in
                            try await client.convenienceSwitch(outputID: output.id, controlKey: source.controlKey)
                        }
                    }
                    if source.supportsStandby == true {
                        Button("Standby") {
                            perform("Standby") { client in
                                try await client.standby(outputID: output.id, controlKey: source.controlKey)
                            }
                        }
                        Button("Toggle Standby") {
                            perform("Toggle Standby") { client in
                                try await client.toggleStandby(outputID: output.id, controlKey: source.controlKey)
                            }
                        }
                    }
                }
                .disabled(command != nil)
            }
        }
    }

    private func settings(_ zone: RoonZone) -> some View {
        TransportCard("Playback Settings", symbol: "slider.horizontal.3") {
            HStack(spacing: 16) {
                Toggle("Shuffle", isOn: Binding(
                    get: { zone.settings?.shuffle == true },
                    set: { enabled in
                        perform("Shuffle") { client in try await client.changeSettings(zoneOrOutputID: zone.id, shuffle: enabled) }
                    }
                )).toggleStyle(.switch)
                Toggle("Roon Radio", isOn: Binding(
                    get: { zone.settings?.autoRadio == true },
                    set: { enabled in
                        perform("Roon Radio") { client in try await client.changeSettings(zoneOrOutputID: zone.id, autoRadio: enabled) }
                    }
                )).toggleStyle(.switch)
                Spacer(minLength: 0)
                Menu("Repeat · \(repeatTitle(zone.settings?.loop))") {
                    repeatChoice("Off", mode: .disabled, zone: zone)
                    repeatChoice("All", mode: .loop, zone: zone)
                    repeatChoice("One", mode: .loopOne, zone: zone)
                    repeatChoice("Cycle Mode", mode: .next, zone: zone)
                }
                .fixedSize()
            }
            .disabled(command != nil)
        }
    }

    private func repeatChoice(_ label: String, mode: RoonLoopMode, zone: RoonZone) -> some View {
        Button(label) {
            perform("Repeat") { client in try await client.changeSettings(zoneOrOutputID: zone.id, loop: mode) }
        }
    }

    private func grouping(_ zone: RoonZone) -> some View {
        TransportCard("Grouping & Transfer", symbol: "rectangle.2.swap") {
            HStack {
                Picker("Compatible Output", selection: $groupPartnerID) {
                    Text(compatibleOutputs.isEmpty ? "No compatible output" : "Choose output").tag(nil as String?)
                    ForEach(compatibleOutputs) { output in Text(output.displayName).tag(Optional(output.id)) }
                }
                .frame(maxWidth: 320)
                Button("Group") {
                    guard let output = selectedOutput,
                          let partner = compatibleOutputs.first(where: { $0.id == groupPartnerID }) else { return }
                    perform("Group Outputs") { client in try await client.groupOutputs([output.id, partner.id]) }
                }
                .disabled(!compatibleOutputs.contains { $0.id == groupPartnerID })
                Button("Ungroup Zone") {
                    let ids = zone.outputs.map(\.id)
                    perform("Ungroup Outputs") { client in try await client.ungroupOutputs(ids) }
                }
                .disabled(zone.outputs.count < 2)
                Spacer(minLength: 0)
            }
            HStack {
                Picker("Destination Zone", selection: $transferZoneID) {
                    Text(transferTargets.isEmpty ? "No other zone" : "Choose zone").tag(nil as String?)
                    ForEach(transferTargets) { zone in Text(zone.displayName).tag(Optional(zone.id)) }
                }
                .frame(maxWidth: 320)
                Button("Transfer Playback") {
                    guard let target = transferTargets.first(where: { $0.id == transferZoneID }) else { return }
                    perform("Transfer Playback") { client in try await client.transferZone(from: zone.id, to: target.id) }
                }
                .disabled(!transferTargets.contains { $0.id == transferZoneID })
                Spacer(minLength: 0)
            }
        }
        .disabled(command != nil)
    }

    private func observeOutputs() async {
        guard !Task.isCancelled else { return }
        let scope = outputScope
        activeOutputScope = scope
        outputs.removeAll()
        outputStatus = "Waiting for a server"
        guard let client = workspace.client else { return }
        outputStatus = "Subscribing to outputs…"
        do {
            for try await event in try await client.subscribeOutputs() {
                try Task.checkCancellation()
                guard outputScope == scope else { return }
                switch event {
                case let .subscribed(snapshot):
                    outputs = Dictionary(snapshot.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
                    outputStatus = "Outputs live"
                    workspace.log("Transport subscribed to outputs")
                case let .changed(changes):
                    for id in changes.removedIDs { outputs.removeValue(forKey: id) }
                    for output in changes.added + changes.changed { outputs[output.id] = output }
                case .unsubscribed:
                    outputStatus = "Outputs subscription ended"
                case let .unrecognized(name, _):
                    workspace.log("Transport outputs event: \(name)")
                }
            }
        } catch {
            guard !Task.isCancelled, outputScope == scope else { return }
            outputStatus = "Outputs unavailable"
            reportError("Outputs subscription", error)
        }
    }

    private func observeQueue() async {
        guard !Task.isCancelled else { return }
        let scope = queueScope
        activeQueueScope = scope
        queue = RoonQueueSnapshot()
        queueStatus = "Waiting for a zone"
        guard let client = workspace.client, let zoneID = workspace.selectedZoneID else { return }
        queueStatus = "Subscribing to the queue…"
        do {
            for try await event in try await client.subscribeQueue(zoneOrOutputID: zoneID, maxItemCount: 12) {
                try Task.checkCancellation()
                guard queueScope == scope else { return }
                try queue.apply(event)
                switch event {
                case .subscribed:
                    queueStatus = "Queue live"
                    workspace.log("Transport subscribed to queue")
                case .changed:
                    queueStatus = "Queue live"
                case .unsubscribed:
                    queueStatus = "Queue subscription ended"
                case let .unrecognized(name, _):
                    workspace.log("Transport queue event: \(name)")
                }
            }
        } catch {
            guard !Task.isCancelled, queueScope == scope else { return }
            queueStatus = "Queue unavailable"
            reportError("Queue subscription", error)
        }
    }

    private func inspectSelection() {
        guard let zone else { return }
        let output = selectedOutput
        perform("Inspect Zone") { client in
            let hit = await client.zone(withID: zone.id)
            let matchedZone = await client.zone(matching: zone)
            var matchedOutput: RoonZone?
            var containingZone: RoonZone?
            if let output {
                matchedOutput = await client.zone(matching: output)
                containingZone = await client.zone(containingOutputID: output.id)
            }
            try Task.checkCancellation()
            if let hit, matchedZone?.id == hit.id {
                let outputDetail = if let output, containingZone?.id == hit.id, matchedOutput?.id == hit.id {
                    " · \(output.displayName) is in this zone"
                } else {
                    ""
                }
                inspection = "Live zone index · \(hit.displayName)\(outputDetail)"
            } else {
                inspection = "Waiting for the live zone index."
            }
        }
    }

    private func perform(_ title: String, _ action: @escaping @MainActor (RoonClient) async throws -> Void) {
        guard command == nil, let client = workspace.client else { return }
        let session = workspace.sessionID
        feedback = nil
        command = Task { @MainActor in
            defer {
                if !Task.isCancelled, workspace.sessionID == session { command = nil }
            }
            do {
                try await action(client)
                try Task.checkCancellation()
                guard workspace.sessionID == session else { return }
                feedback = Feedback(text: "\(title) completed", layer: .success)
                workspace.log("Transport · \(title)")
            } catch {
                guard !Task.isCancelled, workspace.sessionID == session else { return }
                reportError(title, error)
            }
        }
    }

    private func cancelCommand() {
        command?.cancel()
        command = nil
        pendingGlobalAction = nil
    }

    private func reportError(_ title: String, _ error: Error) {
        feedback = Feedback(text: "\(title) · \(error.localizedDescription)", layer: .error)
        workspace.log("Transport · \(title) failed · \(error.localizedDescription)")
    }

    private var showGlobalConfirmation: Binding<Bool> {
        Binding(get: { pendingGlobalAction != nil }, set: { if !$0 { pendingGlobalAction = nil } })
    }

    private func runGlobalAction(_ action: GlobalAction) {
        perform(action.rawValue) { client in
            switch action {
            case .pause: try await client.pauseAll()
            case .mute: try await client.setAllMuted(true)
            case .unmute: try await client.setAllMuted(false)
            }
        }
    }

    private func seek(_ zone: RoonZone, by seconds: Double) {
        perform("Relative Seek") { client in
            try await client.seek(zoneOrOutputID: zone.id, seconds: seconds, mode: .relative)
        }
    }

    private func seekTarget(_ duration: Double?) -> Double? {
        guard let target = number(seekSeconds), target >= 0 else { return nil }
        if let duration, duration > 0, target > duration { return nil }
        return target
    }

    private func stepVolume(_ output: RoonOutput, by value: Double) {
        let mode: RoonVolumeMode = output.volume?.type == "incremental" ? .relative : .relativeStep
        changeVolume(output, value: value, mode: mode)
    }

    private func changeVolume(_ output: RoonOutput, value: Double, mode: RoonVolumeMode) {
        perform("Change Volume") { client in
            try await client.changeVolume(outputID: output.id, value: value, mode: mode)
        }
    }

    private func volumeTarget(_ volume: RoonVolume) -> Double? {
        guard let target = number(targetVolume), let defaultMin = volume.min, let defaultMax = volume.max else { return nil }
        let minimum = max(defaultMin, volume.hardLimitMin ?? defaultMin)
        let maximum = min(defaultMax, volume.hardLimitMax ?? defaultMax, volume.softLimit ?? defaultMax)
        return target >= minimum && target <= maximum ? target : nil
    }

    private func number(_ entry: String) -> Double? {
        let input = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (try? Double(input, format: .number)) ?? Double(input)
        return value?.isFinite == true ? value : nil
    }

    private func time(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, (0...Double(Int32.max)).contains(seconds) else { return "—" }
        let whole = Int(seconds)
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    private func playbackState(_ state: RoonPlaybackState) -> String {
        switch state {
        case .playing: "Playing"
        case .paused: "Paused"
        case .loading: "Loading"
        case .stopped: "Stopped"
        case let .unknown(name): name.capitalized
        }
    }

    private func repeatTitle(_ mode: String?) -> String {
        switch mode {
        case "loop": "All"
        case "loop_one": "One"
        case "disabled": "Off"
        default: "Unknown"
        }
    }

    private struct QueueScope: Hashable {
        let session: UUID
        let zoneID: String?
        let revision: Int
    }

    private struct OutputScope: Hashable {
        let session: UUID
        let revision: Int
    }

    private struct Feedback {
        enum Layer { case error, success }
        let text: String
        let layer: Layer
    }

    private enum GlobalAction: String, CaseIterable, Identifiable {
        case pause = "Pause All"
        case mute = "Mute All"
        case unmute = "Unmute All"

        var id: String { rawValue }
    }
}

private struct TransportCard<Content: View>: View {
    let title: String
    let symbol: String
    let content: Content

    init(_ title: String, symbol: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(.quaternary)
                .allowsHitTesting(false)
        }
    }
}
