import CRoonDiscovery
import Dispatch
import Foundation

/// A Roon Server advertising the extension API over SOOD.
public struct RoonDiscoveredServer: Hashable, Sendable {
    /// The identifier advertised over SOOD, used to identify duplicate replies.
    public let uniqueID: String
    /// The IPv4 host to pass to the extension connection.
    public let host: String
    /// The advertised HTTP port, also used by the MOO WebSocket.
    public let port: Int
    /// The server name advertised over SOOD, when present.
    public let name: String?

    public init(uniqueID: String, host: String, port: Int, name: String? = nil) {
        self.uniqueID = uniqueID
        self.host = host
        self.port = port
        self.name = name
    }
}

public enum RoonDiscoveryError: LocalizedError, Equatable, Sendable {
    case openSocket(Int32)
    case sendQuery(Int32)
    case receiveReply(Int32)

    public var errorDescription: String? {
        switch self {
        case .openSocket(let code):
            "Could not open Roon discovery sockets (socket error \(code))."
        case .sendQuery(let code):
            "Could not send the Roon discovery query (socket error \(code))."
        case .receiveReply(let code):
            "Could not receive a Roon discovery reply (socket error \(code))."
        }
    }
}

/// Finds Roon Servers on the machine and its local IPv4 networks.
public enum RoonDiscovery {
    /// Scans the local network for up to `timeout` and returns one endpoint per server.
    /// A nonpositive timeout returns an empty result without using the network.
    public static func discover(timeout: Duration = .seconds(3)) async throws -> [RoonDiscoveredServer] {
        try Task.checkCancellation()
        guard timeout > .zero else { return [] }

        let cancellation = DiscoveryCancellation()
        let clock = ContinuousClock()
        let startedAt = clock.now
        let servers: [RoonDiscoveredServer] = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(with: Result {
                        var seen: Set<String> = []
                        var found: [RoonDiscoveredServer] = []
                        try scan(timeout: timeout, startedAt: startedAt, cancellation: cancellation, shouldQuery: { true }) {
                            if seen.insert($0.uniqueID).inserted { found.append($0) }
                        }
                        return found
                    })
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
        try Task.checkCancellation()
        return servers
    }

    /// Receives announcements immediately, including repeats after a server restarts.
    /// The listener tracks local IPv4 interface changes. Cancel the consumer to close the sockets.
    public static func announcements(
        shouldQuery: @escaping @Sendable () -> Bool = { true }
    ) -> AsyncThrowingStream<RoonDiscoveredServer, Error> {
        let cancellation = DiscoveryCancellation()
        let (stream, continuation) = AsyncThrowingStream<RoonDiscoveredServer, Error>.makeStream(
            bufferingPolicy: .bufferingNewest(256)
        )
        continuation.onTermination = { _ in cancellation.cancel() }
        DispatchQueue.global(qos: .utility).async {
            do {
                try scan(timeout: nil, startedAt: ContinuousClock().now, cancellation: cancellation, shouldQuery: shouldQuery) {
                    continuation.yield($0)
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        return stream
    }

    private static func scan(
        timeout: Duration?,
        startedAt: ContinuousClock.Instant,
        cancellation: DiscoveryCancellation,
        shouldQuery: () -> Bool,
        receive: (RoonDiscoveredServer) -> Void
    ) throws {
        let clock = ContinuousClock()
        try cancellation.check()
        if let timeout, startedAt.duration(to: clock.now) >= timeout { return }

        var error: Int32 = 0
        guard var sockets = rd_open(&error) else { throw RoonDiscoveryError.openSocket(error) }
        defer { rd_close(sockets) }

        var nextInterfaceCheck = clock.now + .seconds(5)
        var nextQuery = clock.now
        var sentQueries = 0
        var bytes = [UInt8](repeating: 0, count: 65_507)
        var sender = [CChar](repeating: 0, count: 16)

        while true {
            try cancellation.check()
            let now = clock.now
            var interval = Duration.milliseconds(100)
            if let timeout {
                let remaining = timeout - startedAt.duration(to: now)
                guard remaining > .zero else { return }
                interval = min(remaining, interval)
            } else if now >= nextInterfaceCheck {
                if rd_network_changed(sockets) != 0, let replacement = rd_open(&error) {
                    rd_close(sockets)
                    sockets = replacement
                    sentQueries = 0
                    nextQuery = now
                }
                nextInterfaceCheck = now + .seconds(5)
            }

            // Always query on startup and after a network change. While paired, only
            // the periodic queries are suppressed; unsolicited announcements still arrive.
            if now >= nextQuery && (timeout == nil || sentQueries == 0) {
                if sentQueries == 0 || shouldQuery() {
                    let query = SOOD.query(transactionID: UUID().uuidString.lowercased())
                    error = rd_send_query(sockets, query, query.count)
                    guard error == 0 else { throw RoonDiscoveryError.sendQuery(error) }
                    sentQueries = min(7, sentQueries + 1)
                    nextQuery = now + .seconds(sentQueries < 7 ? 10 : 60)
                } else {
                    nextQuery = now + .seconds(10)
                }
            }

            // Round a partial millisecond up, while keeping cancellation latency short.
            let attosecondsPerMillisecond: Int64 = 1_000_000_000_000_000
            let milliseconds = Int32(
                (interval.components.attoseconds + attosecondsPerMillisecond - 1) / attosecondsPerMillisecond
            )
            var length = 0
            let status = rd_receive(sockets, milliseconds, &bytes, bytes.count, &length, &sender, &error)
            guard status >= 0 else { throw RoonDiscoveryError.receiveReply(error) }
            guard status == 1 else { continue }

            let source = sender.withUnsafeBufferPointer {
                String(cString: $0.baseAddress!)
            }
            guard let server = SOOD.server(from: bytes.prefix(length), sender: source) else { continue }
            if rd_is_local_ipv4(sockets, server.host) != 0 {
                receive(.init(uniqueID: server.uniqueID, host: "127.0.0.1", port: server.port, name: server.name))
            } else {
                receive(server)
            }
        }
    }
}

private final class DiscoveryCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.withLock { cancelled = true }
    }

    func check() throws {
        if lock.withLock({ cancelled }) {
            throw CancellationError()
        }
    }
}
