import Foundation
import RoonAPI
import SwiftUI

@MainActor
final class DemoProviders: ObservableObject {
    struct Activity: Identifiable {
        let id = UUID()
        let message: String
    }

    static let sourceKey = "demo-amplifier-source"
    static let volumeKey = "demo-amplifier-volume"
    static let volumeRange = -80.0...0.0
    static let volumeStep = 0.5

    @Published private(set) var status = RoonExtensionStatus(message: "Ready", isError: false)
    @Published private(set) var amplifierName = "Demo amplifier"
    @Published private(set) var sourceStatus: RoonSourceControlState.Status = .selected
    @Published private(set) var volume = -35.0
    @Published private(set) var isMuted = false
    @Published private(set) var hasSourceControl = false
    @Published private(set) var hasVolumeControl = false
    @Published private(set) var activity: [Activity] = []

    private let settingsStore: RoonConfigurationStore?

    init(settingsStore: RoonConfigurationStore? = nil) {
        self.settingsStore = settingsStore
    }

    private let statusService = RoonStatusService(initialStatus: .init(message: "Ready", isError: false))
    private let sourceService = RoonSourceControlService()
    private let volumeService = RoonVolumeControlService()
    private var sourceDevice: RoonControlDevice<RoonSourceControlState>?
    private var volumeDevice: RoonControlDevice<RoonVolumeControlState>?
    private var preparing: Task<Void, Error>?
    private var prepared = false

    private lazy var settingsService = RoonSettingsService(
        initialSettings: Self.settingsForm(),
        validate: { values, _ in
            let candidate = Self.deviceName(from: values)
            return Self.settingsForm(name: candidate, hasError: candidate.isEmpty)
        },
        onSave: { [weak self] form in
            try await self?.saveSettings(form)
        },
        onButton: { [weak self] id, _ in
            guard id == .string("test_amplifier"), let self else {
                return .init(name: "InvalidRequest")
            }
            await self.publishStatus("Virtual amplifier test passed", isError: false)
            await self.record("Core pressed Test amplifier.")
            return .init(name: "Success")
        }
    )

    var services: [any RoonServiceProvider] {
        [statusService, settingsService, sourceService, volumeService]
    }

    var hasDevice: Bool { hasSourceControl || hasVolumeControl }

    func prepare() async throws {
        if prepared { return }
        if let preparing {
            try await preparing.value
            return
        }
        let preparation = Task { @MainActor in
            if case let .object(values)? = try await settingsStore?.load("settings") {
                let name = Self.deviceName(from: values)
                if !name.isEmpty {
                    try await settingsService.updateSettings(Self.settingsForm(name: name))
                    amplifierName = name
                }
            }
            try await addDevice()
            prepared = true
        }
        preparing = preparation
        defer { preparing = nil }
        try await preparation.value
    }

    func publishStatus(_ message: String, isError: Bool) async {
        await statusService.setStatus(message, isError: isError)
        status = .init(message: message, isError: isError)
        record(isError ? "Published error status." : "Published status.")
    }

    func addDevice() async throws {
        if sourceDevice == nil {
            sourceDevice = try await sourceService.registerDevice(.init(
                controlKey: Self.sourceKey,
                displayName: amplifierName,
                supportsStandby: true,
                status: sourceStatus
            )) { [weak self] command, _ in
                guard let self else { return .init(name: "InvalidRequest") }
                return try await self.receiveSourceCommand(command)
            }
            hasSourceControl = true
        }
        if volumeDevice == nil {
            volumeDevice = try await volumeService.registerDevice(.init(
                controlKey: Self.volumeKey,
                displayName: amplifierName,
                volumeType: .decibels,
                min: Self.volumeRange.lowerBound,
                max: Self.volumeRange.upperBound,
                value: volume,
                step: Self.volumeStep,
                isMuted: isMuted
            )) { [weak self] command, _ in
                guard let self else { return .init(name: "InvalidRequest") }
                return try await self.receiveVolumeCommand(command)
            }
            hasVolumeControl = true
        }
        record("Registered the virtual amplifier controls.")
    }

    func removeDevice() async throws {
        try await sourceDevice?.destroy()
        sourceDevice = nil
        hasSourceControl = false
        try await volumeDevice?.destroy()
        volumeDevice = nil
        hasVolumeControl = false
        record("Removed the virtual amplifier controls.")
    }

    func publishVolume(_ value: Double) async throws {
        guard let volumeDevice else { return }
        let measured = min(max(value, Self.volumeRange.lowerBound), Self.volumeRange.upperBound)
        try await volumeDevice.updateState { $0.value = measured }
        volume = measured
        record("Published amplifier volume feedback.")
    }

    func record(_ message: String) {
        activity.insert(.init(message: message), at: 0)
        if activity.count > 16 { activity.removeLast() }
    }

    private func receiveSourceCommand(_ command: RoonSourceControlCommand) async throws -> RoonResponse {
        guard let sourceDevice else { return .init(name: "InvalidRequest") }
        let next: RoonSourceControlState.Status = command == .standby ? .standby : .selected
        try await sourceDevice.updateState { $0.status = next }
        sourceStatus = next
        record(command == .standby ? "Core put the amplifier in standby." : "Core selected the amplifier source.")
        return .init(name: "Success")
    }

    private func receiveVolumeCommand(_ command: RoonVolumeControlCommand) async throws -> RoonResponse {
        guard let volumeDevice else { return .init(name: "InvalidRequest") }
        switch command {
        case .setVolume(let mode, let value):
            guard value.isFinite else { return .init(name: "InvalidRequest") }
            let desired: Double
            switch mode {
            case .absolute: desired = value
            case .relative: desired = volume + value
            case .relativeStep: desired = volume + value * Self.volumeStep
            default: return .init(name: "InvalidRequest")
            }
            try await publishVolume(desired)
            record("Core requested a volume change.")
        case .setMute(let mode):
            let muted: Bool
            switch mode {
            case .on: muted = true
            case .off: muted = false
            case .toggle: muted = !isMuted
            default: return .init(name: "InvalidRequest")
            }
            try await volumeDevice.updateState { $0.isMuted = muted }
            isMuted = muted
            record(muted ? "Core muted the amplifier." : "Core unmuted the amplifier.")
        }
        return .init(name: "Success")
    }

    private func saveSettings(_ form: RoonSettingsForm) async throws {
        let name = Self.deviceName(from: form.values)
        try await settingsStore?.save(.object(form.values), for: "settings")
        try await sourceDevice?.updateState { $0.displayName = name }
        try await volumeDevice?.updateState { $0.displayName = name }
        amplifierName = name
        record("Core saved the amplifier name.")
    }

    nonisolated private static func deviceName(from values: [String: RoonJSONValue]) -> String {
        guard case .string(let value)? = values["amplifier_name"] else { return "" }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static func settingsForm(
        name: String = "Demo amplifier", hasError: Bool = false
    ) -> RoonSettingsForm {
        .init(
            values: ["amplifier_name": .string(name)],
            layout: [
                .init(.string, title: "Amplifier name", setting: "amplifier_name",
                      error: hasError ? "Enter an amplifier name." : nil),
                .init(.button, title: "Test amplifier", attributes: ["button_id": .string("test_amplifier")])
            ],
            hasError: hasError
        )
    }
}
