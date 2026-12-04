import Foundation

/// A registered source or volume control. Keep the handle to publish hardware
/// feedback and to remove the control when the device goes away.
public struct RoonControlDevice<State: Sendable>: Sendable {
    public let controlKey: String
    let update: @Sendable (@Sendable (inout State) -> Void) async throws -> Void
    let remove: @Sendable () async throws -> Void

    /// Atomically changes the published state. Roon receives the resulting full
    /// control state. Publish changes after the device reports them.
    public func updateState(_ change: @Sendable (inout State) -> Void) async throws {
        try await update(change)
    }

    /// Removes this registration and notifies Roon. Repeated calls have no effect.
    public func destroy() async throws {
        try await remove()
    }
}

public enum RoonControlError: Error, Equatable, LocalizedError {
    case duplicateControlKey(String)
    case deviceRemoved(String)
    case controlKeyChanged(expected: String, actual: String)

    public var errorDescription: String? {
        switch self {
        case .duplicateControlKey(let key):
            "A Roon control is already registered for key \(key)."
        case .deviceRemoved(let key):
            "The Roon control for key \(key) has been removed."
        case .controlKeyChanged(let expected, let actual):
            "The registered Roon control key \(expected) cannot be changed to \(actual)."
        }
    }
}

protocol RoonEncodedControlState: Encodable {
    var controlKey: String { get }
}

/// Accessed synchronously by the actor owning one hardware control service.
struct RoonControlRegistry<State: RoonEncodedControlState, Command> {
    typealias Handler = @Sendable (Command, RoonServiceRequest) async throws -> RoonResponse
    typealias Stream = AsyncThrowingStream<RoonResponse, Error>

    private struct Registration {
        let id: UUID
        let handler: Handler
        var state: State
    }

    private struct Snapshot: Encodable {
        let controls: [State]
    }

    private struct Change: Encodable {
        var controls_added: [State]?
        var controls_changed: [State]?
        var controls_removed: [String]?
    }

    private var devices: [String: Registration] = [:]
    private var subscriptions = RoonProvidedSubscriptions()

    func snapshot(name: String) throws -> RoonResponse {
        let controls = devices.sorted { $0.key < $1.key }.map { $0.value.state }
        return try providedJSONResponse(name, Snapshot(controls: controls))
    }

    mutating func subscribe(
        onTermination: @escaping @Sendable (UUID) async -> Void
    ) throws -> Stream {
        let snapshot = try snapshot(name: "Subscribed")
        return subscriptions.subscribe(initial: snapshot, onEnd: onTermination)
    }

    mutating func unsubscribe(_ id: UUID) {
        subscriptions.remove(id)
    }

    mutating func insert(_ state: State, handler: @escaping Handler) throws -> UUID {
        let key = state.controlKey
        guard devices[key] == nil else { throw RoonControlError.duplicateControlKey(key) }
        let event = try providedJSONResponse("Changed", Change(controls_added: [state]))
        let id = UUID()
        devices[key] = Registration(id: id, handler: handler, state: state)
        subscriptions.broadcast(event)
        return id
    }

    mutating func update(key: String, id: UUID, change: (inout State) -> Void) throws {
        guard var registration = devices[key], registration.id == id else {
            throw RoonControlError.deviceRemoved(key)
        }
        change(&registration.state)
        guard registration.state.controlKey == key else {
            throw RoonControlError.controlKeyChanged(expected: key, actual: registration.state.controlKey)
        }
        let event = try providedJSONResponse("Changed", Change(controls_changed: [registration.state]))
        devices[key] = registration
        subscriptions.broadcast(event)
    }

    mutating func remove(key: String, id: UUID) throws {
        guard devices[key]?.id == id else { return }
        let event = try providedJSONResponse("Changed", Change(controls_removed: [key]))
        devices.removeValue(forKey: key)
        subscriptions.broadcast(event)
    }

    func handler(for key: String) -> Handler? {
        devices[key]?.handler
    }

}

struct RoonControlCommandBody: Decodable {
    let controlKey: String
    let mode: String?
    let value: Double?

    enum CodingKeys: String, CodingKey {
        case controlKey = "control_key"
        case mode, value
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        if let key = try? fields.decode(String.self, forKey: .controlKey) {
            controlKey = key
        } else {
            controlKey = String(try fields.decode(Int64.self, forKey: .controlKey))
        }
        mode = try fields.decodeIfPresent(String.self, forKey: .mode)
        value = try fields.decodeIfPresent(Double.self, forKey: .value)
    }
}
