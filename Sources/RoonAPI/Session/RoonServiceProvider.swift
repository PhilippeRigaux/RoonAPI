import Foundation

/// A service implemented by an extension and advertised to the Core during registration.
/// A single provider instance may be shared by connections to several Cores.
public protocol RoonServiceProvider: Sendable {
    var serviceName: String { get }
    /// Declare subscribe_ methods to acknowledge an unsubscribe even when the key is already absent.
    var subscriptionMethods: Set<String> { get }
    func handle(_ request: RoonServiceRequest) async throws -> RoonServiceResult
}

public extension RoonServiceProvider {
    var subscriptionMethods: Set<String> { [] }
}

public struct RoonServiceRequest: Sendable {
    public let method: String
    public let body: Data?
    public let contentType: String?
    public let coreID: String
    /// Unique for the lifetime of the requesting WebSocket connection.
    public let connectionID: UUID

    public init(method: String, body: Data? = nil, contentType: String? = nil,
                coreID: String, connectionID: UUID) {
        self.method = method
        self.body = body
        self.contentType = contentType
        self.coreID = coreID
        self.connectionID = connectionID
    }
}

public enum RoonServiceResult: Sendable {
    case complete(RoonResponse)
    /// Each yielded response is sent as CONTINUE. On normal completion, the client sends COMPLETE Success.
    /// Install an onTermination callback to release provider-side observation when the Core unsubscribes.
    case stream(AsyncThrowingStream<RoonResponse, Error>)
    /// A custom exchange with intermediate and terminal replies. Set isComplete on each response.
    case messages(AsyncThrowingStream<RoonResponse, Error>)
}
