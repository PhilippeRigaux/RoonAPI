import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A connected, binary WebSocket transport for Roon MOO messages.
/// The client uses one receive loop. Sending and closing may overlap a receive.
public protocol RoonWebSocketTransport: Sendable {
    func send(_ message: Data) async throws
    func receive() async throws -> Data
    /// Closes the connection and releases any pending receive or send.
    func close() async
}

public enum RoonWebSocketError: Error, Equatable, LocalizedError {
    case closed
    case heartbeatTimedOut
    case unsupportedMessage

    public var errorDescription: String? {
        switch self {
        case .closed:
            "The WebSocket connection to Roon is closed."
        case .heartbeatTimedOut:
            "Roon did not answer the WebSocket heartbeat."
        case .unsupportedMessage:
            "The WebSocket delivered an unsupported message."
        }
    }
}

/// Foundation WebSocket transport for the Roon Server `/api` endpoint.
public actor RoonURLSessionWebSocket: RoonWebSocketTransport {
    private let session: URLSession
    private let socket: URLSessionWebSocketTask
    private var heartbeat: Task<Void, Never>?
    private var awaitingPong = false
    private var closeReason: RoonWebSocketError?

    public init(url: URL) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: configuration)
        let socket = session.webSocketTask(with: url)
        socket.maximumMessageSize = MOOMessage.maximumMessageLength
        self.session = session
        self.socket = socket
        socket.resume()
    }

    deinit {
        heartbeat?.cancel()
        session.invalidateAndCancel()
    }

    public func send(_ message: Data) async throws {
        try ensureOpen()
        do {
            try await socket.send(.data(message))
        } catch {
            if let closeReason { throw closeReason }
            throw error
        }
        startHeartbeat()
    }

    public func receive() async throws -> Data {
        try ensureOpen()
        do {
            #if canImport(FoundationNetworking)
            // FoundationNetworking forwards libcurl write callbacks without WebSocket frame metadata.
            var assembler = MOOMessageAssembler()
            while true {
                let chunk = try await receiveChunk()
                if let message = try assembler.append(chunk) { return message }
            }
            #else
            return try await receiveChunk()
            #endif
        } catch {
            if let closeReason { throw closeReason }
            throw error
        }
    }

    public func close() async {
        close(with: .closed)
    }

    private func receiveChunk() async throws -> Data {
        switch try await socket.receive() {
        case .data(let data):
            return data
        case .string(let text):
            return Data(text.utf8)
        @unknown default:
            throw RoonWebSocketError.unsupportedMessage
        }
    }

    private func ensureOpen() throws {
        if let closeReason { throw closeReason }
    }

    private func close(with reason: RoonWebSocketError) {
        guard closeReason == nil else { return }
        closeReason = reason
        heartbeat?.cancel()
        heartbeat = nil
        socket.cancel(with: reason == .closed ? .normalClosure : .goingAway, reason: nil)
        session.invalidateAndCancel()
    }

    private func startHeartbeat() {
        guard heartbeat == nil, closeReason == nil else { return }
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(10))
                } catch {
                    return
                }
                guard let self else { return }
                await self.sendHeartbeat()
            }
        }
    }

    private func sendHeartbeat() {
        if awaitingPong {
            close(with: .heartbeatTimedOut)
            return
        }
        awaitingPong = true
        socket.sendPing { [weak self] error in
            guard error == nil else { return }
            Task { await self?.receivedPong() }
        }
    }

    private func receivedPong() {
        awaitingPong = false
    }
}
