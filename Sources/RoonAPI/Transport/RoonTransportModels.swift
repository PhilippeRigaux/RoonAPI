import Foundation

public enum RoonPlaybackState: Decodable, Equatable, Sendable {
    case playing
    case paused
    case loading
    case stopped
    case unknown(String)

    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        switch value {
        case "playing": self = .playing
        case "paused": self = .paused
        case "loading": self = .loading
        case "stopped": self = .stopped
        default: self = .unknown(value)
        }
    }
}

public struct RoonDisplayLines: Codable, Equatable, Sendable {
    public let line1: String?
    public let line2: String?
    public let line3: String?

    public init(line1: String? = nil, line2: String? = nil, line3: String? = nil) {
        self.line1 = line1
        self.line2 = line2
        self.line3 = line3
    }
}

public struct RoonNowPlaying: Decodable, Equatable, Sendable {
    /// Duration in seconds, when Roon knows it.
    public let length: Double?
    /// Playback position in seconds at the time of this snapshot.
    public private(set) var seekPosition: Double?
    public let imageKey: String?
    public let artistImageKeys: [String]?
    public let oneLine: RoonDisplayLines?
    public let twoLine: RoonDisplayLines?
    public let threeLine: RoonDisplayLines?

    private enum CodingKeys: String, CodingKey {
        case length
        case seekPosition = "seek_position"
        case imageKey = "image_key"
        case artistImageKeys = "artist_image_keys"
        case oneLine = "one_line"
        case twoLine = "two_line"
        case threeLine = "three_line"
    }

    mutating func updateSeekPosition(_ seekPosition: Double?) {
        self.seekPosition = seekPosition
    }
}

public struct RoonVolume: Decodable, Equatable, Sendable {
    /// Roon currently reports "number", "db", or "incremental".
    public let type: String?
    public let min: Double?
    public let max: Double?
    public let value: Double?
    public let step: Double?
    public let isMuted: Bool?
    public let hardLimitMin: Double?
    public let hardLimitMax: Double?
    public let softLimit: Double?
    /// Optional server-defined volume limits. The Roon SDK does not specify their shape.
    public let limits: RoonJSONValue?

    private enum CodingKeys: String, CodingKey {
        case type, min, max, value, step, limits
        case isMuted = "is_muted"
        case hardLimitMin = "hard_limit_min"
        case hardLimitMax = "hard_limit_max"
        case softLimit = "soft_limit"
    }
}

public struct RoonSourceControl: Decodable, Equatable, Sendable {
    public let controlKey: String?
    public let displayName: String?
    public let status: String?
    public let supportsStandby: Bool?

    private enum CodingKeys: String, CodingKey {
        case status
        case controlKey = "control_key"
        case displayName = "display_name"
        case supportsStandby = "supports_standby"
    }
}

public struct RoonOutput: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let zoneID: String
    public let displayName: String
    public let state: RoonPlaybackState?
    public let canGroupWithOutputIDs: [String]?
    public let sourceControls: [RoonSourceControl]?
    public let volume: RoonVolume?

    private enum CodingKeys: String, CodingKey {
        case state, volume
        case id = "output_id"
        case zoneID = "zone_id"
        case displayName = "display_name"
        case canGroupWithOutputIDs = "can_group_with_output_ids"
        case sourceControls = "source_controls"
    }
}

public struct RoonZoneSettings: Decodable, Equatable, Sendable {
    /// Roon currently reports "loop", "loop_one", or "disabled".
    public let loop: String?
    public let shuffle: Bool?
    public let autoRadio: Bool?

    private enum CodingKeys: String, CodingKey {
        case loop, shuffle
        case autoRadio = "auto_radio"
    }
}

public struct RoonZone: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let displayName: String
    public let state: RoonPlaybackState
    public let outputs: [RoonOutput]
    public let isPreviousAllowed: Bool?
    public let isNextAllowed: Bool?
    public let isPauseAllowed: Bool?
    public let isPlayAllowed: Bool?
    public let isSeekAllowed: Bool?
    public let queueItemsRemaining: Int?
    public private(set) var queueTimeRemaining: Double?
    public private(set) var seekPosition: Double?
    public private(set) var nowPlaying: RoonNowPlaying?
    public let settings: RoonZoneSettings?

    private enum CodingKeys: String, CodingKey {
        case state, outputs, settings
        case id = "zone_id"
        case displayName = "display_name"
        case isPreviousAllowed = "is_previous_allowed"
        case isNextAllowed = "is_next_allowed"
        case isPauseAllowed = "is_pause_allowed"
        case isPlayAllowed = "is_play_allowed"
        case isSeekAllowed = "is_seek_allowed"
        case queueItemsRemaining = "queue_items_remaining"
        case queueTimeRemaining = "queue_time_remaining"
        case seekPosition = "seek_position"
        case nowPlaying = "now_playing"
    }

    mutating func applySeekChange(_ change: RoonZoneSeekChange) {
        queueTimeRemaining = change.queueTimeRemaining
        seekPosition = change.seekPosition
        nowPlaying?.updateSeekPosition(change.seekPosition)
    }
}

public extension Collection where Element == RoonZone {
    /// Finds a zone in the current snapshot.
    func zone(withID zoneID: String) -> RoonZone? {
        first { $0.id == zoneID }
    }

    /// Finds the current zone containing an output.
    func zone(containingOutputID outputID: String) -> RoonZone? {
        first { zone in zone.outputs.contains { $0.id == outputID } }
    }

    /// Resolves the latest snapshot for a previously selected zone.
    func zone(matching zone: RoonZone) -> RoonZone? {
        self.zone(withID: zone.id)
    }

    /// Resolves an output using its zone ID, falling back to membership in the snapshot.
    func zone(matching output: RoonOutput) -> RoonZone? {
        zone(withID: output.zoneID) ?? zone(containingOutputID: output.id)
    }
}

public struct RoonZoneSeekChange: Decodable, Equatable, Sendable {
    public let zoneID: String
    public let seekPosition: Double?
    public let queueTimeRemaining: Double?
    public let length: Double?

    private enum CodingKeys: String, CodingKey {
        case length
        case zoneID = "zone_id"
        case seekPosition = "seek_position"
        case queueTimeRemaining = "queue_time_remaining"
    }
}

public struct RoonZoneChanges: Decodable, Equatable, Sendable {
    public let added: [RoonZone]
    public let changed: [RoonZone]
    public let removedIDs: [String]
    public let seekChanged: [RoonZoneSeekChange]

    private enum CodingKeys: String, CodingKey {
        case added = "zones_added"
        case changed = "zones_changed"
        case removedIDs = "zones_removed"
        case seekChanged = "zones_seek_changed"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        added = try values.decodeIfPresent([RoonZone].self, forKey: .added) ?? []
        changed = try values.decodeIfPresent([RoonZone].self, forKey: .changed) ?? []
        removedIDs = try values.decodeIfPresent([String].self, forKey: .removedIDs) ?? []
        seekChanged = try values.decodeIfPresent([RoonZoneSeekChange].self, forKey: .seekChanged) ?? []
    }
}

public struct RoonOutputChanges: Decodable, Equatable, Sendable {
    public let added: [RoonOutput]
    public let changed: [RoonOutput]
    public let removedIDs: [String]

    private enum CodingKeys: String, CodingKey {
        case added = "outputs_added"
        case changed = "outputs_changed"
        case removedIDs = "outputs_removed"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        added = try values.decodeIfPresent([RoonOutput].self, forKey: .added) ?? []
        changed = try values.decodeIfPresent([RoonOutput].self, forKey: .changed) ?? []
        removedIDs = try values.decodeIfPresent([String].self, forKey: .removedIDs) ?? []
    }
}

public enum RoonZoneEvent: Equatable, Sendable {
    case subscribed([RoonZone])
    case changed(RoonZoneChanges)
    case unsubscribed
    case unrecognized(name: String, body: Data?)
}

public enum RoonOutputEvent: Equatable, Sendable {
    case subscribed([RoonOutput])
    case changed(RoonOutputChanges)
    case unsubscribed
    case unrecognized(name: String, body: Data?)
}
