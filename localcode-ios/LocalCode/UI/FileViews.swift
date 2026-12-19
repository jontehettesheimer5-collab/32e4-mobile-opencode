import QuickLook
import SwiftUI

enum FilePaths {
    private static let pattern = #"/workspace/[\w.\-/]*[\w\-]\.[A-Za-z0-9]{1,8}\b"#

    /// Workspace files a text mentions, in order, without repeats.
    static func mentioned(in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        var out: [String] = []
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let p = ns.substring(with: m.range)
            if !out.contains(p) { out.append(p) }
        }
        return out
    }

    /// Shows a bare file name where the reply spells out the whole workspace path; the file card below has the rest.
    static func tidy(_ text: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        var out = text
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let p = ns.substring(with: m.range)
            let name = (p as NSString).lastPathComponent
            out = (out as NSString).replacingCharacters(in: m.range, with: name)
        }
        return out
    }

    static func kind(_ ext: String) -> String {
        let k: [String: String] = [
            "html": "Web page", "htm": "Web page", "css": "Stylesheet", "js": "JavaScript", "ts": "TypeScript",
            "json": "JSON", "md": "Markdown", "txt": "Text", "csv": "Table", "py": "Python", "sh": "Script",
            "svg": "Image", "png": "Image", "jpg": "Photo", "jpeg": "Photo", "gif": "Image", "webp": "Image",
            "pdf": "PDF", "docx": "Word document", "xlsx": "Spreadsheet", "pptx": "Slides", "zip": "Archive",
            "mp3": "Audio", "mp4": "Video", "swift": "Swift", "kt": "Kotlin", "java": "Java", "go": "Go", "rs": "Rust",
        ]
        return k[ext] ?? (ext.isEmpty ? "File" : ext.uppercased() + " file")
    }

    static func icon(_ ext: String) -> String {
        switch ext {
        case "png", "jpg", "jpeg", "gif", "webp", "svg", "heic": return "photo"
        case "pdf": return "doc.richtext"
        case "html", "htm": return "globe"
        case "zip": return "doc.zipper"
        case "mp3", "wav", "m4a": return "waveform"
        case "mp4", "mov": return "film"
        case "csv", "xlsx": return "tablecells"
        case "md", "txt", "docx": return "doc.text"
        default: return "chevron.left.forwardslash.chevron.right"
        }
    }
}

/// A file Local Code made or changed: tap to preview it, then save or share it from there.
struct FileCard: View {
    @Environment(ChatStore.self) private var store
    let path: String
    @State private var loading = false
    @State private var preview: URL?
    @State private var error: String?

    private var name: String { (path as NSString).lastPathComponent }
    private var ext: String { (name as NSString).pathExtension.lowercased() }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: FilePaths.icon(ext))
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.text)
                    .frame(width: 40, height: 40)
                    .background(Theme.raised2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(error ?? FilePaths.kind(ext))
                        .font(.caption)
                        .foregroundStyle(error == nil ? Theme.weak : Theme.danger)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if loading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 20))
                        .foregroundStyle(Theme.weak)
                }
            }
            .padding(10)
            .card(radius: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open \(name)")
        .sheet(item: Binding(get: { preview.map(PreviewItem.init) }, set: { if $0 == nil { preview = nil } })) { item in
            QuickLookView(url: item.url).ignoresSafeArea()
        }
    }

    private func open() {
        guard !loading, let api = store.server else { return }
        loading = true
        error = nil
        Task {
            defer { loading = false }
            do {
                let data = try await api.fileContent(path)
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("files", isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let url = dir.appendingPathComponent(name)
                try data.write(to: url, options: .atomic)
                preview = url
            } catch {
                self.error = "Could not open: " + error.localizedDescription
            }
        }
    }
}

struct PreviewItem: Identifiable {
    let url: URL
    var id: String { url.path }
}

/// Apple's file preview, with its own share button for saving to Files or sending the file on.
struct QuickLookView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UINavigationController {
        let ql = QLPreviewController()
        ql.dataSource = context.coordinator
        ql.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { _ in
            ql.dismiss(animated: true)
        })
        return UINavigationController(rootViewController: ql)
    }

    func updateUIViewController(_ vc: UINavigationController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
}

/// A file the user attached, shown small inside their message.
struct FileChip: View {
    let name: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: FilePaths.icon((name as NSString).pathExtension.lowercased()))
            Text(name).lineLimit(1).truncationMode(.middle)
        }
        .font(.footnote)
        .foregroundStyle(Theme.muted)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Theme.raised2, in: Capsule())
    }
}
