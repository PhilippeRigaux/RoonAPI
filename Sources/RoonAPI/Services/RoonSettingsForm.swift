import Foundation

/// A control supported by Roon's extension settings screen.
public struct RoonSettingsItemKind: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let password = Self(rawValue: "password")
    public static let string = Self(rawValue: "string")
    public static let integer = Self(rawValue: "integer")
    public static let ip = Self(rawValue: "ip")
    public static let checkbox = Self(rawValue: "checkbox")
    public static let radio = Self(rawValue: "radio")
    public static let dropdown = Self(rawValue: "dropdown")
    public static let zone = Self(rawValue: "zone")
    public static let title = Self(rawValue: "title")
    public static let status = Self(rawValue: "status")
    public static let group = Self(rawValue: "group")
    public static let label = Self(rawValue: "label")
    public static let button = Self(rawValue: "button")
}

public struct RoonSettingsChoice: Codable, Equatable, Sendable {
    public var title: String
    public var value: RoonJSONValue?

    public init(title: String, value: RoonJSONValue? = nil) {
        self.title = title
        self.value = value
    }

    private enum CodingKeys: String, CodingKey {
        case title, value
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        value = container.contains(.value) ? try container.decode(RoonJSONValue.self, forKey: .value) : nil
    }
}

/// A layout entry. Use `attributes` to provide control-specific Roon properties.
public struct RoonSettingsItem: Codable, Equatable, Sendable {
    public var kind: RoonSettingsItemKind
    public var title: String
    public var subtitle: String?
    public var setting: String?
    public var choices: [RoonSettingsChoice]?
    public var items: [RoonSettingsItem]?
    public var error: String?
    public var attributes: [String: RoonJSONValue]

    public init(
        _ kind: RoonSettingsItemKind,
        title: String,
        subtitle: String? = nil,
        setting: String? = nil,
        choices: [RoonSettingsChoice]? = nil,
        items: [RoonSettingsItem]? = nil,
        error: String? = nil,
        attributes: [String: RoonJSONValue] = [:]
    ) {
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.setting = setting
        self.choices = choices
        self.items = items
        self.error = error
        self.attributes = attributes
    }

    private enum Field: String {
        case type, title, subtitle, setting, values, items, error

        var key: SettingsKey { SettingsKey(rawValue) }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: SettingsKey.self)
        kind = try container.decode(RoonSettingsItemKind.self, forKey: Field.type.key)
        title = try container.decode(String.self, forKey: Field.title.key)
        subtitle = try container.decodeIfPresent(String.self, forKey: Field.subtitle.key)
        setting = try container.decodeIfPresent(String.self, forKey: Field.setting.key)
        choices = try container.decodeIfPresent([RoonSettingsChoice].self, forKey: Field.values.key)
        items = try container.decodeIfPresent([RoonSettingsItem].self, forKey: Field.items.key)
        error = try container.decodeIfPresent(String.self, forKey: Field.error.key)
        attributes = [:]
        for key in container.allKeys where Field(rawValue: key.stringValue) == nil {
            attributes[key.stringValue] = try container.decode(RoonJSONValue.self, forKey: key)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: SettingsKey.self)
        try container.encode(kind, forKey: Field.type.key)
        try container.encode(title, forKey: Field.title.key)
        try container.encodeIfPresent(subtitle, forKey: Field.subtitle.key)
        try container.encodeIfPresent(setting, forKey: Field.setting.key)
        try container.encodeIfPresent(choices, forKey: Field.values.key)
        try container.encodeIfPresent(items, forKey: Field.items.key)
        try container.encodeIfPresent(error, forKey: Field.error.key)
        for (name, value) in attributes where Field(rawValue: name) == nil {
            try container.encode(value, forKey: SettingsKey(name))
        }
    }
}

/// An extension's current values and the layout presented in Roon.
public struct RoonSettingsForm: Codable, Equatable, Sendable {
    public var values: [String: RoonJSONValue]
    public var layout: [RoonSettingsItem]
    public var hasError: Bool

    public init(values: [String: RoonJSONValue] = [:], layout: [RoonSettingsItem] = [], hasError: Bool = false) {
        self.values = values
        self.layout = layout
        self.hasError = hasError
    }

    private enum CodingKeys: String, CodingKey {
        case values, layout
        case hasError = "has_error"
    }

    /// Builds a response with this form, including for a custom button handler.
    public func response(named name: String) throws -> RoonResponse {
        try providedJSONResponse(name, SettingsEnvelope(settings: self))
    }
}

private struct SettingsKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }

    init(_ stringValue: String) { self.stringValue = stringValue }
    init(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) { nil }
}

struct SettingsEnvelope<Settings: Codable>: Codable {
    let settings: Settings
}

func providedJSONResponse<Value: Encodable>(_ name: String, _ body: Value) throws -> RoonResponse {
    .init(name: name, body: try JSONEncoder().encode(body), contentType: "application/json")
}
