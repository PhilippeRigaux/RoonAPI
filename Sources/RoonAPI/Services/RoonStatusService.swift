import Foundation

/// The message displayed beside a Roon extension.
public struct RoonExtensionStatus: Codable, Equatable, Sendable {
    public var message: String?
    public var isError: Bool?

    public init(message: String? = nil, isError: Bool? = nil) {
        self.message = message
        self.isError = isError
    }

    private enum CodingKeys: String, CodingKey {
        case message
        case isError = "is_error"
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // Roon's status service sends explicit nulls before a status is set.
        try container.encode(message, forKey: .message)
        try container.encode(isError, forKey: .isError)
    }
}

/// Advertises an extension's status to every Roon Server using this provider.
public actor RoonStatusService: RoonServiceProvider {
    public nonisolated let serviceName = "com.roonlabs.status:1"
    public nonisolated let subscriptionMethods: Set<String> = ["subscribe_status"]
    public private(set) var status: RoonExtensionStatus
    private var subscriptions = RoonProvidedSubscriptions()

    public init(initialStatus: RoonExtensionStatus = .init()) {
        status = initialStatus
    }

    public func setStatus(_ message: String?, isError: Bool? = nil) {
        status = RoonExtensionStatus(message: message, isError: isError)
        // This payload contains only nullable String and Bool.
        if let response = try? providedJSONResponse("Changed", status) {
            subscriptions.broadcast(response)
        }
    }

    public func handle(_ request: RoonServiceRequest) throws -> RoonServiceResult {
        switch request.method {
        case "get_status":
            return .complete(try providedJSONResponse("Success", status))
        case "subscribe_status":
            let snapshot = try providedJSONResponse("Subscribed", status)
            return .stream(subscriptions.subscribe(initial: snapshot) { [weak self] id in
                await self?.removeSubscription(id)
            })
        default:
            return .complete(.init(name: "InvalidRequest"))
        }
    }

    private func removeSubscription(_ id: UUID) {
        subscriptions.remove(id)
    }
}

/// Each subscription is unique even when different servers reuse the same wire key.
struct RoonProvidedSubscriptions {
    private var subscribers: [UUID: AsyncThrowingStream<RoonResponse, Error>.Continuation] = [:]

    mutating func subscribe(
        initial: RoonResponse,
        onEnd: @escaping @Sendable (UUID) async -> Void
    ) -> AsyncThrowingStream<RoonResponse, Error> {
        let id = UUID()
        let (stream, continuation) = AsyncThrowingStream<RoonResponse, Error>.makeStream(
            bufferingPolicy: .bufferingOldest(256)
        )
        continuation.onTermination = { _ in
            Task { await onEnd(id) }
        }
        continuation.yield(initial)
        subscribers[id] = continuation
        return stream
    }

    mutating func broadcast(_ reply: RoonResponse) {
        for id in Array(subscribers.keys) {
            guard let continuation = subscribers[id] else { continue }
            switch continuation.yield(reply) {
            case .enqueued:
                break
            case .dropped:
                continuation.finish(throwing: RoonClientError.subscriptionOverflow)
                subscribers.removeValue(forKey: id)
            case .terminated:
                subscribers.removeValue(forKey: id)
            @unknown default:
                break
            }
        }
    }

    mutating func remove(_ id: UUID) {
        subscribers.removeValue(forKey: id)
    }
}
