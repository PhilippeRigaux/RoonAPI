import Foundation
import Testing
@testable import RoonAPI

private let statusService = "com.roonlabs.status:1"
private let settingsService = "com.roonlabs.settings:1"

@Test func roonSettingsWireValidationCommitAndButton() async throws {
    let changes = SettingsChanges()
    let form = RoonSettingsForm(values: ["delay": .integer(10)], layout: [
        .init(.group, title: "Playback", items: [
            .init(.integer, title: "Delay", setting: "delay", attributes: ["min": .integer(1), "max": .integer(20)]),
            .init(.button, title: "Test", attributes: ["button_id": .string("test")]),
        ], attributes: ["collapsable": .bool(true)])
    ])
    let provider = RoonSettingsService(
        initialSettings: form,
        getSettings: { await changes.read(); return $0 },
        validate: { values, current in
            var candidate = current
            candidate.values = values
            guard case let .integer(delay)? = values["delay"], (1...20).contains(delay) else {
                candidate.hasError = true
                candidate.layout.append(.init(.status, title: "Invalid delay", attributes: ["is_error": .bool(true)]))
                return candidate
            }
            return candidate
        },
        onSave: { await changes.save($0) },
        onButton: { id, values in
            await changes.press(id, values: values)
            return RoonResponse(name: "Success")
        }
    )
    let (client, socket) = try await connectedServer("settings-core", providers: [provider])

    try await socket.request(10, "\(settingsService)/get_settings")
    let initial = try await socket.nextOutgoing()
    #expect(initial.kind == .complete && initial.name == "Success")
    #expect(try decodedSettings(initial) == form)

    try await socket.request(11, "\(settingsService)/subscribe_settings", #"{"subscription_key":"42"}"#)
    let subscribed = try await socket.nextOutgoing()
    #expect(subscribed.kind == .continue && subscribed.name == "Subscribed")
    #expect(try decodedSettings(subscribed) == form)
    #expect(await changes.readCount == 2)

    try await socket.request(12, "\(settingsService)/save_settings", #"{"settings":{"values":{"delay":0}},"is_dry_run":true}"#)
    let rejected = try await socket.nextOutgoing()
    #expect(rejected.kind == .complete && rejected.name == "NotValid")
    #expect(try decodedSettings(rejected).hasError)

    try await socket.request(13, "\(settingsService)/save_settings", #"{"settings":{"values":{"delay":18}},"is_dry_run":true}"#)
    let dryRun = try await socket.nextOutgoing()
    #expect(dryRun.requestID == 13 && dryRun.name == "Success")
    #expect(try decodedSettings(dryRun).values["delay"] == .integer(18))
    #expect(await provider.settings == form)
    #expect(await changes.saved.isEmpty)

    try await socket.request(14, "\(settingsService)/save_settings", #"{"settings":{"values":{"delay":18}},"is_dry_run":false}"#)
    let saveReplies = [try await socket.nextOutgoing(), try await socket.nextOutgoing()]
    #expect(saveReplies.contains { $0.requestID == 14 && $0.kind == .complete && $0.name == "Success" })
    #expect(saveReplies.contains { $0.requestID == 11 && $0.kind == .continue && $0.name == "Changed" })
    let updated = await provider.settings
    #expect(updated.values["delay"] == .integer(18))
    #expect(await changes.saved == [updated])

    try await socket.request(15, "\(settingsService)/button_pressed", #"{"buttonid":"test","settings":{"values":{"delay":7}}}"#)
    let pressed = try await socket.nextOutgoing()
    #expect(pressed.requestID == 15 && pressed.name == "Success")
    #expect(await changes.button == .string("test"))
    #expect(await changes.buttonValues["delay"] == .integer(7))

    try await socket.request(16, "\(settingsService)/unsubscribe_settings", #"{"subscription_key":"42"}"#)
    #expect(try await socket.nextOutgoing().name == "Unsubscribed")
    try await provider.updateSettings(form)
    try await socket.request(17, "\(settingsService)/get_settings")
    let latest = try await socket.nextOutgoing()
    #expect(latest.requestID == 17)
    #expect(try decodedSettings(latest) == form)
    await client.disconnect()
}

@Test func roonStatusUpdatesEverySubscriberAcrossConnections() async throws {
    let provider = RoonStatusService()
    let (one, socket1) = try await connectedServer("status-1", providers: [provider])
    let (two, socket2) = try await connectedServer("status-2", providers: [provider])

    try await socket1.request(10, "\(statusService)/get_status")
    let status = try await socket1.nextOutgoing()
    #expect(status.name == "Success")
    let statusBytes = try #require(status.body)
    #expect(try JSONDecoder().decode(RoonJSONValue.self, from: statusBytes) ==
            .object(["message": .null, "is_error": .null]))

    for socket in [socket1, socket2] {
        try await socket.request(11, "\(statusService)/subscribe_status", #"{"subscription_key":"42"}"#)
        let response = try await socket.nextOutgoing()
        #expect(response.kind == .continue && response.name == "Subscribed")
    }

    await provider.setStatus("Ready", isError: false)
    for socket in [socket1, socket2] {
        let response = try await socket.nextOutgoing()
        #expect(response.requestID == 11 && response.kind == .continue && response.name == "Changed")
        #expect(try decodedStatus(response) == .init(message: "Ready", isError: false))
    }

    try await socket1.request(12, "\(statusService)/unsubscribe_status", #"{"subscription_key":"42"}"#)
    #expect(try await socket1.nextOutgoing().name == "Unsubscribed")
    await provider.setStatus("Output unavailable", isError: true)
    let secondChange = try await socket2.nextOutgoing()
    #expect(secondChange.name == "Changed")
    #expect(try decodedStatus(secondChange) == .init(message: "Output unavailable", isError: true))
    try await socket1.request(13, "\(statusService)/get_status")
    #expect(try await socket1.nextOutgoing().requestID == 13)

    await one.disconnect()
    await two.disconnect()
}

@Test func roonSettingsLayoutPreservesUnknownFieldsAndExplicitNullChoice() throws {
    let bytes = Data(#"{"type":"future","title":"Other","values":[{"title":"Default","value":null},{"title":"Unset"}],"extra":{"flag":true,"level":0.5}}"#.utf8)
    let item = try JSONDecoder().decode(RoonSettingsItem.self, from: bytes)
    #expect(item.kind.rawValue == "future")
    #expect(item.choices == [.init(title: "Default", value: .null), .init(title: "Unset")])
    #expect(item.attributes["extra"] == .object(["flag": .bool(true), "level": .number(0.5)]))
    try #expect(JSONDecoder().decode(RoonSettingsItem.self, from: JSONEncoder().encode(item)) == item)
}

@Test func roonSettingsCustomHandlersReceiveOriginalRequests() async throws {
    let provider = RoonSettingsService(
        initialSettings: .init(),
        saveSettings: { request in
            #expect(request.coreID == "custom-core" && request.method == "save_settings")
            let body = try #require(request.body)
            let payload = try JSONDecoder().decode([String: RoonJSONValue].self, from: body)
            #expect(payload["settings"] == .object(["values": .object([:]), "opaque": .bool(true)]))
            return .complete(.init(name: "CustomResult"))
        },
        buttonPressed: { request in
            #expect(request.coreID == "custom-core" && request.method == "button_pressed")
            return .complete(.init(name: "ButtonResult"))
        }
    )
    let (client, socket) = try await connectedServer("custom-core", providers: [provider])
    try await socket.request(10, "\(settingsService)/save_settings", #"{"settings":{"values":{},"opaque":true}}"#)
    #expect(try await socket.nextOutgoing().name == "CustomResult")
    try await socket.request(11, "\(settingsService)/button_pressed", #"{"buttonid":5}"#)
    #expect(try await socket.nextOutgoing().name == "ButtonResult")
    await client.disconnect()
}

private func decodedSettings(_ message: MOOMessage) throws -> RoonSettingsForm {
    let bytes = try #require(message.body)
    return try JSONDecoder().decode(SettingsEnvelope<RoonSettingsForm>.self, from: bytes).settings
}

private func decodedStatus(_ message: MOOMessage) throws -> RoonExtensionStatus {
    let bytes = try #require(message.body)
    return try JSONDecoder().decode(RoonExtensionStatus.self, from: bytes)
}

private actor SettingsChanges {
    private(set) var readCount = 0
    private(set) var saved: [RoonSettingsForm] = []
    private(set) var button: RoonJSONValue?
    private(set) var buttonValues: [String: RoonJSONValue] = [:]

    func read() { readCount += 1 }
    func save(_ form: RoonSettingsForm) { saved.append(form) }
    func press(_ id: RoonJSONValue, values: [String: RoonJSONValue]) {
        button = id
        buttonValues = values
    }
}

private func connectedServer(
    _ coreID: String, providers: [any RoonServiceProvider]
) async throws -> (RoonClient, ProvidedServiceSocket) {
    let socket = ProvidedServiceSocket()
    let metadata = RoonExtension(extensionID: "com.example.settings-tests", displayName: "Tests",
                                 displayVersion: "1", publisher: "Example", email: "example@example.org")
    let client = RoonClient(configuration: metadata, providedServices: providers) { _ in socket }
    let connection = Task { try await client.connect(host: "localhost", port: 9330) }
    let info = try await socket.nextOutgoing()
    try await socket.push(.complete, name: "Success", id: info.requestID, json: #"{"core_id":"\#(coreID)"}"#)
    let register = try await socket.nextOutgoing()
    let body = try #require(register.body)
    let metadataJSON = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    let advertised = try #require(metadataJSON["provided_services"] as? [String])
    #expect(Set(advertised) == Set(["com.roonlabs.ping:1"] + providers.map(\.serviceName)))
    try await socket.push(.continue, name: "Registered", id: register.requestID,
                          json: #"{"core_id":"\#(coreID)","display_name":"Test Core","token":"test"}"#)
    _ = try await connection.value
    return (client, socket)
}

private actor ProvidedServiceSocket: RoonWebSocketTransport {
    private var outgoing: [MOOMessage] = []
    private var inbound: [Data] = []
    private var receiver: CheckedContinuation<Data, any Error>?
    private var closed = false

    func send(_ bytes: Data) throws {
        guard !closed else { throw RoonWebSocketError.closed }
        outgoing.append(try MOOMessage(decoding: bytes))
    }

    func receive() async throws -> Data {
        guard !closed else { throw RoonWebSocketError.closed }
        if !inbound.isEmpty { return inbound.removeFirst() }
        return try await withCheckedThrowingContinuation { receiver = $0 }
    }

    func close() {
        closed = true
        receiver?.resume(throwing: RoonWebSocketError.closed)
        receiver = nil
    }

    func nextOutgoing() async throws -> MOOMessage {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(3))
        while outgoing.isEmpty {
            guard clock.now < deadline else { throw TestError.missingResponse }
            try await Task.sleep(for: .milliseconds(5))
        }
        return outgoing.removeFirst()
    }

    func request(_ id: UInt64, _ name: String, _ json: String? = nil) throws {
        try push(.request, name: name, id: id, json: json)
    }

    func push(_ kind: MOOMessage.Kind, name: String, id: UInt64, json: String?) throws {
        let message = try MOOMessage(kind: kind, name: name, requestID: id, body: json.map { Data($0.utf8) }).encoded()
        if let receiver {
            self.receiver = nil
            receiver.resume(returning: message)
        } else {
            inbound.append(message)
        }
    }

    private enum TestError: Error { case missingResponse }
}
