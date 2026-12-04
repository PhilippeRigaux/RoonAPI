import Foundation
import RoonAPI

/// In-process peer of the real Swift client. The transport boundary carries binary MOO messages.
actor DemoCore: RoonWebSocketTransport {
    typealias Object = [String: Any]
    private var inbox: [Data] = []
    private var receiver: CheckedContinuation<Data, Error>?
    private var closed = false
    private var nextServerID = 10_000
    private var calls: [Int: AsyncThrowingStream<RoonResponse, Error>.Continuation] = [:]
    private var providerSubscriptions: [String: Int] = [:]
    private var unsubscribeTargets: [Int: Int] = [:]
    private var timer: Task<Void, Never>?
    var subscriptions: [Int: DemoSubscription] = [:]
    var publishedZones: [Int: Set<String>] = [:]
    var zones: [DemoZone]
    var outputs: [DemoOutput]
    var stacks: [String: [DemoShelf]] = [:]
    var audioSessions: [Int: DemoAudioSession] = [:]
    var nextAudioID = 1
    var nextQueueID = 100
    var nextZoneID = 4

    init() {
        let names = ["Listening Room", "Studio", "Kitchen"]
        outputs = names.indices.map { DemoOutput(id: "output-\($0 + 1)", name: names[$0]) }
        zones = names.indices.map { index in
            let queue = (0..<4).map { offset in
                DemoQueueEntry(id: index * 10 + offset + 1, record: (index * 3 + offset) % DemoRecord.catalog.count)
            }
            return DemoZone(id: "zone-\(index + 1)", name: names[index],
                            outputIDs: ["output-\(index + 1)"], queue: queue)
        }
    }

    /// Sends a Core-initiated request through RoonClient to a registered extension service.
    func invoke(_ name: String, body: [String: RoonJSONValue] = [:]) throws -> AsyncThrowingStream<RoonResponse, Error> {
        guard !closed else { throw RoonWebSocketError.closed }
        nextServerID += 1
        let id = nextServerID
        let (stream, continuation) = AsyncThrowingStream<RoonResponse, Error>.makeStream()
        calls[id] = continuation
        if let key = body["subscription_key"] {
            let suffix = "/" + String(describing: key)
            if let range = name.range(of: "/unsubscribe_") {
                let subscribe = name.replacingCharacters(in: range, with: "/subscribe_")
                if let original = providerSubscriptions.removeValue(forKey: subscribe + suffix) {
                    unsubscribeTargets[id] = original
                }
            } else if name.contains("/subscribe_") {
                providerSubscriptions[name + suffix] = id
            }
        }
        continuation.onTermination = { [weak self] _ in Task { await self?.forget(id) } }
        let bytes = body.isEmpty ? nil : try JSONEncoder().encode(body)
        enqueue(encode("REQUEST", name, id, data: bytes, type: "application/json"))
        return stream
    }

    private func forget(_ id: Int) {
        calls[id] = nil
        providerSubscriptions = providerSubscriptions.filter { $0.value != id }
    }

    func receive() async throws -> Data {
        guard !closed else { throw RoonWebSocketError.closed }
        if !inbox.isEmpty { return inbox.removeFirst() }
        guard receiver == nil else { throw RoonClientError.serviceResponse("Concurrent receive") }
        return try await withCheckedThrowingContinuation { receiver = $0 }
    }

    func close() {
        closed = true
        timer?.cancel()
        timer = nil
        receiver?.resume(throwing: RoonWebSocketError.closed)
        receiver = nil
        for call in calls.values { call.finish(throwing: RoonWebSocketError.closed) }
        calls.removeAll()
        providerSubscriptions.removeAll()
        unsubscribeTargets.removeAll()
        subscriptions.removeAll()
        audioSessions.removeAll()
        inbox.removeAll()
    }

    func send(_ message: Data) throws {
        guard !closed else { throw RoonWebSocketError.closed }
        guard let frame = DemoFrame(message) else { throw RoonClientError.serviceResponse("Invalid MOO frame") }
        if frame.verb != "REQUEST" {
            let done = frame.verb == "COMPLETE"
            if let call = calls[frame.id] {
                call.yield(.init(name: frame.name, body: frame.body, contentType: frame.type, isComplete: done))
                if done { call.finish(); forget(frame.id) }
            }
            if done, let target = unsubscribeTargets.removeValue(forKey: frame.id) {
                calls.removeValue(forKey: target)?.finish()
            }
            return
        }
        let args = try frame.body.flatMap { try JSONSerialization.jsonObject(with: $0) as? Object } ?? [:]
        let parts = frame.name.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { reply(frame.id, "InvalidRequest"); return }
        let method = parts[1]
        switch parts[0] {
        case "com.roonlabs.registry:1":
            if method == "info" {
                reply(frame.id, "Success", ["core_id": "offline-core"])
            } else if method == "register" {
                reply(frame.id, "Registered", ["core_id": "offline-core", "display_name": "Studio Demo Server",
                      "display_version": "Demo 1.0", "token": "offline-only", "http_port": 9330,
                      "provided_services": ["com.roonlabs.transport:2", "com.roonlabs.browse:1",
                                            "com.roonlabs.image:1", "com.roonlabs.audioinput:1"]], ongoing: true)
                nextServerID += 1
                enqueue(encode("REQUEST", "com.roonlabs.ping:1/ping", nextServerID))
                startTimer()
            } else { reply(frame.id, "InvalidRequest") }
        case "com.roonlabs.transport:2": transport(method, frame.id, args)
        case "com.roonlabs.browse:1": browse(method, frame.id, args)
        case "com.roonlabs.audioinput:1": audio(method, frame.id, args)
        case "com.roonlabs.image:1":
            guard method == "get_image", let key = args["image_key"] as? String,
                  let record = DemoRecord.catalog.firstIndex(where: { $0.cover == key }) else {
                reply(frame.id, "NotFound"); return
            }
            let jpeg = args["format"] as? String == "image/jpeg"
            if let image = DemoArtwork.render(record: record, width: args["width"] as? Int,
                                              height: args["height"] as? Int, jpeg: jpeg) {
                enqueue(encode("COMPLETE", "Success", frame.id, data: image, type: jpeg ? "image/jpeg" : "image/png"))
            } else { reply(frame.id, "Unavailable") }
        default: reply(frame.id, "InvalidRequest")
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self else { return }
                await self.tick()
            }
        }
    }

    func reply(_ id: Int, _ name: String, _ body: Object? = nil, ongoing: Bool = false) {
        do {
            let data = try body.map { try JSONSerialization.data(withJSONObject: $0) }
            enqueue(encode(ongoing ? "CONTINUE" : "COMPLETE", name, id, data: data, type: "application/json"))
        } catch { enqueue(encode("COMPLETE", "InvalidRequest", id)) }
    }

    private func enqueue(_ bytes: Data) {
        if let receiver {
            self.receiver = nil
            receiver.resume(returning: bytes)
        } else { inbox.append(bytes) }
    }

    private func encode(_ verb: String, _ name: String, _ id: Int, data: Data? = nil, type: String? = nil) -> Data {
        var header = "MOO/1 \(verb) \(name)\nRequest-Id: \(id)\n"
        if let data, let type { header += "Content-Type: \(type)\nContent-Length: \(data.count)\n" }
        var result = Data((header + "\n").utf8)
        if let data { result.append(data) }
        return result
    }
}

private struct DemoFrame {
    let verb: String
    let name: String
    let id: Int
    let type: String?
    let body: Data?

    init?(_ bytes: Data) {
        guard let end = bytes.range(of: Data([10, 10])),
              let header = String(data: bytes[..<end.lowerBound], encoding: .utf8) else { return nil }
        let lines = header.split(separator: "\n")
        guard let first = lines.first else { return nil }
        let start = first.split(separator: " ", maxSplits: 2)
        guard start.count == 3, start[0] == "MOO/1" else { return nil }
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            let pair = line.split(separator: ":", maxSplits: 1)
            if pair.count == 2 { fields[pair[0].lowercased()] = pair[1].trimmingCharacters(in: .whitespaces) }
        }
        guard let id = fields["request-id"].flatMap(Int.init) else { return nil }
        self.id = id
        verb = String(start[1])
        name = String(start[2])
        type = fields["content-type"]
        body = type == nil ? nil : Data(bytes[end.upperBound...])
    }
}
