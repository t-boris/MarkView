import Foundation

/// The parts of a node's Markdown that a translation must keep.
extension ResearchMapTranslation {

    // MARK: - Mermaid

    /// A Mermaid block with its label text taken out, so that two blocks that differ only in label text compare equal.
    /// Kept: the diagram type line, ids, arrows, keywords, shapes and classes. Dropped: `%%` comments and the label text
    /// (in quotes, in `[]` `()` `{}`, between `|`, after the colon of a sequence message or note, after `as`, after
    /// `loop`/`alt`/`opt` and the like). Fits the flowchart that `DiagramAI.mermaid` writes and the sequence diagram
    /// that `DiagramAI.sequenceMermaid` writes; a diagram of another kind is compared by its quotes, brackets and bars.
    static func skeleton(ofMermaid source: String) -> String {
        var lines = source.components(separatedBy: "\n")
            .map { collapse($0) }
            .filter { !$0.isEmpty && !$0.hasPrefix("%%") }
        guard let first = lines.first else { return "" }
        let kind = first.lowercased()
        let isSequence = kind.hasPrefix("sequencediagram")
        let isER = kind.hasPrefix("erdiagram")
        for i in lines.indices.dropFirst() {
            lines[i] = isSequence ? sequenceSkeleton(lines[i]) : (isER ? erSkeleton(lines[i]) : flowSkeleton(lines[i]))
        }
        return lines.joined(separator: "\n")
    }

    private static let sequenceBlocks = ["loop", "alt", "else", "opt", "par", "and", "critical", "option", "break", "rect", "title", "box"]

    private static func sequenceSkeleton(_ line: String) -> String {
        let lower = line.lowercased()
        // participant p0 as Label / actor A as Label
        for keyword in ["participant", "actor"] where lower.hasPrefix(keyword + " ") {
            let words = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true).map(String.init)
            if words.count >= 4, words[2].lowercased() == "as" { return "\(words[0]) \(words[1]) as _" }
            return line
        }
        // loop text / alt text / else text ...
        for keyword in sequenceBlocks where lower == keyword || lower.hasPrefix(keyword + " ") { return keyword + " _" }
        // Note over A,B: text / a message `A->>B: text`
        if let colon = line.firstIndex(of: ":") { return String(line[..<colon]).trimmingCharacters(in: .whitespaces) + ": _" }
        return line
    }

    private static func erSkeleton(_ line: String) -> String {
        // ENTITY ||--o{ OTHER : label
        if let range = line.range(of: " : ") { return String(line[..<range.lowerBound]) + " : _" }
        return flowSkeleton(line)
    }

    private static func flowSkeleton(_ line: String) -> String {
        // Quoted text first (it may hold brackets), then the outer bracket groups, then the text on arrows.
        var text = replacing(line, pattern: "\"[^\"]*\"", with: "\"_\"")
        text = replacingBrackets(text)
        text = replacing(text, pattern: "\\|[^|]*\\|", with: "|_|")
        return collapse(text)
    }

    /// Every outermost `[...]`, `(...)` or `{...}` group becomes its first opener, `_` and its last closer.
    private static func replacingBrackets(_ line: String) -> String {
        let openers: Set<Character> = ["[", "(", "{"], closers: Set<Character> = ["]", ")", "}"]
        var result = "", depth = 0, group = "", opener: Character = "[", lastCloser: Character = "]"
        for ch in line {
            if depth == 0 {
                if openers.contains(ch) { depth = 1; opener = ch; group = String(ch) } else { result.append(ch) }
            } else {
                if openers.contains(ch) { depth += 1 } else if closers.contains(ch) { depth -= 1; lastCloser = ch }
                group.append(ch)
                if depth == 0 { result += String(opener) + "_" + String(lastCloser); group = "" }
            }
        }
        return result + group   // an unbalanced rest stays as written, so a damaged line never compares equal by accident
    }

    private static func replacing(_ text: String, pattern: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: NSRegularExpression.escapedTemplate(for: template))
    }

    private static func collapse(_ text: String) -> String {
        text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" }).joined(separator: " ")
    }

    // MARK: - Reading Markdown

    private struct Fence {
        var open: Int
        var close: Int
        var language: String
    }

    /// Fenced blocks of a text as line ranges (an unclosed one runs to the end).
    private static func fences(in lines: [String]) -> [Fence] {
        var result: [Fence] = []
        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                let language = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased().split(separator: " ").first.map(String.init) ?? ""
                var j = i + 1
                while j < lines.count, !lines[j].trimmingCharacters(in: .whitespaces).hasPrefix("```") { j += 1 }
                result.append(Fence(open: i, close: min(j, lines.count - 1), language: language))
                i = j + 1
            } else {
                i += 1
            }
        }
        return result
    }

    struct MermaidBlock {
        var open: Int
        var close: Int
        var lines: [String]
        var source: String
    }

    static func mermaidBlocks(in text: String) -> [MermaidBlock] {
        let lines = text.components(separatedBy: "\n")
        return fences(in: lines).filter { $0.language == "mermaid" }.map { fence in
            let closed = fence.close > fence.open && lines[fence.close].trimmingCharacters(in: .whitespaces).hasPrefix("```")
            let body = lines[(fence.open + 1)..<(closed ? fence.close : lines.count)]
            return MermaidBlock(open: fence.open, close: closed ? fence.close : lines.count - 1, lines: Array(lines[fence.open...(closed ? fence.close : lines.count - 1)]),
                                source: body.joined(separator: "\n"))
        }
    }

    /// The fenced blocks that are not Mermaid, each with its fence lines.
    static func codeBlocks(in text: String) -> [String] {
        let lines = text.components(separatedBy: "\n")
        return fences(in: lines).filter { $0.language != "mermaid" }.map { lines[$0.open...$0.close].joined(separator: "\n") }
    }

    /// The lines outside fenced blocks.
    static func prose(of text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        var inside = Set<Int>()
        for fence in fences(in: lines) { inside.formUnion(fence.open...fence.close) }
        return lines.enumerated().filter { !inside.contains($0.offset) }.map(\.element).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Link and image targets and bare web addresses of the prose of `texts`, sorted. A link's target counts once, whether it is
    /// written as `[text](address)` or as an address in the text.
    static func addresses(in texts: [String]) -> [String] {
        var found: [String] = []
        for text in texts.map(prose(of:)) {
            let links = takingLinkTargets(from: text)
            found += links.targets
            found += bareAddresses(in: links.rest)
        }
        return found.sorted()
    }

    /// The targets of `[text](address)` links, and the text with those targets cut out.
    private static func takingLinkTargets(from text: String) -> (targets: [String], rest: String) {
        guard let regex = try? NSRegularExpression(pattern: "\\]\\(\\s*<?([^)\\s>]+)") else {
            preconditionFailure("the link target pattern is a constant and compiles")
        }
        var targets: [String] = [], rest = text
        let ns = text as NSString
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            targets.append(ns.substring(with: match.range(at: 1)))
            rest = (rest as NSString).replacingCharacters(in: match.range, with: "] (")
        }
        return (targets, rest)
    }

    private static func bareAddresses(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "https?://[^\\s<>\"'`)\\]]+") else {
            preconditionFailure("the web address pattern is a constant and compiles")
        }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { match in
            var url = ns.substring(with: match.range)
            while let last = url.last, ".,;:!?".contains(last) { url.removeLast() }
            return url
        }
    }

    /// The spans of `inline code` in the prose of `texts`, sorted.
    static func inlineCode(in texts: [String]) -> [String] {
        var found: [String] = []
        guard let regex = try? NSRegularExpression(pattern: "`([^`\\n]+)`") else { return [] }
        for text in texts.map(prose(of:)) {
            let ns = text as NSString
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) { found.append(ns.substring(with: match.range(at: 1))) }
        }
        return found.sorted()
    }
}
