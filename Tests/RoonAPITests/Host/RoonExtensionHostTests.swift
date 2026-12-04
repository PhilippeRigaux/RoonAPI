import Foundation
import Testing
@testable import RoonAPI

private enum HostTestError: Error { case timeout }

private func eventually(_ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !(await condition()) {
        guard ContinuousClock.now < deadline else { throw HostTestError.timeout }
        try await Task.sleep(for: .milliseconds(5))
    }
}

private actor HostSocket: RoonWebSocketTransport {
    let id: String
    let authorize: Bool
    var closed = false
    var registered = false
    private let input = AsyncThrowingStream<Data, Error>.makeStream()

    init(id: String, authorize: Bool) {
        self.id = id
        self.authorize = authorize
    }

    func send(_ bytes: Data) throws {
        let request = try MOOMessage(decoding: bytes)
        guard request.kind == .request else { return }
        let name: String
        let kind: MOOMessage.Kind
        let body: [String: String]
        switch request.name {
        case "com.roonlabs.registry:1/info":
            name = "Info"
            kind = .complete
            body = ["core_id": id]
        case "com.roonlabs.registry:1/register":
            registered = true
            guard authorize else { return }
            name = "Registered"
            kind = .continue
            body = ["core_id": id, "display_name": id, "token": "test-token"]
        default:
            name = "Success"
            kind = .complete
            body = [:]
        }
        let message = MOOMessage(kind: kind, name: name, requestID: request.requestID,
                                 body: try JSONEncoder().encode(body))
        input.continuation.yield(try message.encoded())
    }

    func pair() throws {
        let message = MOOMessage(kind: .request, name: "com.roonlabs.pairing:1/pair", requestID: 100)
        input.continuation.yield(try message.encoded())
    }

    func receive() async throws -> Data {
        var iterator = input.stream.makeAsyncIterator()
        guard let data = try await iterator.next() else { throw RoonWebSocketError.closed }
        return data
    }

    func close() {
        closed = true
        input.continuation.finish()
    }
}

/// Synchronous factory and discovery injection points are called from different actors.
private final class HostTestNetwork: @unchecked Sendable {
    private let lock = NSLock()
    typealias Stream = AsyncThrowingStream<RoonDiscoveredServer, Error>
    private var sources: [Stream.Continuation] = []
    private var sockets: [Int: [HostSocket]] = [:]
    private var queryEnabled: (@Sendable () -> Bool)?

    func announcements(_ shouldQuery: @escaping @Sendable () -> Bool) -> Stream {
        let (stream, continuation) = Stream.makeStream()
        lock.withLock {
            sources.append(continuation)
            queryEnabled = shouldQuery
        }
        return stream
    }

    var starts: Int { lock.withLock { sources.count } }
    var queries: Bool { lock.withLock { queryEnabled?() ?? true } }
    var created: Int { lock.withLock { sockets.values.map(\.count).reduce(0, +) } }
    func socket(_ port: Int) -> HostSocket? { lock.withLock { sockets[port]?.last } }

    func announce(_ uniqueID: String, _ port: Int) {
        let source = lock.withLock { sources.last }
        source?.yield(.init(uniqueID: uniqueID, host: "localhost", port: port))
    }

    func makeSocket(_ url: URL) -> any RoonWebSocketTransport {
        let port = url.port!
        // Ports 1001 and 1002 reach the same Core on alternate interfaces.
        let id = (port == 1001 || port == 1002) ? "studio" : "office"
        let socket = HostSocket(id: id, authorize: port != 1004)
        lock.withLock { sockets[port, default: []].append(socket) }
        return socket
    }

    func host(pairing: RoonPairing? = nil) -> RoonExtensionHost {
        let config = RoonExtension(extensionID: "test.host", displayName: "Host test", displayVersion: "1",
                                   publisher: "Example", email: "example@example.org")
        return RoonExtensionHost(configuration: config, pairing: pairing,
                                 makeTransport: makeSocket, announcements: announcements)
    }
}

private actor HostEventLog {
    private(set) var changes: [String] = []

    func record(_ event: RoonHostEvent) {
        switch event {
        case .found(let server): changes.append("found " + server.core.coreID)
        case .lost(let server): changes.append("lost " + server.core.coreID)
        case .paired(let server): changes.append("paired " + server.core.coreID)
        case .unpaired(let server): changes.append("unpaired " + server.core.coreID)
        default: break
        }
    }
}

struct RoonExtensionHostTests {
    @Test func discoveryDeduplicatesAnnouncedAndRegisteredIdentities() async throws {
        let network = HostTestNetwork()
        let host = network.host()
        let events = await host.events()
        let log = HostEventLog()
        let observer = Task { for await event in events { await log.record(event) } }
        defer { observer.cancel() }

        await host.startDiscovery()
        await host.startDiscovery()
        try await eventually { network.starts == 1 }
        network.announce("id-one", 1001)
        network.announce("id-one", 1001)
        try await eventually { await host.connections.count == 1 }
        let first = try await host.connect(host: "LOCALHOST", port: 1001)
        #expect(network.created == 1)

        let sameCore = try await host.connect(host: "localhost", port: 1002)
        #expect(first.client === sameCore.client)
        network.announce("id-alias", 1002)
        network.announce("id-alias", 1002)
        network.announce("id-two", 1003)
        try await eventually { await host.connections.count == 2 }
        #expect(network.created == 3)
        let reply = try await first.client.request("test.service:1/echo")
        #expect(reply.name == "Success")

        await host.stopDiscovery()
        await host.stopDiscovery()
        #expect(await host.connections.count == 2)
        await host.disconnectAll()
        try await eventually { await log.changes.count == 4 }
        #expect(await log.changes.filter { $0 == "found studio" }.count == 1)
        #expect(await log.changes.filter { $0 == "lost office" }.count == 1)
        network.announce("id-one", 1001)
        await host.startDiscovery()
        try await eventually { network.starts == 2 }
        #expect(await host.connections.isEmpty)
        network.announce("id-one", 1001)
        try await eventually { await host.connections.count == 1 }
        #expect(network.created == 4)
        await host.stopDiscovery()
        await host.disconnectAll()
    }

    @Test func selectedClientChangesAndReconnectsAfterLoss() async throws {
        let network = HostTestNetwork()
        let host = network.host(pairing: RoonPairing())
        let stream = await host.events()
        let log = HostEventLog()
        let observer = Task { for await event in stream { await log.record(event) } }
        defer { observer.cancel() }
        await host.startDiscovery()
        try await eventually { network.starts == 1 }
        let studio = try await host.connect(host: "localhost", port: 1001)
        try await eventually { await host.pairedConnection?.client === studio.client }
        #expect(!network.queries)
        let office = try await host.connect(host: "localhost", port: 1003)
        let socket = try #require(network.socket(1003))
        try await socket.pair()
        try await eventually { await host.pairedConnection?.client === office.client }
        await socket.close()
        try await eventually { await host.connections.count == 1 }
        #expect(await host.pairedConnection == nil)
        #expect(network.queries)
        network.announce("office", 1003)
        try await eventually { await host.pairedConnection?.core.coreID == "office" }
        #expect(await host.pairedConnection?.client !== office.client)
        try await eventually { await log.changes.filter { $0 == "paired office" }.count == 2 }
        #expect(await log.changes.contains("unpaired studio"))
        #expect(await log.changes.contains("lost office"))
        await host.stopDiscovery()
        await host.disconnectAll()
    }

    @Test func cancellationAndDisconnectReleasePendingAuthorization() async throws {
        let network = HostTestNetwork()
        let host = network.host()
        let waiting = Task { try await host.connect(host: "localhost", port: 1004) }
        try await eventually { await network.socket(1004)?.registered == true }
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
        try await eventually { await network.socket(1004)?.closed == true }

        let again = Task { try await host.connect(host: "localhost", port: 1004) }
        try await eventually { network.created == 2 }
        await host.disconnectAll()
        await #expect(throws: RoonClientError.disconnected) { try await again.value }
        #expect(await host.connections.isEmpty)
    }
}
