import Foundation

/// A Roon browse hierarchy. Use `rawValue` for additional hierarchies exposed by the server.
public struct RoonBrowseHierarchy: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let browse = Self(rawValue: "browse")
    public static let playlists = Self(rawValue: "playlists")
    public static let settings = Self(rawValue: "settings")
    public static let internetRadio = Self(rawValue: "internet_radio")
    public static let albums = Self(rawValue: "albums")
    public static let artists = Self(rawValue: "artists")
    public static let genres = Self(rawValue: "genres")
    public static let composers = Self(rawValue: "composers")
    public static let search = Self(rawValue: "search")
}

public enum RoonBrowseHint: String, Sendable {
    case action
    case actionList = "action_list"
    case list
    case header
}

public struct RoonBrowseItem: Decodable, Equatable, Sendable {
    public let title: String
    public let subtitle: String?
    public let imageKey: String?
    /// Opaque selection key for the hierarchy and session that returned this item.
    public let itemKey: String?
    public let inputPrompt: RoonBrowseInputPrompt?

    /// Use generic presentation when the server omits the hint or sends an unfamiliar value.
    public var hint: RoonBrowseHint? {
        rawHint.flatMap(RoonBrowseHint.init(rawValue:))
    }

    private let rawHint: String?

    enum CodingKeys: String, CodingKey {
        case title, subtitle
        case imageKey = "image_key"
        case itemKey = "item_key"
        case rawHint = "hint"
        case inputPrompt = "input_prompt"
    }
}

public struct RoonBrowseInputPrompt: Decodable, Equatable, Sendable {
    public let prompt: String
    public let action: String
    public let value: String?
    public let isPassword: Bool?

    enum CodingKeys: String, CodingKey {
        case prompt, action, value
        case isPassword = "is_password"
    }
}

public struct RoonBrowseList: Decodable, Equatable, Sendable {
    public let title: String
    public let subtitle: String?
    public let imageKey: String?
    public let count: Int
    public let level: Int
    public let displayOffset: Int?

    public var hint: RoonBrowseHint? {
        rawHint.flatMap(RoonBrowseHint.init(rawValue:))
    }

    private let rawHint: String?

    enum CodingKeys: String, CodingKey {
        case title, subtitle, count, level
        case imageKey = "image_key"
        case displayOffset = "display_offset"
        case rawHint = "hint"
    }
}

public enum RoonBrowseAction: Decodable, Equatable, Sendable {
    case message
    case none
    case list
    case replaceItem
    case removeItem
    case unknown(String)

    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        switch value {
        case "message": self = .message
        case "none": self = .none
        case "list": self = .list
        case "replace_item": self = .replaceItem
        case "remove_item": self = .removeItem
        default: self = .unknown(value)
        }
    }
}

public struct RoonBrowseResult: Decodable, Equatable, Sendable {
    public let action: RoonBrowseAction
    public let item: RoonBrowseItem?
    public let list: RoonBrowseList?
    public let message: String?
    /// Whether a returned message describes a failed operation.
    public let isError: Bool?

    enum CodingKeys: String, CodingKey {
        case action, item, list, message
        case isError = "is_error"
    }
}

public struct RoonBrowsePage: Decodable, Equatable, Sendable {
    public let items: [RoonBrowseItem]
    public let offset: Int
    public let list: RoonBrowseList

    /// Pass this offset to `RoonClient.load` for the next page, when available.
    public var nextOffset: Int? {
        let (next, overflow) = offset.addingReportingOverflow(items.count)
        guard !items.isEmpty, offset >= 0, !overflow, next < list.count else {
            return nil
        }
        return next
    }
}

extension RoonClient {
    /// Opens, refreshes, or navigates a browse hierarchy. Roon retains the current list for each
    /// hierarchy and session key. Await each navigation before loading or selecting from that list.
    ///
    /// To perform a playback action, load the action list offered by Roon, then pass the chosen
    /// action's `itemKey` and the target `zoneOrOutputID` back to this method with the same hierarchy
    /// and session key. Inspect the result's `action` and `message` to update your UI.
    public func browse(
        hierarchy: RoonBrowseHierarchy = .browse,
        multiSessionKey: String? = nil,
        itemKey: String? = nil,
        input: String? = nil,
        zoneOrOutputID: String? = nil,
        popAll: Bool? = nil,
        popLevels: Int? = nil,
        refreshList: Bool? = nil,
        setDisplayOffset: Int? = nil
    ) async throws -> RoonBrowseResult {
        guard popAll != true || itemKey == nil else {
            throw RoonLibraryError.conflictingBrowseOptions
        }
        let options = BrowseOptions(
            hierarchy: hierarchy.rawValue,
            multiSessionKey: multiSessionKey,
            itemKey: itemKey,
            input: input,
            zoneOrOutputID: zoneOrOutputID,
            popAll: popAll,
            popLevels: popLevels,
            refreshList: refreshList,
            setDisplayOffset: setDisplayOffset
        )
        let response = try await request("com.roonlabs.browse:1/browse", body: JSONEncoder().encode(options))
        return try response.decodeBrowseBody(RoonBrowseResult.self)
    }

    /// Fetches a page of items from the specified browse level. With no level, Roon uses
    /// the current list. It defaults to an offset of zero and a page size of 100.
    public func load(
        hierarchy: RoonBrowseHierarchy = .browse,
        multiSessionKey: String? = nil,
        level: Int? = nil,
        offset: Int? = nil,
        count: Int? = nil,
        setDisplayOffset: Int? = nil
    ) async throws -> RoonBrowsePage {
        let options = LoadOptions(
            hierarchy: hierarchy.rawValue,
            multiSessionKey: multiSessionKey,
            level: level,
            offset: offset,
            count: count,
            setDisplayOffset: setDisplayOffset
        )
        let response = try await request("com.roonlabs.browse:1/load", body: JSONEncoder().encode(options))
        return try response.decodeBrowseBody(RoonBrowsePage.self)
    }
}

private extension RoonResponse {
    func decodeBrowseBody<T: Decodable>(_ type: T.Type) throws -> T {
        try requireSuccess()
        guard let body else { throw RoonLibraryError.missingResponseBody }
        return try JSONDecoder().decode(type, from: body)
    }
}

private struct BrowseOptions: Encodable {
    let hierarchy: String
    let multiSessionKey: String?
    let itemKey: String?
    let input: String?
    let zoneOrOutputID: String?
    let popAll: Bool?
    let popLevels: Int?
    let refreshList: Bool?
    let setDisplayOffset: Int?

    enum CodingKeys: String, CodingKey {
        case hierarchy, input
        case multiSessionKey = "multi_session_key"
        case itemKey = "item_key"
        case zoneOrOutputID = "zone_or_output_id"
        case popAll = "pop_all"
        case popLevels = "pop_levels"
        case refreshList = "refresh_list"
        case setDisplayOffset = "set_display_offset"
    }
}

private struct LoadOptions: Encodable {
    let hierarchy: String
    let multiSessionKey: String?
    let level: Int?
    let offset: Int?
    let count: Int?
    let setDisplayOffset: Int?

    enum CodingKeys: String, CodingKey {
        case hierarchy, level, offset, count
        case multiSessionKey = "multi_session_key"
        case setDisplayOffset = "set_display_offset"
    }
}
