import Foundation
import Testing
@testable import RoonAPI

@Test(.timeLimit(.minutes(1)))
func audioInputSessionRoutesAllSixOperationsAndPreservesTerminalReplies() async throws {
    let socket = AudioInputFixture()
    let client = try await connectedAudioInputClient(socket)
    let sessions = try await client.beginAudioInputSession(
        zoneID: "living-room", displayName: "Live input",
        iconURL: URL(string: "http://example.test/brand.png"),
        additionalOptions: ["zone_id": .string("ignored"), "server_option": .bool(true)]
    )
    var sessionEvents = sessions.makeAsyncIterator()
    let started = try #require(try await sessionEvents.next())
    #expect(started.kind == .sessionBegan)
    #expect(!started.isComplete)
    let sessionID = try #require(started.sessionID)
    #expect(sessionID == "audio-1")

    let controls = RoonAudioInputTransportControls(isPreviousAllowed: false, isNextAllowed: true)
    let updatedControls = try await client.updateAudioInputTransportControls(sessionID: sessionID, controls: controls)
    #expect(updatedControls.kind == .init(rawValue: "ControlsUpdated"))
    #expect(updatedControls.isComplete)

    let info = RoonAudioInputTrackInfo(
        isSeekAllowed: false, isPauseAllowed: true,
        imageURL: URL(string: "http://example.test/cover.png"),
        twoLine: RoonDisplayLines(line1: "Café Sessions", line2: "Artist")
    )
    let mediaURL = try #require(URL(string: "http://example.test/audio.flac"))
    let playback = try await client.playAudioInput(
        sessionID: sessionID, mediaURL: mediaURL, type: .track, slot: .next,
        trackID: "track-7", info: info
    )
    var playbackEvents = playback.makeAsyncIterator()
    let playing = try #require(try await playbackEvents.next())
    #expect(playing.kind == .playing)
    #expect(!playing.isComplete)
    let timing = try #require(try await playbackEvents.next())
    #expect(timing.kind == .time)
    #expect(timing.seekPositionMilliseconds == 175_000)
    let ended = try #require(try await playbackEvents.next())
    #expect(ended.kind == .endedNaturally)
    #expect(ended.isComplete)
    #expect(try await playbackEvents.next() == nil)

    let updatedInfo = try await client.updateAudioInputTrackInfo(
        sessionID: sessionID, trackID: "track-7", info: info
    )
    #expect(updatedInfo.kind == .init(rawValue: "TrackInfoUpdated"))
    let cleared = try await client.clearAudioInput(sessionID: sessionID, slot: .next)
    #expect(cleared.kind == .cleared)
    let stopped = try await client.endAudioInputSession(sessionID: sessionID)
    #expect(stopped.isComplete)
    let finished = try #require(try await sessionEvents.next())
    #expect(finished.kind == .sessionEnded)
    #expect(finished.isComplete)
    #expect(try await sessionEvents.next() == nil)

    #expect(await socket.requests.map(\.name) == [
        "com.roonlabs.registry:1/info",
        "com.roonlabs.registry:1/register",
        "com.roonlabs.audioinput:1/begin_session",
        "com.roonlabs.audioinput:1/update_transport_controls",
        "com.roonlabs.audioinput:1/play",
        "com.roonlabs.audioinput:1/update_track_info",
        "com.roonlabs.audioinput:1/clear",
        "com.roonlabs.audioinput:1/end_session"
    ])
    let begin = try await socket.options(for: "begin_session")
    #expect(begin == [
        "zone_id": .string("living-room"), "display_name": .string("Live input"),
        "icon_url": .string("http://example.test/brand.png"), "server_option": .bool(true)
    ])
    let play = try await socket.options(for: "play")
    let expectedInfo = RoonJSONValue.object([
        "is_seek_allowed": .bool(false), "is_pause_allowed": .bool(true),
        "image_url": .string("http://example.test/cover.png"),
        "two_line": .object(["line1": .string("Café Sessions"), "line2": .string("Artist")])
    ])
    #expect(play == [
        "session_id": .string("audio-1"), "media_url": .string("http://example.test/audio.flac"),
        "type": .string("track"), "slot": .string("next"), "track_id": .string("track-7"),
        "info": expectedInfo
    ])
    #expect(try await socket.options(for: "clear") == [
        "session_id": .string("audio-1"), "slot": .string("next")
    ])
    #expect(try await socket.options(for: "update_track_info") == [
        "session_id": .string("audio-1"), "track_id": .string("track-7"), "info": expectedInfo
    ])
    #expect(try await socket.options(for: "update_transport_controls") == [
        "session_id": .string("audio-1"),
        "controls": .object(["is_previous_allowed": .bool(false), "is_next_allowed": .bool(true)])
    ])
    #expect(try await socket.options(for: "end_session") == ["session_id": .string("audio-1")])
    await client.disconnect()
}

@Test(.timeLimit(.minutes(1)))
func audioInputEchoesIntegerSessionIdentifierWithoutConvertingItsJSONType() async throws {
    let identifier: Int64 = 9_007_199_254_740_993
    let wireID = RoonJSONValue.integer(identifier)
    let socket = AudioInputFixture(sessionID: wireID)
    let client = try await connectedAudioInputClient(socket)
    let sessions = try await client.beginAudioInputSession(zoneID: "living-room", displayName: "Live input")
    var sessionEvents = sessions.makeAsyncIterator()
    let sessionID = try #require(try await sessionEvents.next()?.sessionID)
    #expect(sessionID == .integer(identifier))

    let mediaURL = try #require(URL(string: "http://example.test/audio.flac"))
    _ = try await client.playAudioInput(sessionID: sessionID, mediaURL: mediaURL)
    try await client.updateAudioInputTrackInfo(sessionID: sessionID, info: .init())
    try await client.updateAudioInputTransportControls(sessionID: sessionID, controls: .init())
    try await client.clearAudioInput(sessionID: sessionID)
    try await client.endAudioInputSession(sessionID: sessionID)

    for method in ["play", "update_track_info", "update_transport_controls", "clear", "end_session"] {
        #expect(try await socket.options(for: method)["session_id"] == wireID)
    }
    await client.disconnect()
}

@Test(.timeLimit(.minutes(1)))
func audioInputDistinguishesServiceRejectionFromCancellationAndEndSession() async throws {
    let socket = AudioInputFixture()
    let client = try await connectedAudioInputClient(socket)
    let rejected = try await client.beginAudioInputSession(zoneID: "missing", displayName: "Audio")
    var rejectionEvents = rejected.makeAsyncIterator()
    let notFound = try #require(try await rejectionEvents.next())
    #expect(notFound.kind == .zoneNotFound)
    #expect(notFound.sessionID == nil)
    #expect(notFound.isComplete)
    #expect(try await rejectionEvents.next() == nil)

    let live = try await client.beginAudioInputSession(zoneID: "available", displayName: "Audio")
    var events = live.makeAsyncIterator()
    let sessionID = try #require(try await events.next()?.sessionID)
    let waiting = Task {
        var iterator = live.makeAsyncIterator()
        return try await iterator.next()
    }
    waiting.cancel()
    #expect(try await waiting.value == nil)
    _ = try await client.endAudioInputSession(sessionID: sessionID)
    #expect(await socket.requests.suffix(3).map(\.name) == [
        "com.roonlabs.audioinput:1/begin_session", "com.roonlabs.audioinput:1/begin_session",
        "com.roonlabs.audioinput:1/end_session"
    ])
    await client.disconnect()
}

private func connectedAudioInputClient(_ socket: AudioInputFixture) async throws -> RoonClient {
    let extensionInfo = RoonExtension(
        extensionID: "example.audio", displayName: "Audio test", displayVersion: "1",
        publisher: "Example", email: "audio@example.test", requiredServices: [RoonAudioInput.serviceName]
    )
    let client = RoonClient(configuration: extensionInfo) { _ in socket }
    try await client.connect(host: "localhost", port: 9330)
    return client
}

private actor AudioInputFixture: RoonWebSocketTransport {
    private let sessionID: RoonJSONValue
    private(set) var requests: [MOOMessage] = []
    private var receiveWaiter: CheckedContinuation<Data, any Error>?
    private var queuedReplies: [Data] = []
    private var openingRequestID: UInt64?
    private var isClosed = false

    init(sessionID: RoonJSONValue = .string("audio-1")) {
        self.sessionID = sessionID
    }

    func send(_ bytes: Data) throws {
        let request = try MOOMessage(decoding: bytes)
        requests.append(request)
        let id = request.requestID
        switch request.name {
        case "com.roonlabs.registry:1/info":
            try reply(.complete, "Info", id, #"{"core_id":"mock"}"#)
        case "com.roonlabs.registry:1/register":
            try reply(.continue, "Registered", id, #"{"core_id":"mock","display_name":"Mock","token":"token","provided_services":["com.roonlabs.audioinput:1"]}"#)
        case "com.roonlabs.audioinput:1/begin_session":
            if try options(for: "begin_session")["zone_id"] == .string("missing") {
                try reply(.complete, "ZoneNotFound", id)
            } else {
                openingRequestID = id
                let session = try JSONEncoder().encode(["session_id": sessionID])
                try enqueue(MOOMessage(
                    kind: .continue, name: "SessionBegan", requestID: id, body: session
                ).encoded())
            }
        case "com.roonlabs.audioinput:1/play":
            try reply(.continue, "Playing", id)
            try reply(.continue, "Time", id, #"{"seek_position_ms":175000}"#)
            try reply(.complete, "EndedNaturally", id)
        case "com.roonlabs.audioinput:1/clear":
            try reply(.complete, "Cleared", id)
        case "com.roonlabs.audioinput:1/update_track_info":
            try reply(.complete, "TrackInfoUpdated", id)
        case "com.roonlabs.audioinput:1/update_transport_controls":
            try reply(.complete, "ControlsUpdated", id)
        case "com.roonlabs.audioinput:1/end_session":
            if let openingRequestID {
                try reply(.complete, "SessionEnded", openingRequestID)
                self.openingRequestID = nil
            }
            try reply(.complete, "Success", id)
        default:
            try reply(.complete, "InvalidRequest", id)
        }
    }

    func receive() async throws -> Data {
        guard !isClosed else { throw RoonWebSocketError.closed }
        if !queuedReplies.isEmpty { return queuedReplies.removeFirst() }
        return try await withCheckedThrowingContinuation { receiveWaiter = $0 }
    }

    func close() {
        isClosed = true
        receiveWaiter?.resume(throwing: RoonWebSocketError.closed)
        receiveWaiter = nil
    }

    func options(for method: String) throws -> [String: RoonJSONValue] {
        let request = try #require(requests.last { $0.name == "\(RoonAudioInput.serviceName)/\(method)" })
        let body = try #require(request.body)
        return try JSONDecoder().decode([String: RoonJSONValue].self, from: body)
    }

    private func reply(_ kind: MOOMessage.Kind, _ name: String, _ id: UInt64, _ json: String? = nil) throws {
        let body = json.map { Data($0.utf8) }
        try enqueue(MOOMessage(kind: kind, name: name, requestID: id, body: body).encoded())
    }

    private func enqueue(_ reply: Data) {
        if let receiveWaiter {
            self.receiveWaiter = nil
            receiveWaiter.resume(returning: reply)
        } else {
            queuedReplies.append(reply)
        }
    }
}
