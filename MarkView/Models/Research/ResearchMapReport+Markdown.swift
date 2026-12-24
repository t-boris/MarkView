import Foundation

/// How the report reads Markdown text, line by line, and the small text helpers its parts share.
extension ResearchMapReport {
    // MARK: Markdown lines

    enum LineKind { case blank, heading, bullet, paragraph, placeholder, table, code }

    /// The lines of a Markdown text with what each one is. Lines inside fenced blocks are `code`; an indented line right
    /// after a bullet belongs to the bullet.
    static func classify(_ markdown: String) -> [(kind: LineKind, text: String)] {
        var out: [(LineKind, String)] = []
        var fence: String?
        var inBullet = false
        for raw in markdown.components(separatedBy: "\n") {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                out.append((.code, raw))
                if trimmed.hasPrefix(open) { fence = nil }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = String(trimmed.prefix(3))
                inBullet = false
                out.append((.code, raw))
                continue
            }
            let kind = lineKind(raw, trimmed: trimmed, inBullet: inBullet)
            inBullet = kind == .bullet
            out.append((kind, raw))
        }
        return out
    }

    /// The kind of a line outside fenced blocks.
    private static func lineKind(_ raw: String, trimmed: String, inBullet: Bool) -> LineKind {
        if trimmed.isEmpty { return .blank }
        if trimmed.range(of: #"^#{1,6}\s"#, options: .regularExpression) != nil { return .heading }
        if trimmed.range(of: #"^\{\{[^{}]*\}\}$"#, options: .regularExpression) != nil { return .placeholder }
        if trimmed.range(of: #"^([-*+]|\d+[.)])\s"#, options: .regularExpression) != nil { return .bullet }
        if trimmed.hasPrefix("|") { return .table }
        let continuesBullet = inBullet && (raw.hasPrefix("  ") || raw.hasPrefix("\t"))
        return continuesBullet ? .bullet : .paragraph
    }

    /// Characters of running prose in a Markdown text (no lists, headings, tables, code or placeholders).
    static func proseCharacters(_ markdown: String) -> Int {
        classify(markdown).filter { $0.kind == .paragraph }.reduce(0) { $0 + $1.text.trimmingCharacters(in: .whitespaces).count }
    }

    static func withoutFences(_ markdown: String) -> String {
        classify(markdown).filter { $0.kind != .code }.map { $0.text }.joined(separator: "\n")
    }

    static func withoutInlineCode(_ text: String) -> String {
        text.replacingOccurrences(of: #"`[^`\n]*`"#, with: "", options: .regularExpression)
    }

    static func withoutCode(_ markdown: String) -> String { withoutInlineCode(withoutFences(markdown)) }

    // MARK: Small helpers

    static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func cap(_ text: String, _ limit: Int) -> String {
        text.count <= limit ? text : String(text.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    /// Every match of `pattern` in `text` as its capture groups (index 0 is the whole match).
    static func matches(_ pattern: String, in text: String) -> [[String]] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        let whole = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: whole).map { match in
            (0..<match.numberOfRanges).map { index in
                Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
            }
        }
    }
}
