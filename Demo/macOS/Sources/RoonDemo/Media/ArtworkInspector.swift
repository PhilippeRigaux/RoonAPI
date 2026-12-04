import AppKit
import RoonAPI
import SwiftUI

struct ArtworkSelection: Identifiable {
    let key: String
    let title: String

    var id: String { key }
}

@MainActor
struct ArtworkThumbnail: View {
    let key: String
    let client: RoonClient

    @State private var content: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(.quaternary)
            if let content {
                Image(nsImage: content)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .task(id: key) {
            content = nil
            let artwork = try? await client.image(key, scale: .fill, width: 112, height: 112)
            guard !Task.isCancelled, let artwork else { return }
            content = NSImage(data: artwork.data)
        }
    }
}

@MainActor
struct ArtworkInspector: View {
    @Environment(\.dismiss) private var dismiss

    let selection: ArtworkSelection
    let client: RoonClient
    let isDemo: Bool

    @State private var delivery: Delivery = .webSocket
    @State private var scale: Scale = .fit
    @State private var format: Format = .server
    @State private var size = 320
    @State private var preview: NSImage?
    @State private var details: String?
    @State private var address: URL?
    @State private var error: String?
    @State private var loading = false

    private struct Options: Equatable {
        let delivery: Delivery
        let scale: Scale
        let format: Format
        let size: Int
    }

    private enum Delivery: String, CaseIterable, Identifiable {
        case webSocket = "WebSocket", http = "HTTP"
        var id: Self { self }
    }

    private enum Scale: String, CaseIterable, Identifiable {
        case original = "Original", fit = "Fit", fill = "Fill", stretch = "Stretch"
        var id: Self { self }

        var value: RoonImageScale? {
            switch self {
            case .original: nil
            case .fit: .fit
            case .fill: .fill
            case .stretch: .stretch
            }
        }
    }

    private enum Format: String, CaseIterable, Identifiable {
        case server = "Default", jpeg = "JPEG", png = "PNG"
        var id: Self { self }

        var value: RoonImageFormat? {
            switch self {
            case .server: nil
            case .jpeg: .jpeg
            case .png: .png
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(selection.title).font(.title2.weight(.semibold))
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(.quaternary)
                if let preview {
                    Image(nsImage: preview)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(8)
                        .accessibilityLabel("Artwork for \(selection.title)")
                } else if loading {
                    ProgressView().accessibilityLabel("Loading artwork")
                } else {
                    Image(systemName: "photo")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 400, height: 270)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .frame(maxWidth: 400, alignment: .leading)
            } else if let details {
                Text(details).font(.caption.monospaced()).foregroundStyle(.secondary)
            }

            HStack {
                Picker("Delivery", selection: $delivery) {
                    Text("WebSocket").tag(Delivery.webSocket)
                    Text("HTTP").tag(Delivery.http)
                }
                Picker("Scale", selection: $scale) {
                    ForEach(Scale.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Format", selection: $format) {
                    ForEach(Format.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Picker("Size", selection: $size) {
                    Text("160 px").tag(160)
                    Text("320 px").tag(320)
                    Text("640 px").tag(640)
                }
                .fixedSize()
                .disabled(scale == .original)
                Spacer()
                if let address {
                    Button("Copy HTTP URL") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(address.absoluteString, forType: .string)
                    }
                }
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(23)
        .frame(width: 446)
        .task(id: Options(delivery: delivery, scale: scale, format: format, size: size)) {
            await load()
        }
    }

    private func load() async {
        loading = true
        preview = nil
        details = nil
        error = nil
        address = nil
        let width = scale == .original ? nil : size
        let scaleValue = scale.value
        let formatValue = format.value
        let useHTTP = delivery == .http
        defer {
            if !Task.isCancelled { loading = false }
        }
        do {
            if !isDemo {
                let url = try await client.imageURL(
                    selection.key, scale: scaleValue, width: width, height: width, format: formatValue
                )
                guard !Task.isCancelled else { return }
                address = url
            }
            let image = if useHTTP {
                try await client.imageViaHTTP(
                    selection.key, scale: scaleValue, width: width, height: width, format: formatValue,
                    session: isDemo ? DemoArtworkProtocol.session : .shared
                )
            } else {
                try await client.image(
                    selection.key, scale: scaleValue, width: width, height: width, format: formatValue
                )
            }
            guard !Task.isCancelled else { return }
            guard let bitmap = NSImage(data: image.data) else {
                error = "Roon returned an image that macOS could not display."
                return
            }
            preview = bitmap
            let transport = useHTTP && isDemo ? "In-process HTTP · " : ""
            details = "\(transport)\(image.contentType) · \(image.data.count.formatted()) bytes"
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }
}
