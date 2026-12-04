import Foundation

/// Identifies the audio input service in required or optional extension services.
public enum RoonAudioInput {
    public static let serviceName = "com.roonlabs.audioinput:1"
}

/// An opaque audio input session identifier. Echo the value returned by Roon
/// to preserve its string or integer representation on the wire.
public enum RoonAudioInputSessionID: Hashable, Sendable, ExpressibleByStringLiteral {
    case string(String)
    case integer(Int64)

    public init(stringLiteral value: String) {
        self = .string(value)
    }

    fileprivate init?(_ value: RoonJSONValue) {
        switch value {
        case .string(let value): self = .string(value)
        case .integer(let value): self = .integer(value)
        default: return nil
        }
    }

    fileprivate var jsonValue: RoonJSONValue {
        switch self {
        case .string(let value): .string(value)
        case .integer(let value): .integer(value)
        }
    }
}

public struct RoonAudioInputMediaType: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let channel = Self(rawValue: "channel")
    public static let track = Self(rawValue: "track")
}

public struct RoonAudioInputSlot: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let play = Self(rawValue: "play")
    public static let next = Self(rawValue: "next")
}

public struct RoonAudioInputTrackInfo: Equatable, Sendable {
    public var isSeekAllowed: Bool?
    public var isPauseAllowed: Bool?
    public var imageURL: URL?
    public var oneLine: RoonDisplayLines?
    public var twoLine: RoonDisplayLines?
    public var threeLine: RoonDisplayLines?
    public var additionalFields: [String: RoonJSONValue]

    public init(
        isSeekAllowed: Bool? = nil,
        isPauseAllowed: Bool? = nil,
        imageURL: URL? = nil,
        oneLine: RoonDisplayLines? = nil,
        twoLine: RoonDisplayLines? = nil,
        threeLine: RoonDisplayLines? = nil,
        additionalFields: [String: RoonJSONValue] = [:]
    ) {
        self.isSeekAllowed = isSeekAllowed
        self.isPauseAllowed = isPauseAllowed
        self.imageURL = imageURL
        self.oneLine = oneLine
        self.twoLine = twoLine
        self.threeLine = threeLine
        self.additionalFields = additionalFields
    }

    fileprivate var fields: [String: RoonJSONValue] {
        additionalFields.merging([
            "is_seek_allowed": isSeekAllowed.map(RoonJSONValue.bool),
            "is_pause_allowed": isPauseAllowed.map(RoonJSONValue.bool),
            "image_url": imageURL.map { .string($0.absoluteString) },
            "one_line": oneLine.map(encodeDisplayLines),
            "two_line": twoLine.map(encodeDisplayLines),
            "three_line": threeLine.map(encodeDisplayLines)
        ].compactMapValues { $0 }) { _, explicit in explicit }
    }
}

private func encodeDisplayLines(_ lines: RoonDisplayLines) -> RoonJSONValue {
    .object([
        "line1": lines.line1.map(RoonJSONValue.string),
        "line2": lines.line2.map(RoonJSONValue.string),
        "line3": lines.line3.map(RoonJSONValue.string)
    ].compactMapValues { $0 })
}

public struct RoonAudioInputTransportControls: Equatable, Sendable {
    public var isPreviousAllowed: Bool?
    public var isNextAllowed: Bool?
    public var additionalFields: [String: RoonJSONValue]

    public init(
        isPreviousAllowed: Bool? = nil,
        isNextAllowed: Bool? = nil,
        additionalFields: [String: RoonJSONValue] = [:]
    ) {
        self.isPreviousAllowed = isPreviousAllowed
        self.isNextAllowed = isNextAllowed
        self.additionalFields = additionalFields
    }

    fileprivate var fields: [String: RoonJSONValue] {
        additionalFields.merging([
            "is_previous_allowed": isPreviousAllowed.map(RoonJSONValue.bool),
            "is_next_allowed": isNextAllowed.map(RoonJSONValue.bool)
        ].compactMapValues { $0 }) { _, explicit in explicit }
    }
}

/// The service returns operation-specific statuses in both CONTINUE and COMPLETE replies.
public struct RoonAudioInputEvent: Sendable {
    public struct Kind: RawRepresentable, Hashable, Sendable {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        public static let sessionBegan = Self(rawValue: "SessionBegan")
        public static let sessionEnded = Self(rawValue: "SessionEnded")
        public static let playing = Self(rawValue: "Playing")
        public static let time = Self(rawValue: "Time")
        public static let paused = Self(rawValue: "Paused")
        public static let stoppedByUser = Self(rawValue: "StoppedUser")
        public static let endedNaturally = Self(rawValue: "EndedNaturally")
        public static let mediaError = Self(rawValue: "MediaError")
        public static let zoneNotFound = Self(rawValue: "ZoneNotFound")
        public static let zoneLost = Self(rawValue: "ZoneLost")
        public static let cleared = Self(rawValue: "Cleared")
        public static let success = Self(rawValue: "Success")
    }

    public let kind: Kind
    public let response: RoonResponse
    /// The decoded JSON object when Roon returned one. The raw body remains available on `response`.
    public let payload: [String: RoonJSONValue]?

    public var isComplete: Bool { response.isComplete }

    public var sessionID: RoonAudioInputSessionID? {
        payload?["session_id"].flatMap(RoonAudioInputSessionID.init)
    }

    public var seekPositionMilliseconds: Double? {
        switch payload?["seek_position_ms"] {
        case .integer(let value): Double(value)
        case .number(let value): value
        default: nil
        }
    }

    fileprivate init(_ response: RoonResponse) {
        self.kind = Kind(rawValue: response.name)
        self.response = response
        self.payload = response.body.flatMap { try? JSONDecoder().decode([String: RoonJSONValue].self, from: $0) }
    }
}

/// A stream of replies to one audio input operation. When Roon completes the request,
/// its terminal reply is the final element. Canceling iteration only stops local observation.
public struct RoonAudioInputEvents: AsyncSequence, Sendable {
    public struct AsyncIterator: AsyncIteratorProtocol {
        fileprivate var base: RoonClient.ResponseStream.Iterator

        public mutating func next() async throws -> RoonAudioInputEvent? {
            try await base.next().map(RoonAudioInputEvent.init)
        }
    }

    fileprivate let responses: RoonClient.ResponseStream

    public func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator(base: responses.makeAsyncIterator())
    }
}

public extension RoonClient {
    /// Opens an audio input session on the chosen zone. Read `sessionID` from the SessionBegan event.
    /// Keep observing this stream for SessionEnded or ZoneLost. Release the zone with endAudioInputSession.
    func beginAudioInputSession(
        zoneID: String,
        displayName: String,
        iconURL: URL? = nil,
        additionalOptions: [String: RoonJSONValue] = [:]
    ) async throws -> RoonAudioInputEvents {
        let body = try audioInputBody(additionalOptions, [
            "zone_id": .string(zoneID),
            "display_name": .string(displayName),
            "icon_url": iconURL.map { .string($0.absoluteString) }
        ])
        return RoonAudioInputEvents(responses: try await requestStream("\(RoonAudioInput.serviceName)/begin_session", body: body))
    }

    /// Stops audio input and releases the session. Use the same client that opened it.
    /// Roon's terminal status is returned as an event.
    @discardableResult
    func endAudioInputSession(sessionID: RoonAudioInputSessionID) async throws -> RoonAudioInputEvent {
        try await audioInputCommand("end_session", sessionID: sessionID)
    }

    /// Asks Roon to fetch a media URL it can reach and returns status updates for that request.
    func playAudioInput(
        sessionID: RoonAudioInputSessionID,
        mediaURL: URL,
        type: RoonAudioInputMediaType = .channel,
        slot: RoonAudioInputSlot = .play,
        trackID: String? = nil,
        info: RoonAudioInputTrackInfo? = nil,
        additionalOptions: [String: RoonJSONValue] = [:]
    ) async throws -> RoonAudioInputEvents {
        let body = try audioInputBody(additionalOptions, [
            "session_id": sessionID.jsonValue,
            "media_url": .string(mediaURL.absoluteString),
            "type": .string(type.rawValue),
            "slot": .string(slot.rawValue),
            "track_id": trackID.map(RoonJSONValue.string),
            "info": info.map { .object($0.fields) }
        ])
        return RoonAudioInputEvents(responses: try await requestStream("\(RoonAudioInput.serviceName)/play", body: body))
    }

    @discardableResult
    func clearAudioInput(
        sessionID: RoonAudioInputSessionID,
        slot: RoonAudioInputSlot? = nil,
        additionalOptions: [String: RoonJSONValue] = [:]
    ) async throws -> RoonAudioInputEvent {
        try await audioInputCommand("clear", sessionID: sessionID, additionalOptions: additionalOptions, [
            "slot": slot.map { .string($0.rawValue) }
        ])
    }

    @discardableResult
    func updateAudioInputTrackInfo(
        sessionID: RoonAudioInputSessionID,
        trackID: String? = nil,
        slot: RoonAudioInputSlot? = nil,
        info: RoonAudioInputTrackInfo,
        additionalOptions: [String: RoonJSONValue] = [:]
    ) async throws -> RoonAudioInputEvent {
        try await audioInputCommand("update_track_info", sessionID: sessionID, additionalOptions: additionalOptions, [
            "track_id": trackID.map(RoonJSONValue.string),
            "slot": slot.map { .string($0.rawValue) },
            "info": .object(info.fields)
        ])
    }

    @discardableResult
    func updateAudioInputTransportControls(
        sessionID: RoonAudioInputSessionID,
        controls: RoonAudioInputTransportControls,
        additionalOptions: [String: RoonJSONValue] = [:]
    ) async throws -> RoonAudioInputEvent {
        try await audioInputCommand("update_transport_controls", sessionID: sessionID, additionalOptions: additionalOptions, [
            "controls": .object(controls.fields)
        ])
    }

    private func audioInputCommand(
        _ name: String,
        sessionID: RoonAudioInputSessionID,
        additionalOptions: [String: RoonJSONValue] = [:],
        _ fields: [String: RoonJSONValue?] = [:]
    ) async throws -> RoonAudioInputEvent {
        var fields = fields
        fields["session_id"] = sessionID.jsonValue
        let body = try audioInputBody(additionalOptions, fields)
        return RoonAudioInputEvent(try await request("\(RoonAudioInput.serviceName)/\(name)", body: body))
    }
}

private func audioInputBody(
    _ additionalOptions: [String: RoonJSONValue],
    _ fields: [String: RoonJSONValue?]
) throws -> Data {
    let options = additionalOptions.merging(fields.compactMapValues { $0 }) { _, explicit in explicit }
    return try JSONEncoder().encode(options)
}
