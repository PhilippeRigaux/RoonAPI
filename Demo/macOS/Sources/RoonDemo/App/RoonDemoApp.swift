import AppKit
import SwiftUI

@main
struct RoonDemoApp: App {
    @NSApplicationDelegateAdaptor(ExplorerDelegate.self) private var delegate

    @Environment(\.openWindow) private var openWindow
    @State private var helpTopic: ExplorerHelpTopic = .guide

    var body: some Scene {
        Window("Roon API Explorer", id: "explorer") {
            ExplorerWindow()
                .environmentObject(delegate.workspace)
                .task { delegate.workspace.start() }
        }
        .defaultSize(width: 1120, height: 760)
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            CommandGroup(replacing: .help) {
                ForEach(ExplorerHelpTopic.allCases, id: \.self) { topic in
                    Button(topic.rawValue) {
                        helpTopic = topic
                        openWindow(id: "explorer-help")
                    }
                }
            }
        }
        Window("Explorer Help", id: "explorer-help") {
            ExplorerHelpView(topic: $helpTopic)
        }
        .defaultSize(width: 860, height: 720)
    }
}

@MainActor
final class ExplorerDelegate: NSObject, NSApplicationDelegate {
    let workspace = DemoWorkspace()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await workspace.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

enum ExplorerPage: String, CaseIterable, Identifiable {
    case connection = "Connection"
    case transport = "Transport"
    case library = "Library"
    case audioInput = "Audio Input"
    case services = "Extension"
    case activity = "Activity"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .connection: "antenna.radiowaves.left.and.right"
        case .transport: "slider.horizontal.3"
        case .library: "music.note.list"
        case .audioInput: "waveform"
        case .services: "puzzlepiece.extension"
        case .activity: "terminal"
        }
    }
}

struct ExplorerWindow: View {
    @EnvironmentObject private var workspace: DemoWorkspace
    @State private var page: ExplorerPage = .connection

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 34, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Roon API").font(.headline)
                        Text("Explorer").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 19)
                List(selection: $page) {
                    Section("Workspace") {
                        Label(ExplorerPage.connection.rawValue, systemImage: ExplorerPage.connection.symbol)
                            .tag(ExplorerPage.connection)
                        Label(ExplorerPage.activity.rawValue, systemImage: ExplorerPage.activity.symbol)
                            .tag(ExplorerPage.activity)
                    }
                    Section("Services") {
                        ForEach([ExplorerPage.transport, .library, .audioInput, .services]) { item in
                            Label(item.rawValue, systemImage: item.symbol).tag(item)
                        }
                    }
                }
                .listStyle(.sidebar)
                Divider()
                HStack(spacing: 7) {
                    Circle().fill(workspace.client == nil ? Color.secondary : Color.green).frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workspace.isDemo ? "Local demo" : "Live network").fontWeight(.medium)
                        Text(workspace.activeCore?.displayName ?? "Disconnected")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(16)
            }
            .navigationSplitViewColumnWidth(min: 168, ideal: 190, max: 235)
        } detail: {
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 16) {
                    Text(page.rawValue)
                        .font(.system(size: 28, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if !workspace.zones.isEmpty {
                        Picker("Zone", selection: $workspace.selectedZoneID) {
                            ForEach(workspace.zones) { zone in
                                Text(zone.displayName).tag(Optional(zone.id))
                            }
                        }
                        .fixedSize()
                        .accessibilityIdentifier("active-zone")
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 17)
                Divider()
                if let issue = workspace.issue {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(issue).textSelection(.enabled)
                        Spacer()
                        Button { workspace.clearIssue() } label: { Image(systemName: "xmark") }
                            .buttonStyle(.borderless).accessibilityLabel("Dismiss error")
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.09))
                }
                Group {
                    switch page {
                    case .connection: ConnectionPanel(openActivity: { page = .activity })
                    case .transport: TransportPanel()
                    case .library: LibraryPanel()
                    case .audioInput: AudioInputPanel()
                    case .services: ExtensionPanel().id(ObjectIdentifier(workspace.providers))
                    case .activity: ActivityPanel()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .navigationTitle("Roon API Explorer")
        }
        .frame(minWidth: 820, minHeight: 560)
    }
}

struct ActivityPanel: View {
    @EnvironmentObject private var workspace: DemoWorkspace
    @State private var filter = ""

    private var filtered: [ExplorerEvent] {
        filter.isEmpty ? workspace.events : workspace.events.filter { $0.message.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filter activity by method, reply or request ID", text: $filter)
                    .textFieldStyle(.roundedBorder)
                Button("Clear") { workspace.clearEvents() }.disabled(workspace.events.isEmpty)
            }
            .padding(.horizontal, 24).padding(.vertical, 15)
            Divider()
            if filtered.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "terminal").font(.title2).foregroundStyle(.secondary)
                    Text(filter.isEmpty ? "No events yet" : "No matching events").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(filtered) { item in
                            EventRow(item: item)
                            Divider()
                        }
                    }.padding(.horizontal, 24)
                }
            }
        }
    }
}

struct EventRow: View {
    let item: ExplorerEvent

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(item.date, format: .dateTime.hour().minute().second())
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Text(item.message)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
    }
}
