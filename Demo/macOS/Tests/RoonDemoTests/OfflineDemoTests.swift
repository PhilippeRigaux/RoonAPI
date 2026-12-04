import Foundation
import RoonAPI
import Testing
@testable import RoonDemo

private struct DemoTimedOut: Error {}

/// The watchdog closes the transport as well as cancelling the operation. This unblocks any
/// pending protocol replies if the simulator accidentally omits an event.
@MainActor
private func withDemo(_ exercise: @escaping @MainActor @Sendable (RoonClient, DemoCore, DemoProviders) async throws -> Void) async throws {
    let core = DemoCore()
    let providers = DemoProviders()
    try await providers.prepare()
    let client = RoonClient(configuration: DemoWorkspace.configuration, providedServices: providers.services,
                            pairing: RoonPairing(), makeTransport: { _ in core })
    try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask {
            let identity = try await client.connect(host: "offline.invalid", port: 9330)
            #expect(identity.coreID == "offline-core")
            try await exercise(client, core, providers)
        }
        group.addTask {
            try await Task.sleep(for: .seconds(8))
            await core.close()
            throw DemoTimedOut()
        }
        defer { group.cancelAll() }
        try await group.next()
    }
    await client.disconnect()
}

@MainActor @Test func transportControlsOutputsAndQueueShareOneState() async throws {
    try await withDemo { client, _, _ in
        let zones = try await client.getZones()
        let room = try #require(zones.first)
        let output = try #require(room.outputs.first)
        let second = try #require(zones.dropFirst().first?.outputs.first)
        let id = room.id
        var zoneEvents = try await client.subscribeZones().makeAsyncIterator()
        guard case .subscribed(let initial)? = try await zoneEvents.next() else {
            Issue.record("Missing zone snapshot"); return
        }
        #expect(initial.count == zones.count)
        var outputs = try await client.subscribeOutputs().makeAsyncIterator()
        guard case .subscribed? = try await outputs.next() else { Issue.record("Missing output snapshot"); return }
        var queue = RoonQueueSnapshot()
        var updates = try await client.subscribeQueue(zoneOrOutputID: id, maxItemCount: 20).makeAsyncIterator()
        let initialQueue = try #require(try await updates.next())
        try queue.apply(initialQueue)
        let target = try #require(queue.items.dropFirst().first)
        _ = try await client.playFromHere(zoneOrOutputID: id, queueItemID: target.id)
        let delta = try #require(try await updates.next())
        try queue.apply(delta)
        #expect(queue.items.first?.id == target.id)
        try await client.control(.pause, zoneOrOutputID: id)
        try await client.seek(zoneOrOutputID: id, seconds: 42)
        try await client.changeSettings(zoneOrOutputID: id, shuffle: true, autoRadio: true, loop: .loopOne)
        let changedZones = try await client.getZones()
        let changed = try #require(changedZones.first { $0.id == id })
        #expect(changed.nowPlaying?.seekPosition == 42)
        #expect(changed.state == .paused)
        #expect(changed.settings?.shuffle == true)
        try await client.changeVolume(outputID: output.id, value: -24)
        try await client.setMuted(true, outputID: output.id)
        let returnedOutputs = try await client.getOutputs()
        let changedOutput = try #require(returnedOutputs.first { $0.id == output.id })
        #expect(changedOutput.volume?.isMuted == true)
        #expect(changedOutput.volume?.value == -24)
        try await client.standby(outputID: output.id)
        try await client.convenienceSwitch(outputID: output.id)
        try await client.groupOutputs([output.id, second.id])
        let grouped = try await client.getZones()
        #expect(grouped.contains { Set($0.outputs.map(\.id)).isSuperset(of: [output.id, second.id]) })
        try await client.ungroupOutputs([second.id])
        let ungrouped = try await client.getZones()
        let destination = try #require(ungrouped.first { $0.outputs.contains { $0.id == second.id } })
        try await client.transferZone(from: id, to: destination.id)
        let final = try await client.getZones()
        #expect(final.first { $0.id == destination.id }?.nowPlaying?.twoLine?.line1 == target.twoLine?.line1)
    }
}

@MainActor @Test func searchAndBrowseActionsUpdateTransportAndDecodeArtwork() async throws {
    try await withDemo { client, _, _ in
        let zones = try await client.getZones()
        let zone = try #require(zones.first)
        _ = try await client.browse(hierarchy: .search, popAll: true)
        let prompts = try await client.load(hierarchy: .search)
        let search = try #require(prompts.items.first { $0.inputPrompt != nil }?.itemKey)
        _ = try await client.browse(hierarchy: .search, itemKey: search, input: "Tidal")
        let results = try await client.load(hierarchy: .search)
        let album = try #require(results.items.first)
        let key = try #require(album.imageKey)
        let png = try await client.image(key, scale: .fit, width: 64, height: 64, format: .png)
        #expect(png.data.starts(with: [137, 80, 78, 71]))
        #expect(png.contentType == "image/png")
        let jpeg = try await client.imageViaHTTP(key, scale: .fit, width: 64, height: 64,
                                                 format: .jpeg, session: DemoArtworkProtocol.session)
        #expect(jpeg.contentType == "image/jpeg")
        #expect(jpeg.data.starts(with: [0xFF, 0xD8]))
        _ = try await client.browse(hierarchy: .search, itemKey: album.itemKey)
        let tracks = try await client.load(hierarchy: .search)
        let track = try #require(tracks.items.first)
        _ = try await client.browse(hierarchy: .search, itemKey: track.itemKey)
        let actions = try await client.load(hierarchy: .search)
        let play = try #require(actions.items.first { $0.title == "Play Now" })
        let result = try await client.browse(hierarchy: .search, itemKey: play.itemKey, zoneOrOutputID: zone.id)
        #expect(result.action == .message)
        let nowPlaying = try await client.getZones().first { $0.id == zone.id }?.nowPlaying
        #expect(nowPlaying?.twoLine?.line1 == track.title)
    }
}

@MainActor @Test func offlineAudioRunsAnEntireSessionWithoutFetchingTheMediaURL() async throws {
    try await withDemo { client, _, _ in
        let zones = try await client.getZones()
        let zone = try #require(zones.first)
        var lifecycle = try await client.beginAudioInputSession(zoneID: zone.id, displayName: "Test radio").makeAsyncIterator()
        let began = try #require(try await lifecycle.next())
        let id = try #require(began.sessionID)
        #expect(began.kind == .sessionBegan)
        let unreachableURL = try #require(URL(string: "https://audio.invalid/radio"))
        var playback = try await client.playAudioInput(sessionID: id, mediaURL: unreachableURL).makeAsyncIterator()
        let playing = try #require(try await playback.next())
        #expect(playing.kind == .playing)
        let track = RoonAudioInputTrackInfo(oneLine: .init(line1: "Local broadcast"))
        let trackResult = try await client.updateAudioInputTrackInfo(sessionID: id, info: track)
        #expect(trackResult.isComplete && trackResult.kind.rawValue == "TrackInfoUpdated")
        let controlResult = try await client.updateAudioInputTransportControls(sessionID: id, controls: .init(isNextAllowed: true))
        #expect(controlResult.isComplete && controlResult.kind.rawValue == "ControlsUpdated")
        let clear = try await client.clearAudioInput(sessionID: id, slot: .play)
        #expect(clear.isComplete && clear.kind == .cleared)
        let end = try await client.endAudioInputSession(sessionID: id)
        #expect(end.kind == .success)
        let terminal = try #require(try await lifecycle.next())
        #expect(terminal.kind == .sessionEnded && terminal.isComplete)
    }
}

@MainActor @Test func serverCallsTheActualExtensionProviders() async throws {
    try await withDemo { _, core, providers in
        func send(_ method: String, _ body: [String: RoonJSONValue] = [:]) async throws -> RoonResponse {
            var replies = try await core.invoke("com.roonlabs." + method, body: body).makeAsyncIterator()
            return try #require(try await replies.next())
        }
        for query in ["ping:1/ping", "pairing:1/get_pairing", "pairing:1/pair", "settings:1/get_settings", "sourcecontrol:1/get_all", "volumecontrol:1/get_all"] {
            let response = try await send(query)
            #expect(response.name == "Success")
        }
        let subKey: [String: RoonJSONValue] = ["subscription_key": .string("qa")]
        var status = try await core.invoke("com.roonlabs.status:1/subscribe_status", body: subKey).makeAsyncIterator()
        let initial = try #require(try await status.next())
        #expect(initial.name == "Subscribed")
        let draft: RoonJSONValue = .object(["values": .object(["amplifier_name": .string("")])])
        let rejected = try await send("settings:1/save_settings", ["settings": draft, "is_dry_run": .bool(true)])
        #expect(rejected.name == "NotValid")
        let edited: RoonJSONValue = .object(["values": .object(["amplifier_name": .string("Fixture amplifier")])])
        let saved = try await send("settings:1/save_settings", ["settings": edited, "is_dry_run": .bool(false)])
        #expect(saved.name == "Success" && providers.amplifierName == "Fixture amplifier")
        let button = try await send("settings:1/button_pressed", ["buttonid": .string("test_amplifier")])
        #expect(button.name == "Success")
        let changed = try #require(try await status.next())
        #expect(changed.name == "Changed")
        let unsub = try await send("status:1/unsubscribe_status", subKey)
        #expect(unsub.name == "Unsubscribed")
        let source = try await send("sourcecontrol:1/standby", ["control_key": .string(DemoProviders.sourceKey)])
        #expect(source.name == "Success" && providers.sourceStatus == .standby)
        let volume = try await send("volumecontrol:1/set_volume", ["control_key": .string(DemoProviders.volumeKey), "mode": .string("absolute"), "value": .number(-22)])
        #expect(volume.name == "Success" && providers.volume == -22)
        let mute = try await send("volumecontrol:1/set_mute", ["control_key": .string(DemoProviders.volumeKey), "mode": .string("on")])
        #expect(mute.name == "Success" && providers.isMuted)
    }
}

@MainActor @Test func workspaceStartsInMemoryWithAnActiveServerAndZone() async throws {
    let workspace = DemoWorkspace()
    workspace.start()
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(5)
    while workspace.selectedZone == nil && clock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(workspace.isDemo)
    #expect(workspace.activeCore?.coreID == "offline-core")
    #expect(workspace.selectedZone != nil)
    #expect(workspace.zones.count >= 2)
    #expect(workspace.events.contains { $0.message.contains("com.roonlabs.registry:1/register") })
    await workspace.shutdown()
    #expect(workspace.client == nil)
}
