import Foundation
import Testing
@testable import RoonAPI

@Test func hardwareServicesAdvertiseControlsAndRouteCommands() async throws {
    let source = RoonSourceControlService()
    let volume = RoonVolumeControlService()
    let hardware = HardwareCommandRecorder()
    let sourceDevice = try await source.registerDevice(.init(
        controlKey: "amplifier", displayName: "Amplifier", supportsStandby: true, status: .selected
    )) { command, request in
        await hardware.record(command, coreID: request.coreID)
        return RoonResponse(name: command == .standby ? "Failed" : "Success")
    }

    let socket = HardwareControlFixture()
    let client = RoonClient(
        configuration: RoonExtension(extensionID: "test.hardware", displayName: "Hardware", displayVersion: "1",
                                     publisher: "Test", email: "extension@example.org", requiredServices: []),
        providedServices: [source, volume], makeTransport: { _ in socket }
    )
    defer { Task { await client.disconnect() } }
    let connection = Task { try await client.connect(host: "localhost", port: 9330) }
    let info = try await socket.next()
    try await socket.deliver(.complete, name: "Success", id: info.requestID, json: #"{"core_id":"core"}"#)
    let registration = try await socket.next()
    #expect(registration.name == "com.roonlabs.registry:1/register")
    let advertisedServices = try #require(try decodeFields(registration.body)["provided_services"])
    guard case .array(let serviceNames) = advertisedServices else {
        Issue.record("Expected an array of advertised services")
        return
    }
    #expect(serviceNames.contains(.string(source.serviceName)))
    #expect(serviceNames.contains(.string(volume.serviceName)))
    try await socket.deliver(.continue, name: "Registered", id: registration.requestID,
                             json: #"{"core_id":"core","display_name":"Roon","token":"test-token"}"#)
    _ = try await connection.value

    // Roon can reuse a subscription key across different services.
    try await socket.deliver(.request, name: "\(source.serviceName)/subscribe_controls", id: 8,
                             json: #"{"subscription_key":"99"}"#)
    let sourceSnapshot = try await socket.next()
    #expect(sourceSnapshot.kind == .continue && sourceSnapshot.name == "Subscribed" && sourceSnapshot.requestID == 8)
    let sourceFields = try #require(try firstControl(sourceSnapshot, field: "controls"))
    #expect(sourceFields["control_key"] == .string("amplifier"))
    #expect(sourceFields["supports_standby"] == .bool(true))
    #expect(sourceFields["status"] == .string("selected"))

    try await socket.deliver(.request, name: "\(volume.serviceName)/subscribe_controls", id: 9,
                             json: #"{"subscription_key":"99"}"#)
    let emptyVolume = try await socket.next()
    #expect(emptyVolume.kind == .continue && emptyVolume.name == "Subscribed" && emptyVolume.requestID == 9)
    #expect(try decodeFields(emptyVolume.body)["controls"] == .array([]))

    let volumeDevice = try await volume.registerDevice(.init(
        controlKey: "amplifier", displayName: "Amplifier", volumeType: .decibels,
        min: -80, max: 0, value: -37.5, step: 0.5, isMuted: false,
        additionalFields: ["manufacturer": .string("Test"), "control_key": .string("overridden")]
    )) { command, request in
        await hardware.record(command, coreID: request.coreID)
        return RoonResponse(name: "Success")
    }
    let added = try await socket.next()
    #expect(added.kind == .continue && added.name == "Changed" && added.requestID == 9)
    let volumeFields = try #require(try firstControl(added, field: "controls_added"))
    #expect(volumeFields["control_key"] == .string("amplifier"))
    #expect(volumeFields["volume_type"] == .string("db"))
    #expect(volumeFields["volume_value"] == .number(-37.5))
    #expect(volumeFields["volume_step"] == .number(0.5))
    #expect(volumeFields["manufacturer"] == .string("Test"))

    let commands = [
        ("\(source.serviceName)/standby", #"{"control_key":"amplifier"}"#, "Failed"),
        ("\(source.serviceName)/convenience_switch", #"{"control_key":"amplifier"}"#, "Success"),
        ("\(volume.serviceName)/set_volume", #"{"control_key":"amplifier","mode":"relative","value":-0.5}"#, "Success"),
        ("\(volume.serviceName)/set_mute", #"{"control_key":"amplifier","mode":"on"}"#, "Success"),
        ("\(volume.serviceName)/set_mute", #"{"control_key":"missing","mode":"off"}"#, "InvalidRequest"),
        ("\(volume.serviceName)/set_volume", #"{"control_key":"amplifier","mode":"relative"}"#, "InvalidRequest")
    ]
    for (index, (name, json, expected)) in commands.enumerated() {
        let id = UInt64(index + 10)
        try await socket.deliver(.request, name: name, id: id, json: json)
        let reply = try await socket.next()
        #expect(reply.kind == .complete && reply.requestID == id && reply.name == expected)
    }
    #expect(await hardware.sourceCommands == [.standby, .convenienceSwitch])
    #expect(await hardware.volumeCommands == [.setVolume(mode: .relative, value: -0.5), .setMute(mode: .on)])
    #expect(await hardware.coreIDs == Array(repeating: "core", count: 4))

    try await volumeDevice.updateState {
        $0.value = -38.5
        $0.isMuted = true
    }
    let updated = try await socket.next()
    #expect(updated.name == "Changed" && updated.requestID == 9)
    let updatedFields = try #require(try firstControl(updated, field: "controls_changed"))
    #expect(updatedFields["volume_value"] == .number(-38.5))
    #expect(updatedFields["is_muted"] == .bool(true))

    try await volumeDevice.destroy()
    let removed = try await socket.next()
    #expect(removed.name == "Changed" && removed.requestID == 9)
    #expect(try decodeFields(removed.body)["controls_removed"] == .array([.string("amplifier")]))

    try await socket.deliver(.request, name: "\(volume.serviceName)/unsubscribe_controls", id: 17,
                             json: #"{"subscription_key":"99"}"#)
    let unsubscribed = try await socket.next()
    #expect(unsubscribed.kind == .complete && unsubscribed.requestID == 17 && unsubscribed.name == "Unsubscribed")
    try await sourceDevice.updateState { $0.status = .standby }
    let sourceChanged = try await socket.next()
    #expect(sourceChanged.kind == .continue && sourceChanged.requestID == 8 && sourceChanged.name == "Changed")
    #expect(try firstControl(sourceChanged, field: "controls_changed")?["status"] == .string("standby"))

    try await socket.deliver(.request, name: "\(volume.serviceName)/get_all", id: 18)
    let getAll = try await socket.next()
    #expect(getAll.kind == .complete && getAll.requestID == 18 && getAll.name == "Success")
    #expect(try decodeFields(getAll.body)["controls"] == .array([]))
    await client.disconnect()
}

@Test func staleControlHandlesCannotChangeTheirReplacement() async throws {
    let volume = RoonVolumeControlService()
    let state = RoonVolumeControlState(displayName: "Amplifier", volumeType: .incremental)
    let original = try await volume.registerDevice(state) { _, _ in RoonResponse(name: "Success") }
    await #expect(throws: RoonControlError.duplicateControlKey("1")) {
        try await volume.registerDevice(state) { _, _ in RoonResponse(name: "Success") }
    }
    await #expect(throws: RoonControlError.controlKeyChanged(expected: "1", actual: "2")) {
        try await original.updateState {
            $0 = .init(controlKey: "2", displayName: "Other", volumeType: .incremental)
        }
    }
    try await original.destroy()
    let replacement = try await volume.registerDevice(state) { _, _ in RoonResponse(name: "Success") }
    await #expect(throws: RoonControlError.deviceRemoved("1")) {
        try await original.updateState { $0.displayName = "Old device" }
    }
    try await original.destroy()
    let result = try await volume.handle(.init(method: "get_all", coreID: "core", connectionID: UUID()))
    guard case .complete(let snapshot) = result else {
        Issue.record("Expected a complete snapshot")
        return
    }
    let fields = try #require(try firstControl(snapshot, field: "controls"))
    #expect(fields["display_name"] == .string("Amplifier"))
    #expect(fields["volume_value"] == nil)
    try await replacement.destroy()
}

private func decodeFields(_ body: Data?) throws -> [String: RoonJSONValue] {
    try JSONDecoder().decode([String: RoonJSONValue].self, from: #require(body))
}

private func firstControl(_ message: MOOMessage, field: String) throws -> [String: RoonJSONValue]? {
    try firstControl(RoonResponse(name: message.name, body: message.body), field: field)
}

private func firstControl(_ response: RoonResponse, field: String) throws -> [String: RoonJSONValue]? {
    guard case .array(let controls) = try decodeFields(response.body)[field],
          case .object(let control) = controls.first else { return nil }
    return control
}

private actor HardwareCommandRecorder {
    private(set) var sourceCommands: [RoonSourceControlCommand] = []
    private(set) var volumeCommands: [RoonVolumeControlCommand] = []
    private(set) var coreIDs: [String] = []

    func record(_ command: RoonSourceControlCommand, coreID: String) {
        sourceCommands.append(command)
        coreIDs.append(coreID)
    }

    func record(_ command: RoonVolumeControlCommand, coreID: String) {
        volumeCommands.append(command)
        coreIDs.append(coreID)
    }
}

private actor HardwareControlFixture: RoonWebSocketTransport {
    enum FixtureError: Error { case noOutgoingMessage }

    private var outgoing: [MOOMessage] = []
    private var incoming: [Data] = []
    private var receiver: CheckedContinuation<Data, any Error>?
    private var closed = false

    func send(_ message: Data) throws {
        guard !closed else { throw RoonWebSocketError.closed }
        outgoing.append(try MOOMessage(decoding: message))
    }

    func receive() async throws -> Data {
        guard !closed else { throw RoonWebSocketError.closed }
        if !incoming.isEmpty { return incoming.removeFirst() }
        return try await withCheckedThrowingContinuation { receiver = $0 }
    }

    func close() {
        closed = true
        receiver?.resume(throwing: RoonWebSocketError.closed)
        receiver = nil
    }

    func deliver(_ kind: MOOMessage.Kind, name: String, id: UInt64, json: String? = nil) throws {
        let message = try MOOMessage(kind: kind, name: name, requestID: id, body: json.map { Data($0.utf8) }).encoded()
        if let receiver {
            self.receiver = nil
            receiver.resume(returning: message)
        } else {
            incoming.append(message)
        }
    }

    func next() async throws -> MOOMessage {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(4)
        while outgoing.isEmpty {
            guard clock.now < deadline else { throw FixtureError.noOutgoingMessage }
            try await Task.sleep(for: .milliseconds(5))
        }
        return outgoing.removeFirst()
    }
}
