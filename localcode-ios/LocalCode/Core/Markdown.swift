import Foundation

/// The block structure of a Markdown reply. Inline styling is left to `AttributedString`.
enum MarkdownBlock: Identifiable, Equatable {
    case paragraph(String)
    case heading(Int, String)
    case code(String, String)
    case bullets([String])
    case numbered([String], Int)
    case quote(String)
    case rule

    var id: String {
        switch self {
        case let .paragraph(t): return "p" + t
        case let .heading(l, t): return "h\(l)" + t
        case let .code(lang, t): return "c" + lang + t
        case let .bullets(i): return "b" + i.joined(separator: "\u{1}")
        case let .numbered(i, s): return "n\(s)" + i.joined(separator: "\u{1}")
        case let .quote(t): return "q" + t
        case .rule: return "r"
        }
    }
}

enum Markdown {
    static func blocks(_ text: String) -> [MarkdownBlock] {
        var out: [MarkdownBlock] = []
        var para: [String] = []
        var bullets: [String] = []
        var numbered: [String] = []
        var numberStart = 1
        var quote: [String] = []
        var fence: (lang: String, marker: String, lines: [String])?

        func flush() {
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] }
            if !bullets.isEmpty { out.append(.bullets(bullets)); bullets = [] }
            if !numbered.isEmpty { out.append(.numbered(numbered, numberStart)); numbered = [] }
            if !quote.isEmpty { out.append(.quote(quote.joined(separator: "\n"))); quote = [] }
        }

        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if var f = fence {
                if trimmed.hasPrefix(f.marker) && trimmed.allSatisfy({ $0 == f.marker.first }) {
                    out.append(.code(f.lang, f.lines.joined(separator: "\n")))
                    fence = nil
                } else {
                    f.lines.append(line)
                    fence = f
                }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flush()
                let marker = String(trimmed.prefix(3))
                fence = (String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces), marker, [])
                continue
            }
            if trimmed.isEmpty { flush(); continue }
            if let h = heading(trimmed) { flush(); out.append(h); continue }
            if trimmed.count >= 3, Set(trimmed.replacingOccurrences(of: " ", with: "")).count == 1,
               let c = trimmed.first, "-*_".contains(c) {
                flush(); out.append(.rule); continue
            }
            if trimmed.hasPrefix(">") {
                if quote.isEmpty { flush() }
                quote.append(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
                continue
            }
            if let item = bullet(trimmed), line.prefix(while: { $0 == " " }).count < 2 || !bullets.isEmpty {
                if bullets.isEmpty { flush() }
                bullets.append(item)
                continue
            }
            if case let (n, item)? = number(trimmed) {
                if numbered.isEmpty { flush(); numberStart = n }
                numbered.append(item)
                continue
            }
            // A table stays readable as monospaced text.
            if trimmed.hasPrefix("|") {
                flush()
                if case .code("table", let body)? = out.last {
                    out[out.count - 1] = .code("table", body + "\n" + trimmed)
                } else {
                    out.append(.code("table", trimmed))
                }
                continue
            }
            if !bullets.isEmpty, line.hasPrefix("  ") {
                bullets[bullets.count - 1] += " " + trimmed; continue
            }
            if !numbered.isEmpty, line.hasPrefix("  ") {
                numbered[numbered.count - 1] += " " + trimmed; continue
            }
            if !bullets.isEmpty || !numbered.isEmpty || !quote.isEmpty { flush() }
            para.append(line)
        }
        if let f = fence { out.append(.code(f.lang, f.lines.joined(separator: "\n"))) }
        flush()
        return out
    }

    private static func heading(_ t: String) -> MarkdownBlock? {
        let hashes = t.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes), t.dropFirst(hashes).first == " " else { return nil }
        return .heading(hashes, String(t.dropFirst(hashes + 1)).trimmingCharacters(in: .whitespaces))
    }

    private static func bullet(_ t: String) -> String? {
        for m in ["- ", "* ", "+ ", "• "] where t.hasPrefix(m) {
            var item = String(t.dropFirst(m.count))
            if item.hasPrefix("[ ] ") { item = "☐ " + item.dropFirst(4) }
            if item.hasPrefix("[x] ") || item.hasPrefix("[X] ") { item = "☑ " + item.dropFirst(4) }
            return item
        }
        return nil
    }

    private static func number(_ t: String) -> (Int, String)? {
        let digits = t.prefix(while: \.isNumber)
        guard !digits.isEmpty, digits.count < 4 else { return nil }
        let rest = t.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        return (Int(digits) ?? 1, String(rest.dropFirst(2)))
    }

    /// Bold, italic, inline code and links inside one block.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
