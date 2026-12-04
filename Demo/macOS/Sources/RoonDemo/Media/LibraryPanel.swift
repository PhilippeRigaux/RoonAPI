import AppKit
import RoonAPI
import SwiftUI

@MainActor
struct LibraryPanel: View {
    @EnvironmentObject private var workspace: DemoWorkspace
    @StateObject private var model = LibraryBrowser()
    @State private var hierarchy: LibraryHierarchy = .library
    @State private var artwork: ArtworkSelection?
    @State private var inputRequest: LibraryInput?
    @State private var pendingAction: LibraryRow?
    @State private var confirmingAction = false

    private var context: LibraryContext {
        LibraryContext(client: workspace.client, hierarchy: hierarchy, zoneID: workspace.selectedZoneID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            toolbar
            Divider()
            if workspace.client == nil {
                emptyMessage("Connect to a Roon Server to browse its library.", icon: "rectangle.stack")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 13) {
                        listHeader
                        statusMessage
                        if !model.rows.isEmpty {
                            rows
                        } else if model.list != nil && !model.isBusy {
                            Text("There are no items in this list.")
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 16)
                        }
                        if let nextOffset = model.nextOffset {
                            Button("Load More") { model.loadMore(offset: nextOffset) }
                                .disabled(model.isBusy)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .task(id: context) {
            inputRequest = nil
            artwork = nil
            pendingAction = nil
            confirmingAction = false
            model.open(context) { [weak logger = workspace] message in logger?.log(message) }
        }
        .onDisappear { model.stop() }
        .sheet(item: $artwork) { selection in
            if let client = workspace.client {
                ArtworkInspector(selection: selection, client: client, isDemo: workspace.isDemo)
            }
        }
        .sheet(item: $inputRequest) { request in
            LibraryInputSheet(request: request) { value in
                model.select(request.row, input: value)
            }
        }
        .confirmationDialog("Run Roon action?", isPresented: $confirmingAction, presenting: pendingAction) { row in
            Button(row.item.title) { model.select(row) }
        } message: { _ in
            Text(actionConfirmationMessage)
        }
    }

    private var actionConfirmationMessage: String {
        if let zone = workspace.selectedZone {
            "Roon will run this action with \(zone.displayName) as the target zone."
        } else {
            "Roon will run this action. Select a zone first if it needs a playback target."
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button { model.goUp() } label: { Label("Up One Level", systemImage: "chevron.up") }
                .labelStyle(.iconOnly)
                .help("Up one level")
                .disabled(model.isBusy || (model.list?.level ?? 0) <= 0)

            Button { model.goHome() } label: { Label("Go to Root", systemImage: "house") }
                .labelStyle(.iconOnly)
                .help("Go to the root of this hierarchy")
                .disabled(model.isBusy || workspace.client == nil)

            Button { model.refresh() } label: { Label("Refresh List", systemImage: "arrow.clockwise") }
                .labelStyle(.iconOnly)
                .help("Refresh the current list")
                .disabled(model.isBusy || workspace.client == nil)

            Picker("Hierarchy", selection: $hierarchy) {
                ForEach(LibraryHierarchy.allCases) { hierarchy in
                    Text(hierarchy.label).tag(hierarchy)
                }
            }
            .fixedSize()

            Spacer(minLength: 10)
            if model.isBusy {
                ProgressView().controlSize(.small).accessibilityLabel("Loading library")
            }
        }
    }

    @ViewBuilder private var listHeader: some View {
        if let list = model.list {
            HStack(alignment: .center, spacing: 14) {
                if let key = list.imageKey, let client = workspace.client {
                    Button {
                        artwork = ArtworkSelection(key: key, title: list.title)
                    } label: {
                        ArtworkThumbnail(key: key, client: client)
                    }
                    .buttonStyle(.plain)
                    .help("Inspect artwork")
                    .accessibilityLabel("Inspect artwork for \(list.title)")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(list.title).font(.title2.weight(.semibold))
                    if let subtitle = list.subtitle, !subtitle.isEmpty {
                        Text(subtitle).foregroundStyle(.secondary)
                    }
                    Text(list.count == 1 ? "1 item" : "\(list.count) items")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.vertical, 3)
        }
    }

    @ViewBuilder private var statusMessage: some View {
        if let message = model.message {
            Label(message.text, systemImage: message.isError ? "exclamationmark.triangle.fill" : "info.circle")
                .font(.callout)
                .foregroundStyle(message.isError ? Color.red : Color.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var rows: some View {
        LazyVStack(alignment: .leading, spacing: 1) {
            ForEach(model.rows) { row in
                rowView(row)
                Divider()
            }
        }
        .disabled(model.isBusy)
    }

    @ViewBuilder private func rowView(_ row: LibraryRow) -> some View {
        if row.item.hint == .header {
            Text(row.item.title)
                .font(.headline)
                .foregroundStyle(.secondary)
                .padding(.vertical, 9)
        } else {
            HStack(spacing: 10) {
                if row.item.itemKey != nil {
                    Button { choose(row) } label: { rowLabel(row) }
                        .buttonStyle(.plain)
                } else {
                    rowLabel(row)
                }
                if let key = row.item.imageKey {
                    Button {
                        artwork = ArtworkSelection(key: key, title: row.item.title)
                    } label: {
                        Label("Artwork", systemImage: "photo")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .help("Inspect artwork")
                    .accessibilityLabel("Inspect artwork for \(row.item.title)")
                }
            }
        }
    }

    private func rowLabel(_ row: LibraryRow) -> some View {
        HStack(alignment: .center, spacing: 11) {
            Image(systemName: row.symbol)
                .foregroundStyle(.tint)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.item.title).font(.body.weight(.medium))
                if let subtitle = row.item.subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            if row.item.itemKey != nil {
                Image(systemName: row.item.hint == .action ? "arrow.up.right" : "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }

    private func choose(_ row: LibraryRow) {
        if let prompt = row.item.inputPrompt {
            inputRequest = LibraryInput(row: row, prompt: prompt)
        } else if row.item.hint == .action || (model.list?.hint == .actionList && row.item.hint == nil) {
            pendingAction = row
            confirmingAction = true
        } else {
            model.select(row)
        }
    }

    private func emptyMessage(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private enum LibraryHierarchy: String, CaseIterable, Identifiable {
    case library, albums, artists, composers, genres, playlists, radio, search, settings

    var id: Self { self }

    var label: String {
        switch self {
        case .library: "Library"
        case .albums: "Albums"
        case .artists: "Artists"
        case .composers: "Composers"
        case .genres: "Genres"
        case .playlists: "Playlists"
        case .radio: "Internet Radio"
        case .search: "Search"
        case .settings: "Settings"
        }
    }

    var apiValue: RoonBrowseHierarchy {
        switch self {
        case .library: .browse
        case .radio: .internetRadio
        default: .init(rawValue: rawValue)
        }
    }
}

private struct LibraryContext: Equatable {
    let client: RoonClient?
    let hierarchy: LibraryHierarchy
    let zoneID: String?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.client === rhs.client && lhs.hierarchy == rhs.hierarchy && lhs.zoneID == rhs.zoneID
    }
}

private struct LibraryRow: Identifiable {
    let id: Int
    let item: RoonBrowseItem

    var symbol: String {
        if item.inputPrompt != nil { return "magnifyingglass" }
        switch item.hint {
        case .action: return "play.circle"
        case .actionList: return "list.bullet.rectangle"
        case .list: return "folder"
        default: return "music.note"
        }
    }
}

private struct LibraryInput: Identifiable {
    let row: LibraryRow
    let prompt: RoonBrowseInputPrompt

    var id: Int { row.id }
}

@MainActor
private struct LibraryInputSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var value: String
    let request: LibraryInput
    let submit: (String) -> Void

    init(request: LibraryInput, submit: @escaping (String) -> Void) {
        self.request = request
        self.submit = submit
        _value = State(initialValue: request.prompt.value ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(request.prompt.prompt).font(.headline)
            if request.prompt.isPassword == true {
                SecureField(request.prompt.prompt, text: $value)
            } else {
                TextField(request.prompt.prompt, text: $value)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(request.prompt.action) {
                    submit(value)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 360)
    }
}

@MainActor
private final class LibraryBrowser: ObservableObject {
    @Published private(set) var list: RoonBrowseList?
    @Published private(set) var rows: [LibraryRow] = []
    @Published private(set) var nextOffset: Int?
    @Published private(set) var isBusy = false
    @Published private(set) var message: Message?

    struct Message {
        let text: String
        let isError: Bool
    }

    private var context: LibraryContext?
    private var sessionKey = UUID().uuidString
    private var operation: Task<Void, Never>?
    private var operationID = UUID()
    private var report: ((String) -> Void)?
    private let pageSize = 8

    func open(_ context: LibraryContext, report: @escaping (String) -> Void) {
        stop()
        self.context = context
        self.report = report
        sessionKey = UUID().uuidString
        list = nil
        rows = []
        nextOffset = nil
        message = nil
        goHome()
    }

    func stop() {
        operationID = UUID()
        operation?.cancel()
        operation = nil
        isBusy = false
    }

    func goHome() { navigate(popAll: true) }
    func goUp() { navigate(popLevels: 1) }
    func refresh() { navigate(refreshList: true) }

    func select(_ row: LibraryRow, input: String? = nil) {
        guard row.item.itemKey != nil else { return }
        navigate(row: row, input: input)
    }

    func loadMore(offset: Int) {
        guard let list else { return }
        run { browser, client, context, id in
            let page = try await browser.fetchPage(client, context: context, level: list.level, offset: offset)
            guard browser.operationID == id else { return }
            browser.apply(page, append: true)
        }
    }

    private func navigate(
        row: LibraryRow? = nil,
        input: String? = nil,
        popAll: Bool? = nil,
        popLevels: Int? = nil,
        refreshList: Bool? = nil
    ) {
        run { browser, client, context, id in
            let result = try await client.browse(
                hierarchy: context.hierarchy.apiValue,
                multiSessionKey: browser.sessionKey,
                itemKey: row?.item.itemKey,
                input: input,
                zoneOrOutputID: context.zoneID,
                popAll: popAll,
                popLevels: popLevels,
                refreshList: refreshList
            )
            guard browser.operationID == id else { return }
            browser.report?("Browse · \(context.hierarchy.label)")
            switch result.action {
            case .list:
                guard let list = result.list else { throw RoonLibraryError.missingResponseBody }
                browser.list = list
                browser.rows = []
                browser.nextOffset = nil
                let page = try await browser.fetchPage(client, context: context, level: list.level, offset: 0)
                guard browser.operationID == id else { return }
                browser.apply(page, append: false)
            case .replaceItem, .removeItem:
                // Refresh cached offsets after a server-side insert, replacement, or removal.
                if let list = browser.list {
                    let page = try await browser.fetchPage(client, context: context, level: list.level, offset: 0)
                    guard browser.operationID == id else { return }
                    browser.apply(page, append: false)
                }
            case .message:
                if let message = result.message {
                    browser.message = Message(text: message, isError: result.isError == true)
                }
            case .none:
                if row != nil, input == nil {
                    browser.message = Message(text: "Roon accepted the action.", isError: false)
                }
            case .unknown(let action):
                browser.message = Message(text: "Roon returned \(action).", isError: false)
            }
        }
    }

    private func fetchPage(
        _ client: RoonClient,
        context: LibraryContext,
        level: Int,
        offset: Int
    ) async throws -> RoonBrowsePage {
        try await client.load(
            hierarchy: context.hierarchy.apiValue,
            multiSessionKey: sessionKey,
            level: level,
            offset: offset,
            count: pageSize
        )
    }

    private func apply(_ page: RoonBrowsePage, append: Bool) {
        list = page.list
        let loaded = page.items.enumerated().map { LibraryRow(id: page.offset + $0.offset, item: $0.element) }
        // Roon can clamp the requested offset when the list changed between page requests.
        rows = append ? rows.filter { $0.id < page.offset } + loaded : loaded
        nextOffset = page.nextOffset
        report?("Load · \(page.items.count) items")
    }

    private func run(
        _ work: @escaping (LibraryBrowser, RoonClient, LibraryContext, UUID) async throws -> Void
    ) {
        guard !isBusy, let context, let client = context.client else { return }
        let id = UUID()
        operationID = id
        isBusy = true
        message = nil
        operation = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.operationID == id {
                    self.isBusy = false
                    self.operation = nil
                }
            }
            do {
                try await work(self, client, context, id)
            } catch {
                guard self.operationID == id, !Task.isCancelled else { return }
                self.message = Message(text: error.localizedDescription, isError: true)
                self.report?("Library · \(error.localizedDescription)")
            }
        }
    }
}
