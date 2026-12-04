import Foundation
import Testing
@testable import RoonAPI

private let output = """
{
  "output_id": "output-1",
  "zone_id": "zone-1",
  "display_name": "DAC",
  "can_group_with_output_ids": ["output-2"],
  "source_controls": [{
    "control_key": "1", "display_name": "USB", "status": "selected", "supports_standby": true
  }],
  "volume": {"type": "db", "value": -40.5, "min": -80, "max": 0, "step": 0.5, "is_muted": false,
             "hard_limit_min": -65.5, "hard_limit_max": -10, "soft_limit": -22.5,
             "limits": {"example_limit": -3.25}}
}
"""

private let outputChanges = """
{
  "outputs_changed": [{
    "output_id": "output-2",
    "zone_id": "zone-1",
    "display_name": "Receiver",
    "state": "future_state",
    "volume": {"type": "incremental"}
  }],
  "outputs_removed": ["former-output"]
}
"""

private let zone = """
{
  "zone_id": "zone-1",
  "display_name": "Studio 🎵",
  "state": "playing",
  "is_seek_allowed": true,
  "queue_items_remaining": 3,
  "queue_time_remaining": 302,
  "settings": {"shuffle": false, "loop": "loop_one", "auto_radio": true},
  "outputs": [\(output)],
  "now_playing": {
    "seek_position": 30, "length": 166, "image_key": "image-1", "artist_image_keys": ["artist-art"],
    "three_line": {"line1": "Title", "line2": "Artist", "line3": "Album"}
  },
  "future_field": true
}
"""

@Test func transportZoneSnapshotsAndSeekChanges() async throws {
    let socket = TransportFixture()
    let client = makeTransportClient(socket)
    try await client.connect(host: "127.0.0.1", port: 9100)

    let zones = try await client.getZones()
    let current = try #require(zones.first)
    #expect(current.id == "zone-1")
    #expect(zones.zone(withID: "zone-1") == current)
    #expect(zones.zone(containingOutputID: "output-1") == current)
    #expect(zones.zone(containingOutputID: "unknown") == nil)
    #expect(zones.zone(matching: current) == current)
    let firstOutput = try #require(current.outputs.first)
    #expect(zones.zone(matching: firstOutput) == current)
    #expect(current.displayName == "Studio 🎵")
    #expect(current.state == .playing)
    #expect(current.nowPlaying?.threeLine?.line3 == "Album")
    #expect(current.nowPlaying?.imageKey == "image-1")
    #expect(current.nowPlaying?.artistImageKeys == ["artist-art"])
    #expect(current.outputs.first?.volume?.value == -40.5)
    #expect(current.outputs.first?.volume?.hardLimitMin == -65.5)
    #expect(current.outputs.first?.volume?.hardLimitMax == -10)
    #expect(current.outputs.first?.volume?.softLimit == -22.5)
    #expect(current.outputs.first?.volume?.limits == .object(["example_limit": .number(-3.25)]))
    #expect(current.outputs.first?.sourceControls?.first?.controlKey == "1")
    #expect(current.settings?.autoRadio == true)

    let stream = try await client.subscribeZones()
    var events = stream.makeAsyncIterator()
    #expect(try await events.next() == .subscribed(zones))
    guard case let .changed(delta) = try await events.next() else {
        Issue.record("Expected an incremental change")
        return
    }
    #expect(delta.seekChanged.first?.seekPosition == 31.5)
    #expect(delta.seekChanged.first?.queueTimeRemaining == 300)
    #expect(delta.removedIDs == ["former-zone"])
    #expect(delta.changed.isEmpty)
    #expect(delta.added.isEmpty)
    await client.disconnect()
}

@Test(.timeLimit(.minutes(1)))
func transportMaintainsZoneLookupsAcrossConcurrentSubscriptionsAndReconnect() async throws {
    let first = TransportFixture(publishDefaultZoneDelta: false)
    let second = TransportFixture(publishDefaultZoneDelta: false)
    let client = makeTransportClient { $0.port == 9100 ? first : second }
    try await client.connect(host: "127.0.0.1", port: 9100)

    #expect(await client.zone(withID: "zone-1") == nil)
    let stream = try await client.subscribeZones()
    var events = stream.makeAsyncIterator()
    let initial = try await events.next()
    guard case let .subscribed(zones) = initial, let originalZone = zones.first,
          let originalOutput = originalZone.outputs.first else {
        Issue.record("Expected an initial zones snapshot")
        return
    }
    #expect(await client.zone(withID: "zone-1") == originalZone)
    #expect(await client.zone(containingOutputID: "output-1") == originalZone)
    #expect(await client.zone(matching: originalZone) == originalZone)
    #expect(await client.zone(matching: originalOutput) == originalZone)

    let temporaryZone = #"{"zone_id":"temporary","display_name":"Temporary","state":"stopped","outputs":[]}"#
    let updatedZone = zone.replacingOccurrences(of: "Studio 🎵", with: "New Studio")
    try await first.publishZones(sender: 0, body: """
    {
      "zones_added": [\(temporaryZone)],
      "zones_changed": [\(updatedZone)],
      "zones_seek_changed": [{"zone_id":"zone-1","seek_position":53,"queue_time_remaining":275}]
    }
    """)
    guard case .changed = try await events.next() else {
        Issue.record("Expected a zone delta")
        return
    }
    let updated = await client.zone(withID: "zone-1")
    #expect(updated?.displayName == "New Studio")
    #expect(updated?.seekPosition == 53)
    #expect(updated?.nowPlaying?.seekPosition == 53)
    #expect(updated?.queueTimeRemaining == 275)
    #expect(await client.zone(withID: "temporary") != nil)
    #expect(await client.zone(matching: originalZone) == updated)

    // A second subscription receives an independent snapshot. Its termination exposes
    // the most recent state of the subscription that is still active.
    let raw = try await client.subscribe("com.roonlabs.transport:2/subscribe_zones")
    var rawEvents = raw.makeAsyncIterator()
    #expect(try await rawEvents.next()?.name == "Subscribed")
    #expect(await client.zone(matching: originalOutput) == originalZone)
    try await first.completeZones(sender: 1)
    #expect(try await rawEvents.next()?.name == "Unsubscribed")
    #expect(await client.zone(matching: originalOutput) == updated)

    try await first.publishZones(sender: 0, body: #"{"zones_removed":["temporary","zone-1"]}"#)
    guard case .changed = try await events.next() else {
        Issue.record("Expected a removal delta")
        return
    }
    #expect(await client.zone(withID: "temporary") == nil)
    #expect(await client.zone(containingOutputID: "output-1") == nil)

    // Leave an unread delta in the typed stream, then reconnect before consuming it.
    // A queued old event can still be read but must never rebuild the current index.
    try await first.publishZones(sender: 0, body: "{\"zones_added\":[\(temporaryZone)]}")
    try await client.pauseAll() // Requests serialize behind earlier messages in the fixture.
    #expect(await client.zone(withID: "temporary") != nil)
    await client.disconnect()
    #expect(await client.zone(withID: "temporary") == nil)
    try await client.connect(host: "127.0.0.1", port: 9200)
    guard case .changed = try await events.next() else {
        Issue.record("Expected the buffered zone delta from the old session")
        return
    }
    #expect(await client.zone(withID: "temporary") == nil)
    #expect(await client.zone(withID: "zone-1") == nil)
    let fresh = try await client.subscribeZones()
    var freshEvents = fresh.makeAsyncIterator()
    _ = try await freshEvents.next()
    #expect(await client.zone(withID: "zone-1") == originalZone)
    await client.disconnect()
}

@Test func transportDecodesOutputDeltasAndFuturePlaybackStates() async throws {
    let socket = TransportFixture()
    let client = makeTransportClient(socket)
    try await client.connect(host: "127.0.0.1", port: 9100)

    let outputs = try await client.getOutputs()
    #expect(outputs.first?.volume?.step == 0.5)
    let stream = try await client.subscribeOutputs()
    var events = stream.makeAsyncIterator()
    #expect(try await events.next() == .subscribed(outputs))
    guard case let .changed(delta) = try await events.next() else {
        Issue.record("Expected an incremental change")
        return
    }
    #expect(delta.added.isEmpty)
    #expect(delta.removedIDs == ["former-output"])
    #expect(delta.changed.first?.state == .unknown("future_state"))
    #expect(delta.changed.first?.volume?.type == "incremental")
    #expect(delta.changed.first?.volume?.value == nil)
    #expect(try await events.next() == .unsubscribed)
    #expect(try await events.next() == nil)
    await client.disconnect()
}

@Test func transportCommandsUseRoonServiceNamesAndArguments() async throws {
    let socket = TransportFixture()
    let client = makeTransportClient(socket)
    try await client.connect(host: "127.0.0.1", port: 9100)

    try await client.control(.playPause, zoneOrOutputID: "zone-1")
    try await client.seek(zoneOrOutputID: "zone-1", seconds: -4.5, mode: .relative)
    try await client.changeVolume(outputID: "output-1", value: -3, mode: .relativeStep)
    try await client.changeSettings(zoneOrOutputID: "zone-1", shuffle: false, loop: .loopOne)
    try await client.standby(outputID: "output-1")
    try await client.transferZone(from: "zone-1", to: "output-2")
    try await client.setMuted(true, outputID: "output-1")
    try await client.setAllMuted(false)
    try await client.pauseAll()

    let commands = await socket.commands
    #expect(commands.map(\.name) == [
        "com.roonlabs.transport:2/control",
        "com.roonlabs.transport:2/seek",
        "com.roonlabs.transport:2/change_volume",
        "com.roonlabs.transport:2/change_settings",
        "com.roonlabs.transport:2/standby",
        "com.roonlabs.transport:2/transfer_zone",
        "com.roonlabs.transport:2/mute",
        "com.roonlabs.transport:2/mute_all",
        "com.roonlabs.transport:2/pause_all",
    ])
    let expectedArguments = [
        ["zone_or_output_id": "zone-1", "control": "playpause"],
        ["zone_or_output_id": "zone-1", "how": "relative", "seconds": -4.5],
        ["output_id": "output-1", "how": "relative_step", "value": -3],
        ["zone_or_output_id": "zone-1", "shuffle": false, "loop": "loop_one"],
        ["output_id": "output-1"],
        ["from_zone_or_output_id": "zone-1", "to_zone_or_output_id": "output-2"],
        ["output_id": "output-1", "how": "mute"],
        ["how": "unmute"],
    ] as [[String: Any]]
    for (command, arguments) in zip(commands, expectedArguments) {
        let body = try #require(command.body)
        let actualArguments = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(NSDictionary(dictionary: actualArguments).isEqual(to: arguments))
    }
    #expect(commands.last?.body == nil)
    await client.disconnect()
}

@Test(.timeLimit(.minutes(1)))
func transportQueueSnapshotDeltaPlaybackAndCancellation() async throws {
    let socket = TransportFixture()
    let client = makeTransportClient(socket)
    try await client.connect(host: "127.0.0.1", port: 9100)

    let stream = try await client.subscribeQueue(zoneOrOutputID: "output-1", maxItemCount: 10)
    var events = stream.makeAsyncIterator()
    var queue = RoonQueueSnapshot()
    guard let snapshot = try await events.next(), case .subscribed = snapshot,
          let changes = try await events.next(), case .changed = changes else {
        Issue.record("Expected an initial queue and incremental changes")
        return
    }

    try queue.apply(snapshot)
    #expect(queue.items.map(\.id) == [100, 200])
    #expect(queue.items.first?.twoLine?.line2 == "Artist")
    try queue.apply(changes)
    #expect(queue.items.map(\.id) == [300, 200])
    #expect(throws: RoonQueueError.invalidChangeIndex) {
        try queue.apply(.changed([.remove(index: 0, count: 1), .remove(index: 1, count: 1)]))
    }
    #expect(queue.items.map(\.id) == [300, 200])

    let selected = try #require(queue.items.first)
    try await client.playFromHere(zoneOrOutputID: "output-1", queueItemID: selected.id)

    let waiting = Task {
        var updates = stream.makeAsyncIterator()
        return try await updates.next()
    }
    waiting.cancel()
    _ = try await waiting.value

    let commands = try await socket.waitForCommands(3)
    #expect(commands.map(\.name) == [
        "com.roonlabs.transport:2/subscribe_queue",
        "com.roonlabs.transport:2/play_from_here",
        "com.roonlabs.transport:2/unsubscribe_queue",
    ])
    let subscription = try arguments(in: commands[0])
    let subscriptionKey = try #require(subscription["subscription_key"] as? Int)
    #expect(subscription["zone_or_output_id"] as? String == "output-1")
    #expect(subscription["max_item_count"] as? Int == 10)
    let play = try arguments(in: commands[1])
    #expect(play["queue_item_id"] as? Int == 300)
    #expect(play["zone_or_output_id"] as? String == "output-1")
    #expect(try arguments(in: commands[2])["subscription_key"] as? Int == subscriptionKey)
    #expect(commands[2].requestID != commands[0].requestID)
    await client.disconnect()
}

private func arguments(in request: MOOMessage) throws -> [String: Any] {
    let body = try #require(request.body)
    return try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
}

private func makeTransportClient(_ socket: TransportFixture) -> RoonClient {
    makeTransportClient { _ in socket }
}

private func makeTransportClient(
    _ makeTransport: @escaping @Sendable (URL) -> any RoonWebSocketTransport
) -> RoonClient {
    RoonClient(configuration: RoonExtension(
        extensionID: "org.example.transport-test",
        displayName: "Transport Test",
        displayVersion: "1",
        publisher: "Example",
        email: "example@example.org"
    ), makeTransport: makeTransport)
}

private actor TransportFixture: RoonWebSocketTransport {
    private let replies = AsyncThrowingStream<Data, Error>.makeStream()
    private let publishDefaultZoneDelta: Bool
    private var zoneSubscriptions: [MOOMessage] = []
    private(set) var commands: [MOOMessage] = []

    init(publishDefaultZoneDelta: Bool = true) {
        self.publishDefaultZoneDelta = publishDefaultZoneDelta
    }

    func publishZones(sender: Int, body: String) throws {
        try #require(zoneSubscriptions.indices.contains(sender))
        try reply(to: zoneSubscriptions[sender], kind: .continue, name: "Changed", body: body)
    }

    func completeZones(sender: Int) throws {
        try #require(zoneSubscriptions.indices.contains(sender))
        try reply(to: zoneSubscriptions[sender], kind: .complete, name: "Unsubscribed")
    }

    func waitForCommands(_ count: Int) async throws -> [MOOMessage] {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while commands.count < count, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(commands.count >= count)
        return commands
    }

    func send(_ message: Data) throws {
        let request = try MOOMessage(decoding: message)
        switch request.name {
        case "com.roonlabs.registry:1/info":
            try reply(to: request, kind: .complete, name: "Success", body: #"{"core_id":"core"}"#)
        case "com.roonlabs.registry:1/register":
            try reply(to: request, kind: .continue, name: "Registered",
                      body: #"{"core_id":"core","display_name":"Core","token":"test-token"}"#)
        case "com.roonlabs.transport:2/get_zones":
            try reply(to: request, kind: .complete, name: "Success", body: "{\"zones\":[\(zone)]}")
        case "com.roonlabs.transport:2/get_outputs":
            try reply(to: request, kind: .complete, name: "Success", body: "{\"outputs\":[\(output)]}")
        case "com.roonlabs.transport:2/subscribe_zones":
            zoneSubscriptions.append(request)
            try reply(to: request, kind: .continue, name: "Subscribed", body: "{\"zones\":[\(zone)]}")
            guard publishDefaultZoneDelta else { return }
            try reply(to: request, kind: .continue, name: "Changed", body: """
            {
              "zones_removed": ["former-zone"],
              "zones_seek_changed": [{"zone_id":"zone-1","seek_position":31.5,"queue_time_remaining":300}]
            }
            """)
        case "com.roonlabs.transport:2/subscribe_outputs":
            try reply(to: request, kind: .continue, name: "Subscribed", body: "{\"outputs\":[\(output)]}")
            try reply(to: request, kind: .continue, name: "Changed", body: outputChanges)
            try reply(to: request, kind: .complete, name: "Unsubscribed")
        case "com.roonlabs.transport:2/subscribe_queue":
            commands.append(request)
            try reply(to: request, kind: .continue, name: "Subscribed", body: """
            {"items":[
              {"queue_item_id":100,"length":203,"two_line":{"line1":"First","line2":"Artist"}},
              {"queue_item_id":200,"two_line":{"line1":"Second"}}
            ]}
            """)
            try reply(to: request, kind: .continue, name: "Changed", body: """
            {"changes":[
              {"operation":"remove","index":0,"count":1},
              {"operation":"insert","index":0,"items":[{"queue_item_id":300,"image_key":"art-3"}]}
            ]}
            """)
        case "com.roonlabs.transport:2/unsubscribe_queue":
            commands.append(request)
            try reply(to: request, kind: .complete, name: "Unsubscribed")
        default:
            commands.append(request)
            try reply(to: request, kind: .complete, name: "Success")
        }
    }

    func receive() async throws -> Data {
        var iterator = replies.stream.makeAsyncIterator()
        guard let message = try await iterator.next() else { throw RoonWebSocketError.closed }
        return message
    }

    func close() {
        replies.continuation.finish()
    }

    private func reply(to request: MOOMessage, kind: MOOMessage.Kind, name: String, body: String? = nil) throws {
        let response = MOOMessage(kind: kind, name: name, requestID: request.requestID, body: body.map { Data($0.utf8) })
        replies.continuation.yield(try response.encoded())
    }
}
