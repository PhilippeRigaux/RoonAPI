import Foundation

/// A direct connection to one Roon server. Calls can run concurrently.
public actor RoonClient {
    public typealias ResponseStream = AsyncThrowingStream<RoonResponse, Error>
    public private(set) var state: RoonConnectionState = .disconnected {
        didSet { for observer in stateObservers.values { observer.yield(state) } }
    }
    private var stateObservers: [UUID: AsyncStream<RoonConnectionState>.Continuation] = [:]
    var zoneIndex = RoonZoneIndex()
    private static let unsubscribeZones = "com.roonlabs.transport:2/unsubscribe_zones"

    private enum ExchangeKind {
        case request
        case requestStream
        case registration
        case subscription(unsubscribe: String)
    }

    private struct Exchange {
        let kind: ExchangeKind
        let replies: ResponseStream.Continuation
    }

    private let configuration: RoonExtension
    private let tokenStore: any RoonTokenStore
    private let pairing: RoonPairing?
    private let providers: [String: any RoonServiceProvider]
    private let invalidService: String?
    private let makeTransport: @Sendable (URL) -> any RoonWebSocketTransport
    private var transport: (any RoonWebSocketTransport)?
    private var reader: Task<Void, Never>?
    private var sessionID = UUID()
    private var nextRequestID: UInt64 = 0
    private var pending: [UInt64: Exchange] = [:]
    private var registrationID: UInt64?
    private var serverRegistered = false
    private var pairingBinding: Task<Void, Error>?
    private struct Incoming {
        let token: UUID
        let task: Task<Void, Never>
        let subscription: SubscriptionID?
    }
    private struct SubscriptionID: Hashable {
        let name: String
        let key: String
    }
    private var incoming: [UInt64: Incoming] = [:]
    private var subscriptions: [SubscriptionID: UInt64] = [:]
    private var observedSubscriptionMethods: Set<String> = []

    public init(
        configuration: RoonExtension, tokenStore: any RoonTokenStore = RoonMemoryTokenStore(),
        providedServices: [any RoonServiceProvider] = [], pairing: RoonPairing? = nil,
        makeTransport: @escaping @Sendable (URL) -> any RoonWebSocketTransport = { RoonURLSessionWebSocket(url: $0) }
    ) {
        self.configuration = configuration
        self.tokenStore = tokenStore
        self.pairing = pairing
        var providers: [String: any RoonServiceProvider] = [:]
        var invalid: String?
        var services = providedServices
        if let pairing { services.append(pairing) }
        for service in services {
            let name = service.serviceName
            if name == "com.roonlabs.ping:1" || name.isEmpty || name.contains("/") ||
                name.utf8.contains(where: { !(33...126).contains($0) }) || providers[name] != nil {
                invalid = name
            }
            providers[name] = service
        }
        self.providers = providers
        self.invalidService = invalid
        self.makeTransport = makeTransport
    }

    deinit {
        reader?.cancel()
        for request in incoming.values { request.task.cancel() }
        for observer in stateObservers.values { observer.finish() }
        if let pairing {
            let id = sessionID
            let binding = pairingBinding
            binding?.cancel()
            Task {
                _ = await binding?.result
                await pairing.disconnected(session: id)
            }
        }
        for exchange in pending.values { exchange.replies.finish(throwing: RoonClientError.disconnected) }
        if let transport { Task { await transport.close() } }
    }

    /// Waits for registry authorization. A new extension must be enabled in Roon.
    /// Cancel the calling task or call disconnect() to stop waiting.
    @discardableResult
    public func connect(host: String, port: Int) async throws -> RoonCore {
        if let invalidService { throw RoonClientError.invalidProvidedService(invalidService) }
        guard transport == nil else { throw RoonClientError.alreadyConnected }
        guard !host.isEmpty, (1...65535).contains(port),
              !host.contains(where: { $0.isWhitespace || "/?#@".contains($0) })
        else { throw RoonClientError.invalidEndpoint }
        var endpoint = URLComponents()
        endpoint.scheme = "ws"
        endpoint.host = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        endpoint.port = port
        endpoint.path = "/api"
        guard let url = endpoint.url else { throw RoonClientError.invalidEndpoint }
        try Task.checkCancellation()

        let socket = makeTransport(url)
        let session = UUID()
        sessionID = session
        nextRequestID = 0
        transport = socket
        state = .connecting
        reader = Task { [weak self] in
            do {
                while !Task.isCancelled {
                    let bytes = try await socket.receive()
                    let message = try MOOMessage(decoding: bytes)
                    guard let self else { break }
                    try await self.receive(message, in: session)
                }
            } catch {
                await self?.end(session, error: error)
            }
        }

        do {
            return try await withTaskCancellationHandler {
                try await register(in: session, host: host, port: port)
            } onCancel: {
                Task { await self.end(session, error: CancellationError()) }
            }
        } catch {
            await end(session, error: error)
            throw error
        }
    }

    public func disconnect() async {
        await end(sessionID, error: RoonClientError.disconnected)
    }

    /// Emits the current state immediately, then each transition including connection loss.
    public func connectionStates() -> AsyncStream<RoonConnectionState> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<RoonConnectionState>.makeStream()
        stateObservers[id] = continuation
        continuation.yield(state)
        continuation.onTermination = { [weak self] _ in Task { await self?.removeStateObserver(id) } }
        return stream
    }

    private func removeStateObserver(_ id: UUID) { stateObservers[id] = nil }

    /// Sends an optional JSON body and returns the final MOO reply, including service errors.
    /// Check the reply name or call requireSuccess() for methods that return Success.
    public func request(_ name: String, body: Data? = nil) async throws -> RoonResponse {
        guard case .connected = state else { throw RoonClientError.notRegistered }
        return try await singleReply(name, body: body, kind: .request, in: sessionID)
    }

    /// Delivers every CONTINUE and the final COMPLETE of an ordinary request, including service errors.
    /// Use response.isComplete to distinguish them. Cancellation stops local observation.
    public func requestStream(_ name: String, body: Data? = nil) async throws -> ResponseStream {
        guard case .connected = state else { throw RoonClientError.notRegistered }
        return try await open(name, id: allocateID(), body: body, kind: .requestStream, in: sessionID)
    }

    /// Sends a subscribe_ method and assigns the numeric subscription_key.
    /// Cancel the consuming task while awaiting an update or release the stream to unsubscribe.
    public func subscribe(_ name: String, body: Data? = nil) async throws -> ResponseStream {
        guard case .connected = state else { throw RoonClientError.notRegistered }
        let components = name.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count == 2, !components[0].isEmpty,
              components[1].hasPrefix("subscribe_"), components[1].count > "subscribe_".count
        else { throw RoonClientError.invalidSubscription }
        let unsubscribe = "\(components[0])/unsubscribe_" + components[1].dropFirst("subscribe_".count)
        var arguments: [String: Any] = [:]
        if let body {
            guard let object = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            else { throw RoonClientError.invalidSubscription }
            arguments = object
        }
        let key = allocateID()
        arguments["subscription_key"] = key
        let payload = try JSONSerialization.data(withJSONObject: arguments)
        return try await open(name, id: key, body: payload, kind: .subscription(unsubscribe: unsubscribe), in: sessionID)
    }

    private func register(in session: UUID, host: String, port: Int) async throws -> RoonCore {
        struct Identity: Decodable { let core_id: String }
        struct Registration: Decodable {
            let core_id: String
            let display_name: String
            let display_version: String?
            let provided_services: [String]?
            let token: String
        }
        let info = try await singleReply("com.roonlabs.registry:1/info", body: nil, kind: .request, in: session)
        // The registry identifies the server in its body, independently of the reply name.
        guard let data = info.body, let identity = try? JSONDecoder().decode(Identity.self, from: data),
              !identity.core_id.isEmpty else { throw RoonClientError.invalidRegistration }
        let token = try await tokenStore.token(for: identity.core_id, extensionID: configuration.extensionID)
        try check(session)
        state = .registering(coreID: identity.core_id)
        let serviceNames = ["com.roonlabs.ping:1"] + providers.keys.sorted()
        let reply = try await singleReply("com.roonlabs.registry:1/register",
                                          body: configuration.registration(token: token, providedServices: serviceNames),
                                          kind: .registration, in: session)
        guard let data = reply.body, let result = try? JSONDecoder().decode(Registration.self, from: data),
              result.core_id == identity.core_id, !result.token.isEmpty else { throw RoonClientError.invalidRegistration }
        var fields = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        fields.removeValue(forKey: "token")
        let reportedPort = fields["http_port"] as? Int ?? (fields["http_port"] as? String).flatMap(Int.init)
        let httpPort = reportedPort.flatMap { (1...65535).contains($0) ? $0 : nil } ?? port
        let core = RoonCore(coreID: result.core_id, displayName: result.display_name,
                            displayVersion: result.display_version, providedServices: result.provided_services ?? [],
                            host: host, httpPort: httpPort, extensionHost: fields["extension_host"] as? String,
                            registrationMetadata: try JSONSerialization.data(withJSONObject: fields, options: .sortedKeys))
        try check(session)
        try await tokenStore.save(result.token, for: core.coreID, extensionID: configuration.extensionID)
        try check(session)
        if let pairing {
            pairingBinding = Task {
                try Task.checkCancellation()
                try await pairing.connected(core, session: session)
            }
        }
        state = .connected(core)
        try await pairingBinding?.value
        try check(session)
        return core
    }

    private func allocateID() -> UInt64 {
        defer { nextRequestID += 1 }
        return nextRequestID
    }

    private func check(_ session: UUID) throws {
        try Task.checkCancellation()
        guard session == sessionID, transport != nil else { throw RoonClientError.disconnected }
    }

    private func singleReply(_ name: String, body: Data?, kind: ExchangeKind, in session: UUID) async throws -> RoonResponse {
        let id = allocateID()
        let stream = try await open(name, id: id, body: body, kind: kind, in: session)
        var replies = stream.makeAsyncIterator()
        let reply = try await replies.next()
        try Task.checkCancellation()
        guard let reply else { throw RoonClientError.disconnected }
        return reply
    }

    private func open(_ name: String, id: UInt64, body: Data?, kind: ExchangeKind, in session: UUID) async throws -> ResponseStream {
        try check(session)
        guard let transport else { throw RoonClientError.disconnected }
        let frame = try MOOMessage(kind: .request, name: name, requestID: id, body: body).encoded()
        let (stream, continuation) = ResponseStream.makeStream(bufferingPolicy: .bufferingOldest(256))
        continuation.onTermination = { [weak self] termination in
            if case .cancelled = termination {
                Task { await self?.cancel(id, in: session) }
            }
        }
        pending[id] = Exchange(kind: kind, replies: continuation)
        do {
            try await transport.send(frame)
        } catch {
            await end(session, error: error)
            throw error
        }
        return stream
    }

    private func receive(_ message: MOOMessage, in session: UUID) async throws {
        guard session == sessionID, transport != nil else { return }
        if message.kind == .request {
            try await dispatch(message, in: session)
            return
        }
        let id = message.requestID
        if id == registrationID {
            // CONTINUE Registered keeps the registration alive. A later COMPLETE revokes it.
            if message.kind == .complete { await end(session, error: RoonClientError.serviceResponse(message.name)) }
            return
        }
        guard let exchange = pending[id] else { return } // A canceled request can still receive a reply.
        let reply = RoonResponse(name: message.name, body: message.body, contentType: message.contentType,
                                 isComplete: message.kind == .complete)
        switch exchange.kind {
        case .request:
            if message.kind == .complete {
                pending.removeValue(forKey: id)
                exchange.replies.yield(reply)
                exchange.replies.finish()
            }
        case .requestStream:
            if case .dropped = exchange.replies.yield(reply) {
                pending.removeValue(forKey: id)
                exchange.replies.finish(throwing: RoonClientError.subscriptionOverflow)
            } else if reply.isComplete {
                pending.removeValue(forKey: id)
                exchange.replies.finish()
            }
        case .registration:
            if message.name == "Registered" {
                serverRegistered = true
                if message.kind == .continue { registrationID = id }
                pending.removeValue(forKey: id)
                exchange.replies.yield(reply)
                exchange.replies.finish()
            } else if message.kind == .complete {
                pending.removeValue(forKey: id)
                exchange.replies.finish(throwing: RoonClientError.serviceResponse(message.name))
            }
        case .subscription(let unsubscribe):
            if message.kind == .continue {
                if unsubscribe == Self.unsubscribeZones { zoneIndex.receive(reply, subscriptionID: id) }
                if case .dropped = exchange.replies.yield(reply) {
                    exchange.replies.finish(throwing: RoonClientError.subscriptionOverflow)
                    await cancel(id, in: session)
                }
            } else {
                pending.removeValue(forKey: id)
                if unsubscribe == Self.unsubscribeZones { zoneIndex.end(subscriptionID: id) }
                if message.name == "Unsubscribed" {
                    exchange.replies.yield(reply)
                    exchange.replies.finish()
                } else if message.name == "Success" {
                    exchange.replies.finish()
                } else {
                    exchange.replies.finish(throwing: RoonClientError.serviceResponse(message.name))
                }
            }
        }
    }

    private func dispatch(_ message: MOOMessage, in session: UUID) async throws {
        guard let socket = transport else { return }
        let id = message.requestID
        func finish(_ name: String) async throws {
            try await socket.send(MOOMessage(kind: .complete, name: name, requestID: id).encoded())
        }
        // IDs in the inbound direction are independent from our own pending requests.
        guard incoming[id] == nil else { throw RoonClientError.serviceResponse("Duplicate inbound Request-Id") }
        if message.name == "com.roonlabs.ping:1/ping" {
            try await finish("Success")
            return
        }
        guard serverRegistered else {
            try await finish("InvalidRequest")
            return
        }
        let parts = message.name.split(separator: "/", maxSplits: 1)
        guard parts.count == 2, let provider = providers[String(parts[0])] else {
            try await finish("InvalidRequest")
            return
        }
        let method = String(parts[1])
        let coreID: String
        switch state {
        case .registering(let id): coreID = id
        case .connected(let core): coreID = core.coreID
        default:
            try await finish("InvalidRequest")
            return
        }

        var subscription: SubscriptionID?
        if method.hasPrefix("subscribe_") || method.hasPrefix("unsubscribe_") {
            guard let body = message.body, let key = try? JSONDecoder().decode(SubscriptionKey.self, from: body) else {
                try await finish("InvalidRequest")
                return
            }
            if method.hasPrefix("unsubscribe_") {
                let subscribeMethod = String(method.dropFirst(2))
                let name = String(parts[0]) + "/" + subscribeMethod
                let key = SubscriptionID(name: name, key: key.value)
                guard let original = subscriptions[key], let request = incoming[original] else {
                    let known = provider.subscriptionMethods.contains(subscribeMethod) || observedSubscriptionMethods.contains(name)
                    try await finish(known ? "Unsubscribed" : "InvalidRequest")
                    return
                }
                removeIncoming(original, token: request.token)
                request.task.cancel()
                try await finish("Unsubscribed")
                return
            }
            let keyID = SubscriptionID(name: message.name, key: key.value)
            guard subscriptions[keyID] == nil else {
                try await finish("InvalidRequest")
                return
            }
            subscription = keyID
            subscriptions[keyID] = id
        }

        let request = RoonServiceRequest(method: method, body: message.body, contentType: message.contentType,
                                         coreID: coreID, connectionID: session)
        let token = UUID()
        let task = Task { [weak self] in
            do {
                try Task.checkCancellation()
                // Requests can follow Registered before the application finishes saving its token
                // or binding this Core to the shared pairing service. Handlers may call back into it.
                try await self?.waitForRegistration(in: session)
                let result = try await provider.handle(request)
                try Task.checkCancellation()
                switch result {
                case .complete(let reply):
                    try await self?.sendInbound(reply, complete: true, id: id, token: token, session: session)
                case .stream(let responses):
                    for try await response in responses {
                        try await self?.sendInbound(response, complete: false, id: id, token: token, session: session)
                    }
                    try await self?.sendInbound(.init(name: "Success"), complete: true, id: id, token: token, session: session)
                case .messages(let responses):
                    for try await response in responses {
                        try await self?.sendInbound(response, complete: response.isComplete, id: id, token: token, session: session)
                        if response.isComplete { return }
                    }
                    try await self?.sendInbound(.init(name: "Success"), complete: true, id: id, token: token, session: session)
                }
            } catch {
                if !Task.isCancelled {
                    try? await self?.sendInbound(.init(name: "InvalidRequest"), complete: true,
                                                 id: id, token: token, session: session)
                }
            }
        }
        incoming[id] = Incoming(token: token, task: task, subscription: subscription)
    }

    private struct SubscriptionKey: Decodable {
        let value: String
        private enum CodingKeys: String, CodingKey { case key = "subscription_key" }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            if let string = try? fields.decode(String.self, forKey: .key) {
                value = string
            } else {
                value = String(try fields.decode(UInt64.self, forKey: .key))
            }
        }
    }

    private func waitForRegistration(in session: UUID) async throws {
        try check(session)
        if case .registering = state {
            for await transition in connectionStates() {
                try check(session)
                if case .connected = transition { break }
            }
        }
        try check(session)
        guard case .connected = state else { throw RoonClientError.notRegistered }
        try await pairingBinding?.value
        try check(session)
    }

    private func sendInbound(_ response: RoonResponse, complete: Bool, id: UInt64, token: UUID, session: UUID) async throws {
        try check(session)
        guard incoming[id]?.token == token, let socket = transport else { throw CancellationError() }
        let message = MOOMessage(kind: complete ? .complete : .continue, name: response.name, requestID: id,
                                 body: response.body, contentType: response.contentType)
        let data = try message.encoded()
        if complete {
            removeIncoming(id, token: token)
        } else if let subscription = incoming[id]?.subscription {
            observedSubscriptionMethods.insert(subscription.name)
        }
        do {
            try await socket.send(data)
        } catch {
            await end(session, error: error)
            throw error
        }
    }

    private func removeIncoming(_ id: UInt64, token: UUID) {
        guard incoming[id]?.token == token, let request = incoming.removeValue(forKey: id) else { return }
        if let key = request.subscription { subscriptions.removeValue(forKey: key) }
    }

    private func cancel(_ id: UInt64, in session: UUID) async {
        guard session == sessionID, let transport, let exchange = pending.removeValue(forKey: id),
              case .subscription(let unsubscribe) = exchange.kind else { return }
        if unsubscribe == Self.unsubscribeZones { zoneIndex.end(subscriptionID: id) }
        do {
            let body = try JSONEncoder().encode(["subscription_key": id])
            let frame = try MOOMessage(kind: .request, name: unsubscribe, requestID: allocateID(), body: body).encoded()
            try await transport.send(frame)
        } catch {
            await end(session, error: error)
        }
    }

    private func end(_ session: UUID, error: any Error) async {
        guard session == sessionID, let socket = transport else { return }
        transport = nil
        zoneIndex = RoonZoneIndex()
        state = .disconnected
        reader?.cancel()
        reader = nil
        registrationID = nil
        serverRegistered = false
        let binding = pairingBinding
        pairingBinding = nil
        binding?.cancel()
        for request in incoming.values { request.task.cancel() }
        incoming.removeAll()
        subscriptions.removeAll()
        observedSubscriptionMethods.removeAll()
        for exchange in pending.values { exchange.replies.finish(throwing: error) }
        pending.removeAll()
        _ = await binding?.result
        await pairing?.disconnected(session: session)
        await socket.close()
    }
}
