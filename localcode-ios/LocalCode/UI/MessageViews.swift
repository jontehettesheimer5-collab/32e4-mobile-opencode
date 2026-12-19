import SwiftUI

struct UserBubble: View {
    let raw: String
    var images: [String] = []

    init(text: String, images: [String] = []) {
        raw = text
        self.images = images
    }

    private static let marker = "Attached file"

    /// The message without the line that lists uploaded files, and the names from that line.
    private var split: (text: String, files: [String]) {
        guard let r = raw.range(of: UserBubble.marker), raw[r.lowerBound...].contains("(already saved in the workspace)") else { return (raw, []) }
        let names = FilePaths.mentioned(in: String(raw[r.lowerBound...])).map { ($0 as NSString).lastPathComponent }
        return (String(raw[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines), names)
    }

    private var text: String { split.text }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            let files = split.files
            if !files.isEmpty {
                VStack(alignment: .trailing, spacing: 6) {
                    ForEach(files, id: \.self) { FileChip(name: $0) }
                }
            }
            if !images.isEmpty {
                HStack(spacing: 6) {
                    ForEach(images, id: \.self) { url in
                        if let img = DataURLImage.decode(url) {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 96, height: 96)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
            }
            if !text.isEmpty {
                Text(text)
                    .font(.body)
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Theme.raised2, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 48)
        .contextMenu {
            if !text.isEmpty {
                Button { UIPasteboard.general.string = text } label: { Label("Copy", systemImage: "doc.on.doc") }
            }
        }
    }
}

enum DataURLImage {
    static func decode(_ url: String) -> UIImage? {
        guard url.hasPrefix("data:"), let comma = url.firstIndex(of: ",") else { return nil }
        guard let data = Data(base64Encoded: String(url[url.index(after: comma)...])) else { return nil }
        return UIImage(data: data)
    }
}

/// One assistant reply: text, thinking, tool steps and errors, in order, then the files it made.
struct AssistantMessage: View {
    let message: ChatMessage
    @AppStorage(Prefs.showReasoning) private var showReasoning = true
    @AppStorage(Prefs.showTools) private var showTools = true
    @AppStorage(Prefs.hidePaths) private var hidePaths = true

    private var copyText: String {
        message.parts.filter { $0.type == "text" && !$0.synthetic }.compactMap(\.text).joined(separator: "\n\n")
    }

    /// Files written or changed in this reply, and files the reply names.
    private var files: [String] {
        var out: [String] = []
        for p in message.parts {
            if p.type == "tool", ["write", "edit", "patch", "multiedit"].contains(p.tool ?? ""), p.state?.status == "completed",
               let fp = p.state?.input?["filePath"]?.string, !out.contains(fp), !fp.contains("/.lc-") {
                out.append(fp)
            }
            if p.type == "text", !p.synthetic, let t = p.text {
                for f in FilePaths.mentioned(in: t) where !out.contains(f) { out.append(f) }
            }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(message.parts) { part in
                switch part.type {
                case "text" where !part.synthetic && !(part.text ?? "").isEmpty:
                    MarkdownView(text: hidePaths ? FilePaths.tidy(part.text ?? "") : (part.text ?? ""))
                case "reasoning" where showReasoning && !(part.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
                    ReasoningRow(text: part.text ?? "")
                case "tool" where showTools:
                    ToolRow(part: part)
                default:
                    EmptyView()
                }
            }
            let made = files
            if !made.isEmpty {
                VStack(spacing: 8) {
                    ForEach(made, id: \.self) { FileCard(path: $0) }
                }
                .padding(.top, 2)
            }
            if let err = message.errorText {
                Label(err.contains("Abort") ? "Stopped" : err, systemImage: err.contains("Abort") ? "stop.circle" : "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(err.contains("Abort") ? Theme.weak : Theme.danger)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            if !copyText.isEmpty {
                Button { UIPasteboard.general.string = copyText } label: { Label("Copy", systemImage: "doc.on.doc") }
                ShareLink(item: copyText) { Label("Share", systemImage: "square.and.arrow.up") }
            }
        }
    }
}

struct ReasoningRow: View {
    let text: String
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.snappy) { open.toggle() } } label: {
                HStack(spacing: 5) {
                    Text(open ? "Hide thinking" : "Show thinking")
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .font(.subheadline)
                .foregroundStyle(Theme.weak)
            }
            .buttonStyle(.plain)
            if open {
                Text(Markdown.inline(text))
                    .font(.subheadline)
                    .foregroundStyle(Theme.weak)
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 2) }
                    .textSelection(.enabled)
            }
        }
    }
}

/// A tool step in one quiet line; tap to see what it returned.
struct ToolRow: View {
    let part: MessagePart
    @State private var open = false

    private var tool: String { part.tool ?? "tool" }
    private var status: String { part.state?.status ?? "pending" }

    private var icon: String {
        switch tool {
        case "bash": return "terminal"
        case "edit", "write", "patch", "multiedit": return "pencil"
        case "read": return "doc.text"
        case "glob", "grep", "list", "codesearch": return "magnifyingglass"
        case "webfetch", "websearch": return "globe"
        case "todowrite", "todoread": return "checklist"
        case "task": return "person.2"
        default: return "wrench.and.screwdriver"
        }
    }

    private var label: String { ToolRow.label(part, running: false) }

    /// A tool step in plain words: past tense in the reply, present tense in the live status line.
    static func label(_ part: MessagePart, running: Bool) -> String {
        let input = part.state?.input
        let path = input?["filePath"]?.string ?? input?["path"]?.string
        let file = path.map { $0.split(separator: "/").last.map(String.init) ?? $0 }
        let r = running
        switch part.tool ?? "" {
        case "bash":
            let what = input?["description"]?.string ?? input?["command"]?.string
            return r ? "Running: " + (what ?? "a command") : (what ?? "Ran a command")
        case "edit", "patch", "multiedit": return (r ? "Editing " : "Edited ") + (file ?? "a file")
        case "write": return (r ? "Writing " : "Wrote ") + (file ?? "a file")
        case "read": return (r ? "Reading " : "Read ") + (file ?? "a file")
        case "glob", "grep": return (r ? "Searching " : "Searched ") + (input?["pattern"]?.string ?? "files")
        case "list": return r ? "Looking at the files" : "Listed files"
        case "webfetch": return (r ? "Opening " : "Opened ") + (input?["url"]?.string ?? "a page")
        case "websearch": return r ? "Searching the web" : "Searched the web"
        case "todowrite": return r ? "Planning the steps" : "Updated the plan"
        case "task": return input?["description"]?.string ?? (r ? "Working on a subtask" : "Worked on a subtask")
        default: return part.state?.title ?? (part.tool ?? "Working")
        }
    }

    private var detail: String? {
        let s = part.state?.error ?? part.state?.output
        guard let s, !s.isEmpty else { return nil }
        return s.count > 4000 ? String(s.prefix(4000)) + "\n…" : s
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                if detail != nil { withAnimation(.snappy) { open.toggle() } }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .frame(width: 18)
                    Text(label)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    if status == "running" || status == "pending" {
                        ProgressView().controlSize(.mini)
                    } else if status == "error" {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(Theme.danger)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Theme.weak)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open, let detail {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(detail)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                        .textSelection(.enabled)
                        .padding(10)
                }
                .frame(maxHeight: 260)
                .background(Theme.raised2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }
}

/// The live line under a reply in progress, like the Claude app: the moving mark, what is happening now, and for how long.
struct StatusRow: View {
    let status: String?
    let since: Date

    private static let idle = ["Thinking…", "Pondering…", "Working it out…", "Connecting the dots…", "Considering…"]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tl in
            let secs = max(0, Int(tl.date.timeIntervalSince(since)))
            HStack(spacing: 10) {
                FoldedL(size: 24, active: true)
                Text(status ?? StatusRow.idle[(secs / 4) % StatusRow.idle.count])
                    .font(.subheadline)
                    .foregroundStyle(Theme.weak)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.25), value: status)
                Spacer(minLength: 8)
                if secs >= 3 {
                    Text(secs >= 60 ? "\(secs / 60)m \(secs % 60)s" : "\(secs)s")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Theme.weak.opacity(0.8))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct PermissionCard: View {
    let request: PermissionRequest
    let onAnswer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(request.headline)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.text)
            if let d = request.detail, !d.isEmpty {
                ScrollView {
                    Text(d)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 140)
                .padding(10)
                .background(Theme.raised2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            HStack(spacing: 10) {
                Button { onAnswer(false) } label: {
                    Text("Deny").frame(maxWidth: .infinity, minHeight: 40)
                        .foregroundStyle(Theme.text)
                        .background(Theme.raised2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                Button { onAnswer(true) } label: {
                    Text("Allow").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 40)
                        .foregroundStyle(Theme.onAccent)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .font(.subheadline)
        }
        .padding(14)
        .card()
    }
}
