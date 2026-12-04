import Foundation

/// State reported to Roon for an external audio device's volume control.
public struct RoonVolumeControlState: Encodable, Equatable, Sendable {
    public struct VolumeType: RawRepresentable, Hashable, Sendable {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        public static let number = Self(rawValue: "number")
        public static let decibels = Self(rawValue: "db")
        public static let incremental = Self(rawValue: "incremental")
    }

    public let controlKey: String
    public var displayName: String
    public var volumeType: VolumeType
    public var min: Double?
    public var max: Double?
    public var value: Double?
    public var step: Double?
    public var isMuted: Bool?
    /// Additional top-level device properties. Standard fields take precedence.
    public var additionalFields: [String: RoonJSONValue]

    /// Use a stable key per device. For an incremental device, leave unknown
    /// values and bounds unset.
    public init(
        controlKey: String = "1", displayName: String, volumeType: VolumeType,
        min: Double? = nil, max: Double? = nil, value: Double? = nil,
        step: Double? = nil, isMuted: Bool? = nil, additionalFields: [String: RoonJSONValue] = [:]
    ) {
        self.controlKey = controlKey.isEmpty ? "1" : controlKey
        self.displayName = displayName
        self.volumeType = volumeType
        self.min = min
        self.max = max
        self.value = value
        self.step = step
        self.isMuted = isMuted
        self.additionalFields = additionalFields
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = additionalFields
        fields["control_key"] = .string(controlKey)
        fields["display_name"] = .string(displayName)
        fields["volume_type"] = .string(volumeType.rawValue)
        fields["volume_min"] = min.map(RoonJSONValue.number)
        fields["volume_max"] = max.map(RoonJSONValue.number)
        fields["volume_value"] = value.map(RoonJSONValue.number)
        fields["volume_step"] = step.map(RoonJSONValue.number)
        fields["is_muted"] = isMuted.map(RoonJSONValue.bool)
        try fields.encode(to: encoder)
    }
}

public enum RoonVolumeControlCommand: Equatable, Sendable {
    public struct VolumeMode: RawRepresentable, Hashable, Sendable {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        public static let absolute = Self(rawValue: "absolute")
        public static let relative = Self(rawValue: "relative")
        public static let relativeStep = Self(rawValue: "relative_step")
    }

    public struct MuteMode: RawRepresentable, Hashable, Sendable {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        public static let on = Self(rawValue: "on")
        public static let off = Self(rawValue: "off")
        public static let toggle = Self(rawValue: "toggle")
    }

    case setVolume(mode: VolumeMode, value: Double)
    case setMute(mode: MuteMode)
}

/// Provides hardware volume and mute controls to Roon.
public actor RoonVolumeControlService: RoonServiceProvider {
    public typealias CommandHandler = @Sendable (RoonVolumeControlCommand, RoonServiceRequest) async throws -> RoonResponse
    public nonisolated let serviceName = "com.roonlabs.volumecontrol:1"
    private var registry = RoonControlRegistry<RoonVolumeControlState, RoonVolumeControlCommand>()

    public init() {}

    /// Register a device and supply the operations that drive its hardware.
    /// Return a `Success` response when the hardware command succeeds.
    public func registerDevice(
        _ state: RoonVolumeControlState, onCommand: @escaping CommandHandler
    ) throws -> RoonControlDevice<RoonVolumeControlState> {
        let key = state.controlKey
        let id = try registry.insert(state, handler: onCommand)
        return RoonControlDevice(controlKey: key, update: { [weak self] change in
            guard let self else { throw RoonControlError.deviceRemoved(key) }
            try await self.update(key: key, id: id, change: change)
        }, remove: { [weak self] in
            try await self?.remove(key: key, id: id)
        })
    }

    public func handle(_ request: RoonServiceRequest) async throws -> RoonServiceResult {
        switch request.method {
        case "get_all":
            return .complete(try registry.snapshot(name: "Success"))
        case "subscribe_controls":
            return .stream(try registry.subscribe { [weak self] id in
                await self?.unsubscribe(id)
            })
        case "set_volume", "set_mute":
            guard let body = request.body,
                  let arguments = try? JSONDecoder().decode(RoonControlCommandBody.self, from: body),
                  let mode = arguments.mode, let handler = registry.handler(for: arguments.controlKey) else {
                return .complete(RoonResponse(name: "InvalidRequest"))
            }
            if request.method == "set_mute" {
                return .complete(try await handler(.setMute(mode: .init(rawValue: mode)), request))
            }
            guard let value = arguments.value else { return .complete(RoonResponse(name: "InvalidRequest")) }
            return .complete(try await handler(.setVolume(mode: .init(rawValue: mode), value: value), request))
        default:
            return .complete(RoonResponse(name: "InvalidRequest"))
        }
    }

    private func update(key: String, id: UUID, change: @Sendable (inout RoonVolumeControlState) -> Void) throws {
        try registry.update(key: key, id: id, change: change)
    }

    private func remove(key: String, id: UUID) throws {
        try registry.remove(key: key, id: id)
    }

    private func unsubscribe(_ id: UUID) {
        registry.unsubscribe(id)
    }
}

extension RoonVolumeControlState: RoonEncodedControlState {}
