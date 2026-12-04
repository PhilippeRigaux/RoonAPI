import Foundation

/// State reported to Roon for an external audio device's source control.
public struct RoonSourceControlState: Encodable, Equatable, Sendable {
    public struct Status: RawRepresentable, Hashable, Sendable {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        public static let selected = Self(rawValue: "selected")
        public static let deselected = Self(rawValue: "deselected")
        public static let standby = Self(rawValue: "standby")
        public static let indeterminate = Self(rawValue: "indeterminate")
    }

    public let controlKey: String
    public var displayName: String
    public var supportsStandby: Bool
    public var status: Status
    /// Additional top-level device properties. Standard fields take precedence.
    public var additionalFields: [String: RoonJSONValue]

    /// Use a stable key per device so Roon can preserve its assignment across restarts.
    public init(
        controlKey: String = "1",
        displayName: String,
        supportsStandby: Bool = false,
        status: Status = .indeterminate,
        additionalFields: [String: RoonJSONValue] = [:]
    ) {
        self.controlKey = controlKey.isEmpty ? "1" : controlKey
        self.displayName = displayName
        self.supportsStandby = supportsStandby
        self.status = status
        self.additionalFields = additionalFields
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = additionalFields
        fields["control_key"] = .string(controlKey)
        fields["display_name"] = .string(displayName)
        fields["supports_standby"] = .bool(supportsStandby)
        fields["status"] = .string(status.rawValue)
        try fields.encode(to: encoder)
    }
}

public enum RoonSourceControlCommand: Equatable, Sendable {
    case standby
    case convenienceSwitch
}

/// Provides source selection and standby for devices controlled by an extension.
public actor RoonSourceControlService: RoonServiceProvider {
    public typealias CommandHandler = @Sendable (RoonSourceControlCommand, RoonServiceRequest) async throws -> RoonResponse
    public nonisolated let serviceName = "com.roonlabs.sourcecontrol:1"
    private var registry = RoonControlRegistry<RoonSourceControlState, RoonSourceControlCommand>()

    public init() {}

    /// Register a device and supply the operations that drive its hardware.
    /// Return a `Success` response when the hardware command succeeds.
    public func registerDevice(
        _ state: RoonSourceControlState, onCommand: @escaping CommandHandler
    ) throws -> RoonControlDevice<RoonSourceControlState> {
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
        case "standby", "convenience_switch":
            guard let body = request.body,
                  let arguments = try? JSONDecoder().decode(RoonControlCommandBody.self, from: body),
                  let handler = registry.handler(for: arguments.controlKey) else {
                return .complete(RoonResponse(name: "InvalidRequest"))
            }
            let command: RoonSourceControlCommand = request.method == "standby" ? .standby : .convenienceSwitch
            return .complete(try await handler(command, request))
        default:
            return .complete(RoonResponse(name: "InvalidRequest"))
        }
    }

    private func update(key: String, id: UUID, change: @Sendable (inout RoonSourceControlState) -> Void) throws {
        try registry.update(key: key, id: id, change: change)
    }

    private func remove(key: String, id: UUID) throws {
        try registry.remove(key: key, id: id)
    }

    private func unsubscribe(_ id: UUID) {
        registry.unsubscribe(id)
    }
}

extension RoonSourceControlState: RoonEncodedControlState {}
