import Foundation
import Testing
@testable import RoonAPI

private enum ScriptError: Error { case noRequest }

/// Each fixture exchanges actual MOO-encoded bytes in both directions.
private actor ScriptedSocket: RoonWebSocketTransport {
    private var outgoing: [MOOMessage] = []
    private var inbound: [Data] = []
    private var waiter: CheckedContinuation<Data, any Error>?
    private var closed = false

    func send(_ bytes: Data) throws {
        guard !closed else { throw RoonWebSocketError.closed }
        outgoing.append(try MOOMessage(decoding: bytes))
    }

    func receive() async throws -> Data {
        guard !closed else { throw RoonWebSocketError.closed }
        if !inbound.isEmpty { return inbound.removeFirst() }
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }

    func close() {
        closed = true
        waiter?.resume(throwing: RoonWebSocketError.closed)
        waiter = nil
    }

    func push(_ kind: MOOMessage.Kind, _ name: String, _ id: UInt64, _ json: String? = nil) throws {
        let data = try MOOMessage(kind: kind, name: name, requestID: id, body: json.map { Data($0.utf8) }).encoded()
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: data)
        } else {
            inbound.append(data)
        }
    }

    func next() async throws -> MOOMessage {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(4))
        while outgoing.isEmpty {
            guard clock.now < deadline else { throw ScriptError.noRequest }
            try await Task.sleep(for: .milliseconds(2))
        }
        return outgoing.removeFirst()
    }
}

private let app = RoonExtension(extensionID: "test.session", displayName: "Session test", displayVersion: "1",
                                publisher: "Test", email: "extension@example.org")

private func registrationRequest(_ socket: ScriptedSocket, coreID: String) async throws -> MOOMessage {
    let info = try await socket.next()
    #expect(info.name == "com.roonlabs.registry:1/info")
    #expect(info.body == nil)
    try await socket.push(.complete, "Info", info.requestID, #"{"core_id":"\#(coreID)"}"#)
    let register = try await socket.next()
    #expect(register.name == "com.roonlabs.registry:1/register")
    return register
}

private func authorize(_ socket: ScriptedSocket, _ register: MOOMessage, coreID: String) async throws {
    let json = #"{"core_id":"\#(coreID)","display_name":"Test Roon","display_version":"2","token":"renewed","provided_services":["com.roonlabs.transport:2"]}"#
    try await socket.push(.continue, "Registered", register.requestID, json)
}

private func jsonObject(_ message: MOOMessage) throws -> [String: Any] {
    let data = try #require(message.body)
    return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

@Test func sessionRegistersWithTheCorrectTokenAndHandlesIncomingRequests() async throws {
    let store = RoonMemoryTokenStore()
    await store.save("old", for: "core-a", extensionID: app.extensionID)
    await store.save("other", for: "other-core", extensionID: app.extensionID)
    let socket = ScriptedSocket()
    let client = RoonClient(configuration: app, tokenStore: store) { url in
        #expect(url.absoluteString == "ws://localhost:9330/api")
        return socket
    }
    let connection = Task { try await client.connect(host: "localhost", port: 9330) }
    let register = try await registrationRequest(socket, coreID: "core-a")
    let body = try jsonObject(register)
    #expect(body["token"] as? String == "old")
    #expect(body["extension_id"] as? String == app.extensionID)
    #expect(body["provided_services"] as? [String] == ["com.roonlabs.ping:1"])
    try await socket.push(.continue, "Waiting", register.requestID)
    // An unsolicited request can reuse the same numeric ID as our outbound registration.
    try await socket.push(.request, "com.roonlabs.ping:1/ping", register.requestID)
    let pong = try await socket.next()
    #expect(pong.kind == .complete && pong.name == "Success" && pong.requestID == register.requestID)
    #expect(await client.state == .registering(coreID: "core-a"))
    try await authorize(socket, register, coreID: "core-a")
    let core = try await connection.value
    #expect(core.coreID == "core-a" && core.providedServices == ["com.roonlabs.transport:2"])
    #expect(await store.token(for: "core-a", extensionID: app.extensionID) == "renewed")
    #expect(await store.token(for: "other-core", extensionID: app.extensionID) == "other")
    await client.disconnect()
}

@Test func interleavedRepliesAndSubscriptionCancellation() async throws {
    let socket = ScriptedSocket()
    let client = RoonClient(configuration: app) { _ in socket }
    let connection = Task { try await client.connect(host: "localhost", port: 9330) }
    let register = try await registrationRequest(socket, coreID: "core")
    #expect(try jsonObject(register)["token"] == nil)
    try await authorize(socket, register, coreID: "core")
    _ = try await connection.value

    let stream = try await client.subscribe("com.roonlabs.transport:2/subscribe_zones")
    let sub = try await socket.next()
    let key = try #require(try jsonObject(sub)["subscription_key"] as? Int)
    let first = Task { try await client.request("com.test/first") }
    let a = try await socket.next()
    let second = Task { try await client.request("com.test/second") }
    let b = try await socket.next()
    try await socket.push(.continue, "Subscribed", sub.requestID, #"{"zones":[]}"#)
    try await socket.push(.complete, "Second", b.requestID)
    try await socket.push(.continue, "Changed", sub.requestID, #"{"zones_removed":["z"]}"#)
    try await socket.push(.complete, "First", a.requestID)
    #expect(try await first.value.name == "First")
    #expect(try await second.value.name == "Second")
    var iterator = stream.makeAsyncIterator()
    #expect(try await iterator.next()?.name == "Subscribed")
    #expect(try await iterator.next()?.name == "Changed")

    let waiting = Task {
        var next = stream.makeAsyncIterator()
        return try await next.next()
    }
    waiting.cancel()
    _ = try await waiting.value
    let unsub = try await socket.next()
    #expect(unsub.name == "com.roonlabs.transport:2/unsubscribe_zones")
    #expect(try jsonObject(unsub)["subscription_key"] as? Int == key)
    #expect(unsub.requestID != sub.requestID)

    let pending = Task { try await client.request("com.test/blocked") }
    _ = try await socket.next()
    try await socket.push(.complete, "Unregistered", register.requestID)
    await #expect(throws: RoonClientError.serviceResponse("Unregistered")) { try await pending.value }
    #expect(await client.state == .disconnected)
}

@Test func cancelAuthorizationAndReconnectToAnotherCore() async throws {
    let one = ScriptedSocket()
    let two = ScriptedSocket()
    let store = RoonMemoryTokenStore()
    await store.save("elsewhere", for: "one", extensionID: app.extensionID)
    let client = RoonClient(configuration: app, tokenStore: store) { $0.port == 1234 ? one : two }
    let first = Task { try await client.connect(host: "localhost", port: 1234) }
    _ = try await registrationRequest(one, coreID: "one")
    first.cancel()
    await #expect(throws: CancellationError.self) { try await first.value }
    #expect(await client.state == .disconnected)
    let second = Task { try await client.connect(host: "localhost", port: 5678) }
    let register = try await registrationRequest(two, coreID: "two")
    #expect(try jsonObject(register)["token"] == nil)
    try await two.push(.complete, "NotAuthorized", register.requestID)
    await #expect(throws: RoonClientError.serviceResponse("NotAuthorized")) { try await second.value }
    #expect(await client.state == .disconnected)
}

@Test func persistedTokensAreScopedByCoreAndExtension() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("tokens.json")
    let first = RoonFileTokenStore(url: url)
    #expect(try await first.token(for: "server", extensionID: "a") == nil)
    try await first.save("first", for: "server", extensionID: "a")
    try await first.save("second", for: "server", extensionID: "b")
    let reopened = RoonFileTokenStore(url: url)
    #expect(try await reopened.token(for: "server", extensionID: "a") == "first")
    #expect(try await reopened.token(for: "server", extensionID: "b") == "second")
    #expect(try await reopened.token(for: "other", extensionID: "a") == nil)
}

@Test func pairingAcrossCoresPersistsSelectionAndScopesSubscriptionsByConnection() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("pairing.json")
    let pairing = try RoonPairing(persistingTo: file)
    var events = await pairing.events().makeAsyncIterator()
    let a = ScriptedSocket()
    let b = ScriptedSocket()
    let clientA = RoonClient(configuration: app, pairing: pairing) { _ in a }
    let clientB = RoonClient(configuration: app, pairing: pairing) { _ in b }
    let connectionA = Task { try await clientA.connect(host: "one.local", port: 11_001) }
    let registerA = try await registrationRequest(a, coreID: "one")
    #expect(try jsonObject(registerA)["provided_services"] as? [String] == ["com.roonlabs.ping:1", "com.roonlabs.pairing:1"])
    try await authorize(a, registerA, coreID: "one")
    let coreA = try await connectionA.value
    #expect(await events.next() == .paired(coreA))
    let connectionB = Task { try await clientB.connect(host: "two.local", port: 11_002) }
    let registerB = try await registrationRequest(b, coreID: "two")
    try await authorize(b, registerB, coreID: "two")
    let coreB = try await connectionB.value

    let prefix = "com.roonlabs.pairing:1/"
    for socket in [a, b] {
        try await socket.push(.request, prefix + "subscribe_pairing", 200, #"{"subscription_key":"42"}"#)
        let reply = try await socket.next()
        #expect(reply.kind == .continue && reply.name == "Subscribed" && reply.requestID == 200)
        #expect(try jsonObject(reply)["paired_core_id"] as? String == "one")
    }
    try await a.push(.request, prefix + "unsubscribe_pairing", 201, #"{"subscription_key":42}"#)
    let unsubscribed = try await a.next()
    #expect(unsubscribed.name == "Unsubscribed" && unsubscribed.requestID == 201)
    try await a.push(.request, prefix + "unsubscribe_pairing", 203, #"{"subscription_key":"42"}"#)
    let repeated = try await a.next()
    #expect(repeated.name == "Unsubscribed" && repeated.requestID == 203)

    try await b.push(.request, prefix + "pair", 201)
    let first = try await b.next()
    let second = try await b.next()
    let changed = try #require([first, second].first(where: { $0.kind == .continue }))
    #expect(changed.name == "Changed" && changed.requestID == 200)
    #expect(try jsonObject(changed)["paired_core_id"] as? String == "two")
    let acknowledgement = try #require([first, second].first(where: { $0.kind == .complete }))
    #expect(acknowledgement.name == "Success" && acknowledgement.requestID == 201)
    #expect(await events.next() == .unpaired(coreA))
    #expect(await events.next() == .paired(coreB))
    try await a.push(.request, prefix + "get_pairing", 202)
    let queried = try await a.next()
    #expect(queried.requestID == 202 && queried.name == "Success")
    #expect(try jsonObject(queried)["paired_core_id"] as? String == "two")
    await clientB.disconnect()
    #expect(await events.next() == .unpaired(coreB))
    #expect(await pairing.pairedCore == nil)
    #expect(await pairing.pairedCoreID == "two")
    await clientA.disconnect()

    let restored = try RoonPairing(persistingTo: file)
    let other = ScriptedSocket()
    let client = RoonClient(configuration: app, pairing: restored) { _ in other }
    let connection = Task { try await client.connect(host: "one.local", port: 11_001) }
    let register = try await registrationRequest(other, coreID: "one")
    try await authorize(other, register, coreID: "one")
    _ = try await connection.value
    #expect(await restored.pairedCore == nil)
    #expect(await restored.pairedCoreID == "two")
    await client.disconnect()
}

private actor RequestingService: RoonServiceProvider {
    nonisolated let serviceName = "com.example.test:1"
    weak var client: RoonClient?
    func use(_ client: RoonClient) { self.client = client }

    func handle(_ request: RoonServiceRequest) async throws -> RoonServiceResult {
        guard request.method == "exchange", let client else { return .complete(.init(name: "InvalidRequest")) }
        let response = try await client.request("com.example.core:1/lookup")
        return .complete(response)
    }
}

@Test func providedServiceCanQueryTheSameCoreWhileHandlingItsRequest() async throws {
    let socket = ScriptedSocket()
    let service = RequestingService()
    let client = RoonClient(configuration: app, providedServices: [service]) { _ in socket }
    await service.use(client)
    var states = await client.connectionStates().makeAsyncIterator()
    let connection = Task { try await client.connect(host: "core.local", port: 1234) }
    let register = try await registrationRequest(socket, coreID: "core")
    #expect(try jsonObject(register)["provided_services"] as? [String] == ["com.roonlabs.ping:1", service.serviceName])
    try await socket.push(.continue, "Registered", register.requestID,
        #"{"core_id":"core","display_name":"Core","token":"authorized","http_port":"1235","extension_host":"bridge.local"}"#)
    let core = try await connection.value
    #expect(core.host == "core.local" && core.httpPort == 1235 && core.extensionHost == "bridge.local")
    let metadata = try #require(JSONSerialization.jsonObject(with: core.registrationMetadata) as? [String: Any])
    #expect(metadata["token"] == nil)
    #expect(metadata["extension_host"] as? String == "bridge.local")

    #expect(await states.next() == .disconnected)
    #expect(await states.next() == .connecting)
    #expect(await states.next() == .registering(coreID: "core"))
    #expect(await states.next() == .connected(core))
    try await socket.push(.request, service.serviceName + "/exchange", 2)
    let query = try await socket.next()
    #expect(query.name == "com.example.core:1/lookup" && query.requestID == 2)
    try await socket.push(.complete, "Success", query.requestID, #"{"answer":42}"#)
    let answer = try await socket.next()
    #expect(answer.kind == .complete && answer.requestID == 2)
    #expect(try jsonObject(answer)["answer"] as? Int == 42)
    try await socket.push(.request, service.serviceName + "/subscribe_unknown", 12, #"{"subscription_key":true}"#)
    #expect(try await socket.next().name == "InvalidRequest")
    await client.disconnect()
    #expect(await states.next() == .disconnected)
}

@Test func ordinaryStreamingRequestPreservesTerminalStatusAndItsPayload() async throws {
    let socket = ScriptedSocket()
    let client = RoonClient(configuration: app) { _ in socket }
    let connection = Task { try await client.connect(host: "core.local", port: 1234) }
    let register = try await registrationRequest(socket, coreID: "core")
    try await authorize(socket, register, coreID: "core")
    _ = try await connection.value
    let stream = try await client.requestStream("com.example:1/run", body: Data(#"{"action":"run"}"#.utf8))
    let request = try await socket.next()
    #expect(try jsonObject(request)["subscription_key"] == nil)
    try await socket.push(.continue, "Started", request.requestID)
    try await socket.push(.complete, "Failed", request.requestID, #"{"reason":"stopped"}"#)
    var iterator = stream.makeAsyncIterator()
    let progress = try #require(try await iterator.next())
    #expect(!progress.isComplete && progress.name == "Started")
    let result = try #require(try await iterator.next())
    #expect(result.isComplete && result.name == "Failed" && result.body == Data(#"{"reason":"stopped"}"#.utf8))
    #expect(try await iterator.next() == nil)
    await client.disconnect()
}

private actor PausedTokenStore: RoonTokenStore {
    private var resumeSave: CheckedContinuation<Void, Never>?
    private var started: CheckedContinuation<Void, Never>?
    func token(for coreID: String, extensionID: String) -> String? { nil }
    func save(_ token: String, for coreID: String, extensionID: String) async {
        await withCheckedContinuation { continuation in
            resumeSave = continuation
            started?.resume()
            started = nil
        }
    }
    func waitForSave() async {
        guard resumeSave == nil else { return }
        await withCheckedContinuation { started = $0 }
    }
    func release() {
        resumeSave?.resume()
        resumeSave = nil
    }
}

@Test func servicesStartOnlyAfterAuthorizationAndTokenStorageWhileReaderRemainsResponsive() async throws {
    let store = PausedTokenStore()
    let socket = ScriptedSocket()
    let service = RequestingService()
    let client = RoonClient(configuration: app, tokenStore: store, providedServices: [service]) { _ in socket }
    await service.use(client)
    let connection = Task { try await client.connect(host: "core.local", port: 1234) }
    let register = try await registrationRequest(socket, coreID: "core")
    let name = service.serviceName + "/exchange"
    try await socket.push(.request, name, 400)
    #expect(try await socket.next().name == "InvalidRequest")

    try await authorize(socket, register, coreID: "core")
    await store.waitForSave()
    try await socket.push(.request, name, 401)
    try await socket.push(.request, "com.roonlabs.ping:1/ping", 402)
    let ping = try await socket.next()
    #expect(ping.name == "Success" && ping.requestID == 402)
    await store.release()
    _ = try await connection.value
    let query = try await socket.next()
    #expect(query.name == "com.example.core:1/lookup")
    try await socket.push(.complete, "Success", query.requestID)
    let reply = try await socket.next()
    #expect(reply.name == "Success" && reply.requestID == 401)
    await client.disconnect()
}

@Test func failingCustomPairingPersistenceKeepsEarlierSelection() async throws {
    let pairing = RoonPairing(pairedCoreID: "previous") { _ in throw CocoaError(.fileWriteNoPermission) }
    let socket = ScriptedSocket()
    let client = RoonClient(configuration: app, pairing: pairing) { _ in socket }
    let connection = Task { try await client.connect(host: "core.local", port: 1234) }
    let register = try await registrationRequest(socket, coreID: "current")
    try await authorize(socket, register, coreID: "current")
    _ = try await connection.value
    try await socket.push(.request, "com.roonlabs.pairing:1/pair", 10)
    #expect(try await socket.next().name == "InvalidRequest")
    #expect(await pairing.pairedCoreID == "previous")
    #expect(await pairing.pairedCore == nil)
    await client.disconnect()
}

@Test func registryAdvertisesEachRequestedServiceOnceWithRequiredTakingPrecedence() async throws {
    let audio = RoonAudioInput.serviceName
    let transport = "com.roonlabs.transport:2"
    let browse = "com.roonlabs.browse:1"
    let image = "com.roonlabs.image:1"
    let withDefaults = RoonExtension(extensionID: app.extensionID, displayName: "Test", displayVersion: "1",
                                     publisher: "Test", email: app.email, requiredServices: [audio, transport, audio])
    let withDuplicates = RoonExtension(extensionID: app.extensionID, displayName: "Test", displayVersion: "1",
                                       publisher: "Test", email: app.email, requiredServices: [audio, transport, audio],
                                       optionalServices: [image, audio, image, transport, browse, browse])
    for (configuration, optional) in [(withDefaults, [browse, image]), (withDuplicates, [image, browse])] {
        #expect(configuration.requiredServices == [audio, transport])
        #expect(configuration.optionalServices == optional)
        let socket = ScriptedSocket()
        let client = RoonClient(configuration: configuration) { _ in socket }
        let connection = Task { try await client.connect(host: "core.local", port: 1234) }
        let register = try await registrationRequest(socket, coreID: "core")
        let fields = try jsonObject(register)
        #expect(fields["required_services"] as? [String] == [audio, transport])
        #expect(fields["optional_services"] as? [String] == optional)
        try await authorize(socket, register, coreID: "core")
        _ = try await connection.value
        await client.disconnect()
    }
}
