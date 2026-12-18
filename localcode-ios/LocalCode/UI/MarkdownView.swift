import SwiftUI

struct MarkdownView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(Markdown.blocks(text).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case let .paragraph(t):
            Text(Markdown.inline(t))
                .font(.body)
                .lineSpacing(3)
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
        case let .heading(level, t):
            Text(Markdown.inline(t))
                .font(level == 1 ? .title2.weight(.semibold) : level == 2 ? .title3.weight(.semibold) : .headline)
                .foregroundStyle(Theme.text)
                .padding(.top, 4)
                .textSelection(.enabled)
        case let .code(lang, t):
            CodeBlock(language: lang, code: t)
        case let .bullets(items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("•").foregroundStyle(Theme.weak)
                        Text(Markdown.inline(item)).foregroundStyle(Theme.text).textSelection(.enabled)
                    }
                }
            }
        case let .numbered(items, start):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(start + i).").monospacedDigit().foregroundStyle(Theme.weak)
                        Text(Markdown.inline(item)).foregroundStyle(Theme.text).textSelection(.enabled)
                    }
                }
            }
        case let .quote(t):
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 1.5).fill(Theme.line).frame(width: 3)
                Text(Markdown.inline(t)).foregroundStyle(Theme.muted).textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .rule:
            Rectangle().fill(Theme.line).frame(height: 1)
        }
    }
}

struct CodeBlock: View {
    let language: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.caption)
                    .foregroundStyle(Theme.weak)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                        .foregroundStyle(Theme.weak)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
            }
        }
        .background(Theme.raised2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
