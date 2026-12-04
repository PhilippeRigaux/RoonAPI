import RoonAPI
import SwiftUI

struct ExtensionPanel: View {
    @EnvironmentObject private var workspace: DemoWorkspace

    var body: some View {
        ProviderControls(
            providers: workspace.providers,
            core: workspace.isDemo && workspace.client != nil ? workspace.demoCore : nil,
            isDemo: workspace.isDemo,
            isConnected: workspace.client != nil,
            log: workspace.log
        )
    }
}

private struct ProviderControls: View {
    @ObservedObject var providers: DemoProviders
    let core: DemoCore?
    let isDemo: Bool
    let isConnected: Bool
    let log: (String) -> Void

    @StateObject private var inspector = DemoCoreInspector()
    @State private var selectedService = DemoProvidedService.status
    @State private var statusText = "Ready"
    @State private var statusIsError = false
    @State private var amplifierDraft = "Demo amplifier"
    @State private var measuredVolume = -35.0
    @State private var deviceTaskRunning = false
    @State private var operationError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let operationError {
                    Label(operationError, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                statusSection
                deviceSection
                if isDemo {
                    coreSection
                } else {
                    ProviderCard(title: "Settings & Pairing", icon: "slider.horizontal.3") {
                        Text("Open Settings → Extensions in Roon to edit this extension’s settings or pair it with the current server.")
                            .foregroundStyle(.secondary)
                    }
                }
                activitySection
            }
            .padding(24)
            .frame(maxWidth: 920, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            inspector.attach(core)
            statusText = providers.status.message ?? ""
            statusIsError = providers.status.isError ?? false
            amplifierDraft = providers.amplifierName
            measuredVolume = providers.volume
        }
        .onDisappear { inspector.attach(nil) }
        .onChange(of: core.map(ObjectIdentifier.init)) { _ in
            inspector.attach(core)
        }
        .onChange(of: providers.volume) { value in
            measuredVolume = value
        }
    }

    private var statusSection: some View {
        ProviderCard(title: "Extension Status", icon: "waveform.path") {
            Label(
                providers.status.message ?? "No status published",
                systemImage: providers.status.isError == true ? "exclamationmark.circle.fill" : "checkmark.circle.fill"
            )
            .foregroundStyle(providers.status.isError == true ? Color.red : Color.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                TextField("Status message", text: $statusText)
                    .textFieldStyle(.roundedBorder)
                Toggle("Error", isOn: $statusIsError)
                Button("Publish Status") {
                    Task {
                        await providers.publishStatus(statusText, isError: statusIsError)
                        log("Published extension status.")
                    }
                }
            }
        }
    }

    private var deviceSection: some View {
        ProviderCard(title: "Virtual Amplifier", icon: "hifispeaker") {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(providers.amplifierName).font(.headline)
                    Text(deviceSummary).foregroundStyle(.secondary)
                }
                Spacer()
                if providers.hasDevice {
                    Button("Remove Amplifier", role: .destructive) {
                        updateDevice { try await providers.removeDevice() }
                    }
                    .disabled(deviceTaskRunning)
                } else {
                    Button("Register Amplifier") {
                        updateDevice { try await providers.addDevice() }
                    }
                    .disabled(deviceTaskRunning)
                }
            }
            if providers.hasVolumeControl {
                HStack(spacing: 12) {
                    Slider(value: $measuredVolume, in: DemoProviders.volumeRange, step: DemoProviders.volumeStep) {
                        Text("Measured volume")
                    }
                    Text("\(measuredVolume, format: .number.precision(.fractionLength(1))) dB")
                        .font(.system(.body, design: .monospaced))
                        .monospacedDigit()
                        .frame(width: 76, alignment: .trailing)
                    Button("Publish Feedback") {
                        updateDevice { try await providers.publishVolume(measuredVolume) }
                    }
                    .disabled(deviceTaskRunning)
                }
            }
        }
    }

    private var deviceSummary: String {
        guard providers.hasDevice else { return "Controls are unregistered" }
        let source = providers.sourceStatus == .standby ? "Standby" : "Source selected"
        let volume = providers.isMuted ? "Muted" : "\(providers.volume.formatted(.number.precision(.fractionLength(1)))) dB"
        return [
            providers.hasSourceControl ? source : nil,
            providers.hasVolumeControl ? volume : nil
        ].compactMap { $0 }.joined(separator: "  ·  ")
    }

    private var coreSection: some View {
        ProviderCard(title: "Simulated Core Requests", icon: "arrow.left.arrow.right") {
            if core == nil {
                Text(isConnected ? "The selected server cannot run simulated requests." : "Connect the Demo server to send requests.")
                    .foregroundStyle(.secondary)
            } else {
                Picker("Service", selection: $selectedService) {
                    ForEach(DemoProvidedService.allCases) { service in
                        Text(service.rawValue).tag(service)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(selectedService.serviceName)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                HStack(spacing: 10) {
                    Button(selectedService.queryTitle) {
                        inspector.send(selectedService, selectedService.query)
                    }
                    if selectedService.subscription != nil {
                        let listening = inspector.listening.contains(selectedService)
                        Button(listening ? "Unsubscribe" : "Subscribe") {
                            inspector.toggleSubscription(for: selectedService)
                        }
                        .disabled(inspector.changingSubscriptions.contains(selectedService))
                    }
                    serviceActions
                }
                if selectedService == .settings {
                    HStack {
                        TextField("Amplifier name", text: $amplifierDraft)
                            .textFieldStyle(.roundedBorder)
                        Button("Validate Draft") { submitSettings(dryRun: true) }
                        Button("Save Settings") { submitSettings(dryRun: false) }
                    }
                }
                if let error = inspector.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
                if !inspector.replies.isEmpty {
                    Divider()
                    replyHistory
                }
            }
        }
    }

    @ViewBuilder
    private var serviceActions: some View {
        switch selectedService {
        case .settings:
            Button("Press Test Button") {
                inspector.send(.settings, "button_pressed", body: ["buttonid": .string("test_amplifier")])
            }
        case .source:
            Button("Standby") {
                inspector.send(.source, "standby", body: ["control_key": .string(DemoProviders.sourceKey)])
            }
            .disabled(!providers.hasSourceControl)
            Button("Select Source") {
                inspector.send(.source, "convenience_switch", body: ["control_key": .string(DemoProviders.sourceKey)])
            }
            .disabled(!providers.hasSourceControl)
        case .volume:
            Button("Set −30 dB") {
                inspector.send(.volume, "set_volume", body: [
                    "control_key": .string(DemoProviders.volumeKey),
                    "mode": .string("absolute"),
                    "value": .number(-30)
                ])
            }
            .disabled(!providers.hasVolumeControl)
            Button("Toggle Mute") {
                inspector.send(.volume, "set_mute", body: [
                    "control_key": .string(DemoProviders.volumeKey),
                    "mode": .string("toggle")
                ])
            }
            .disabled(!providers.hasVolumeControl)
        case .pairing:
            Button("Pair This Server") { inspector.send(.pairing, "pair") }
        case .status, .ping:
            EmptyView()
        }
    }

    private var replyHistory: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Extension Replies").font(.subheadline.weight(.semibold))
            ForEach(inspector.replies) { reply in
                DisclosureGroup {
                    Text(reply.payload ?? "No body")
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                } label: {
                    HStack {
                        Text(reply.method)
                        Spacer()
                        Text(reply.status).foregroundStyle(.secondary)
                    }
                    .font(.system(.caption, design: .monospaced))
                }
            }
        }
    }

    private var activitySection: some View {
        ProviderCard(title: "Provider Activity", icon: "line.3.horizontal.decrease") {
            if providers.activity.isEmpty {
                Text("Provider updates and Core commands appear here.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(providers.activity.prefix(8)) { entry in
                    Text(entry.message)
                        .font(.callout)
                }
            }
        }
    }

    private func submitSettings(dryRun: Bool) {
        inspector.send(.settings, "save_settings", body: [
            "is_dry_run": .bool(dryRun),
            "settings": .object(["values": .object(["amplifier_name": .string(amplifierDraft)])])
        ])
    }

    private func updateDevice(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !deviceTaskRunning else { return }
        operationError = nil
        deviceTaskRunning = true
        Task {
            defer { deviceTaskRunning = false }
            do {
                try await operation()
            } catch {
                operationError = error.localizedDescription
            }
        }
    }
}

private struct ProviderCard<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.title3.weight(.semibold))
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary)
        }
    }
}
