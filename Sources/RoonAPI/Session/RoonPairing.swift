import Foundation

/// Reports availability of the selected Core. Disconnection preserves its selection for reconnection.
public enum RoonPairingEvent: Equatable, Sendable {
    case paired(RoonCore)
    case unpaired(RoonCore)
}

/// Share one instance across all connections belonging to an extension.
///
/// The first authorized Core is selected automatically. Roon's Pair button can subsequently
/// select another Core. A persisted selection is restored even if other Cores connect first.
public actor RoonPairing: RoonServiceProvider {
    public nonisolated let serviceName = "com.roonlabs.pairing:1"
    public nonisolated let subscriptionMethods: Set<String> = ["subscribe_pairing"]
    public private(set) var pairedCoreID: String?
    public private(set) var pairedCore: RoonCore?

    private let persistSelection: @Sendable (String) throws -> Void
    private var connections: [UUID: RoonCore] = [:]
    private var observers: [UUID: AsyncStream<RoonPairingEvent>.Continuation] = [:]
    private var subscribers: [UUID: AsyncThrowingStream<RoonResponse, Error>.Continuation] = [:]

    public init() { persistSelection = { _ in } }

    /// Integrate app-managed pairing storage. The callback runs before a changed selection becomes visible.
    public init(pairedCoreID: String?, persistSelection: @escaping @Sendable (String) throws -> Void) {
        self.pairedCoreID = pairedCoreID
        self.persistSelection = persistSelection
    }

    /// Use a separate file for each extension ID.
    public init(persistingTo url: URL) throws {
        persistSelection = { coreID in
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(coreID).write(to: url, options: .atomic)
        }
        do {
            pairedCoreID = try JSONDecoder().decode(String.self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            pairedCoreID = nil
        }
    }

    /// Emits the available paired Core immediately, followed by pairing and availability changes.
    public func events() -> AsyncStream<RoonPairingEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<RoonPairingEvent>.makeStream()
        continuation.onTermination = { [weak self] _ in Task { await self?.removeObserver(id) } }
        if let pairedCore { continuation.yield(.paired(pairedCore)) }
        observers[id] = continuation
        return stream
    }

    public func handle(_ request: RoonServiceRequest) throws -> RoonServiceResult {
        switch request.method {
        case "get_pairing":
            return .complete(try response("Success"))
        case "subscribe_pairing":
            let initial = try response("Subscribed")
            let id = UUID()
            let (stream, continuation) = AsyncThrowingStream<RoonResponse, Error>.makeStream()
            continuation.onTermination = { [weak self] _ in Task { await self?.removeSubscriber(id) } }
            subscribers[id] = continuation
            continuation.yield(initial)
            return .stream(stream)
        case "pair":
            guard let core = connections[request.connectionID], core.coreID == request.coreID else {
                return .complete(.init(name: "InvalidRequest"))
            }
            try select(core)
            return .complete(.init(name: "Success"))
        default:
            return .complete(.init(name: "InvalidRequest"))
        }
    }

    func connected(_ core: RoonCore, session: UUID) throws {
        if pairedCoreID == nil { try select(core) }
        connections[session] = core
        if core.coreID == pairedCoreID && pairedCore == nil { setAvailable(core) }
    }

    func disconnected(session: UUID) {
        guard let removed = connections.removeValue(forKey: session), removed.coreID == pairedCoreID else { return }
        if let replacement = connections.values.first(where: { $0.coreID == pairedCoreID }) {
            pairedCore = replacement
        } else {
            setAvailable(nil)
        }
    }

    private func select(_ core: RoonCore) throws {
        guard pairedCoreID != core.coreID else { return }
        try persistSelection(core.coreID)
        pairedCoreID = core.coreID
        setAvailable(core)
        let change = try response("Changed")
        for continuation in subscribers.values { continuation.yield(change) }
    }

    private func setAvailable(_ core: RoonCore?) {
        if let previous = pairedCore {
            for observer in observers.values { observer.yield(.unpaired(previous)) }
        }
        pairedCore = core
        if let core {
            for observer in observers.values { observer.yield(.paired(core)) }
        }
    }

    private func response(_ name: String) throws -> RoonResponse {
        struct State: Encodable { let paired_core_id: String? }
        return try RoonResponse(name: name, body: JSONEncoder().encode(State(paired_core_id: pairedCoreID)))
    }

    private func removeObserver(_ id: UUID) { observers.removeValue(forKey: id) }
    private func removeSubscriber(_ id: UUID) { subscribers.removeValue(forKey: id) }
}
