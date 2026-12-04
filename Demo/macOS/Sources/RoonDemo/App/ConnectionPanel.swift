import RoonAPI
import SwiftUI

struct ConnectionPanel: View {
    @EnvironmentObject private var workspace: DemoWorkspace
    let openActivity: () -> Void
    @State private var address = ""
    @State private var port = ""

    private var validPort: Int? {
        guard let value = Int(port), (1...65535).contains(value) else { return nil }
        return value
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 12) {
                    Text("Environment").fontWeight(.medium)
                    Picker("Environment", selection: Binding(
                        get: { workspace.mode },
                        set: { if $0 != workspace.mode { workspace.switchMode(to: $0) } }
                    )) {
                        ForEach(ExplorerMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 176)
                    Spacer()
                }
                summary
                if workspace.isDemo {
                    HStack {
                        Text("The demo runs a simulated Roon Server on this Mac.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Restart demo") { workspace.disconnectAll() }
                    }
                } else {
                    liveControls
                }
                if !workspace.connections.isEmpty {
                    connectedServers
                    if let core = workspace.activeCore {
                        providedServices(core)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Recent activity").font(.headline)
                        Spacer()
                        Button("View all", action: openActivity).buttonStyle(.link)
                    }
                    ForEach(Array(workspace.events.prefix(3))) { EventRow(item: $0) }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var summaryTitle: String {
        if let core = workspace.activeCore { return core.displayName }
        if workspace.followPairing && !workspace.connections.isEmpty { return "Waiting for paired server" }
        return workspace.connectingEndpoint == nil ? "Disconnected" : "Connecting…"
    }

    private var summary: some View {
        HStack(spacing: 17) {
            ZStack {
                RoundedRectangle(cornerRadius: 13).fill(.white.opacity(0.12))
                Image(systemName: "hifispeaker.2")
                    .font(.system(size: 32, weight: .regular))
            }
            .frame(width: 62, height: 62)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(workspace.isDemo ? "Local simulator" : "Roon Server")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.78))
                Text(summaryTitle)
                    .font(.system(size: 23, weight: .semibold))
                    .textSelection(.enabled)
                if let core = workspace.activeCore {
                    Text([core.displayVersion, "\(workspace.zones.count) \(workspace.zones.count == 1 ? "zone" : "zones")"]
                        .compactMap { $0 }.joined(separator: "  ·  "))
                    .font(.subheadline).foregroundStyle(.white.opacity(0.85))
                }
            }
            Spacer()
        }
        .foregroundStyle(.white)
        .padding(22)
        .background(
            LinearGradient(colors: [Color(red: 0.13, green: 0.19, blue: 0.27),
                                    Color(red: 0.13, green: 0.32, blue: 0.34)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 13)
        )
    }

    @ViewBuilder private var liveControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Network discovery").font(.headline)
                Spacer()
                if workspace.isScanning { ProgressView().controlSize(.small) }
                Button(workspace.isScanning ? "Scanning…" : "Find servers") { workspace.scan() }
                    .disabled(workspace.isScanning || !workspace.ready)
            }
            if workspace.servers.isEmpty {
                Text("Find Roon Servers on the local network, or enter an endpoint below.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(workspace.servers, id: \.uniqueID) { server in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(server.name ?? "Roon Server").fontWeight(.medium)
                            Text("\(server.host):\(server.port)").font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Connect") { workspace.connect(to: server.host, port: server.port) }
                            .disabled(workspace.connectingEndpoint != nil)
                    }
                }
            }
            Toggle("Automatically connect to discovered servers", isOn: Binding(
                get: { workspace.isAutoDiscovering },
                set: { enabled in Task { await workspace.setAutoDiscovery(enabled) } }
            ))
            .disabled(!workspace.ready)
        }
        Divider()
        VStack(alignment: .leading, spacing: 10) {
            Text("Direct connection").font(.headline)
            HStack {
                TextField("Host or IP address", text: $address)
                    .textFieldStyle(.roundedBorder)
                TextField("API port", text: $port)
                    .textFieldStyle(.roundedBorder).frame(width: 86)
                Button("Connect") {
                    if let validPort { workspace.connect(to: address, port: validPort) }
                }.disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                           validPort == nil || !workspace.ready || workspace.connectingEndpoint != nil)
            }
            if let endpoint = workspace.connectingEndpoint {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Connecting to \(endpoint)…").font(.callout)
                    Spacer()
                    Button("Cancel") { workspace.cancelConnect() }
                }
            }
            Text("On first connection, enable Roon API Explorer in Roon → Settings → Extensions.")
                .font(.callout).foregroundStyle(.secondary)
            if !workspace.connections.isEmpty || workspace.isAutoDiscovering || workspace.connectingEndpoint != nil {
                Button("Disconnect all servers") { workspace.disconnectAll() }
            }
        }
    }

    private var connectedServers: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Connected servers").font(.headline)
            ForEach(workspace.connections, id: \.core.coreID) { item in
                HStack(spacing: 10) {
                    Image(systemName: item.core.coreID == workspace.activeCore?.coreID ? "checkmark.circle.fill" : "server.rack")
                        .foregroundStyle(item.core.coreID == workspace.activeCore?.coreID ? Color.accentColor : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.core.displayName).fontWeight(.medium)
                        Text(workspace.isDemo ? "In-process MOO connection" : "\(item.core.host):\(item.core.httpPort)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if item.core.coreID == workspace.pairedCoreID {
                        Label("Paired", systemImage: "link").font(.caption).foregroundStyle(.secondary)
                    }
                    if workspace.client !== item.client {
                        Button("Use server") { workspace.selectCore(item.core.coreID) }
                    }
                }
            }
            if !workspace.isDemo {
                Toggle("Follow the server paired in Roon", isOn: $workspace.followPairing)
            }
        }
    }

    private func providedServices(_ core: RoonCore) -> some View {
        DisclosureGroup("Server services (\(core.providedServices.count))") {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(core.providedServices, id: \.self) { name in
                    Text(name).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
        }.font(.subheadline)
    }
}
