import AppKit
import Quartz
import SwiftUI

enum ExplorerHelpTopic: String, CaseIterable {
    case guide = "Demo Guide"
    case api = "API Reference"

    var url: URL? {
        let resource = self == .guide ? "DemoGuide" : "RoonAPI"
        if let bundled = Bundle.main.url(forResource: resource, withExtension: "md") { return bundled }

        // SwiftPM development builds read the same guides directly from the checkout.
        let package = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { current, _ in
            current.deletingLastPathComponent()
        }
        let file = self == .guide ? package.appendingPathComponent("README.md") :
            package.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Docs/API.md")
        return FileManager.default.isReadableFile(atPath: file.path) ? file : nil
    }
}

struct ExplorerHelpView: View {
    @Binding var topic: ExplorerHelpTopic

    var body: some View {
        VStack(spacing: 0) {
            Picker("Document", selection: $topic) {
                ForEach(ExplorerHelpTopic.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize().padding(12)
            Divider()
            if let url = topic.url {
                HelpPreview(url: url)
            } else {
                Text("This guide could not be found in the app bundle or source checkout.")
                    .foregroundStyle(.secondary)
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 480, minHeight: 360)
    }
}

private struct HelpPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        QLPreviewView(frame: .zero, style: .normal)
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL) != url as NSURL {
            view.previewItem = url as NSURL
        }
    }
}
