import Foundation

/// Research documents (feature new-research-repository-grounded-analysis): the file format,
/// its path, the fact/inference label check and the section bookkeeping for follow-ups,
/// retries and comments. Pure (Foundation + FrontMatter) so `tools/tests` can compile it alone.
///
/// Layout (DEC-008): front matter (`type: research`, id, title, question, created, status,
/// web_queries), `# title`, `## Question`, `## Summary`, `## Findings` (every item starts with
/// one label), `## Recommendations`, `## Sources`. Each follow-up is appended after a `---` line
/// as `## Follow-up N: <question> (<date>)`. `> ⚠️ Incomplete: <what failed>` at the top of a
/// section marks it incomplete.
enum ResearchDocument {
    static let folder = "docs/research"
    static let incompletePrefix = "> ⚠️ Incomplete:"

    enum Label: String, CaseIterable {
        case projectFact = "Project fact"
        case externalFact = "External fact"
        case aiInference = "AI inference"
        case openAssumption = "Open assumption"
    }

    // MARK: - Path (DEC-006)

    /// A file-name slug of the question: Latin letters and digits, at most 8 words and 60
    /// characters. Other scripts are transliterated; "research" when nothing is left.
    static func slug(_ question: String) -> String {
        let latin = question.applyingTransform(.toLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false) ?? question
        let mapped = latin.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
        var slug = String(mapped).split(separator: "-").prefix(8).joined(separator: "-")
        if slug.count > 60 {
            slug = String(slug.prefix(60))
            while slug.hasSuffix("-") { slug.removeLast() }
        }
        return slug.isEmpty ? "research" : slug
    }

    /// `docs/research/<date>-<slug>.md`, with `-2`, `-3`, … when `exists` reports the path taken.
    static func relativePath(question: String, date: String, exists: (String) -> Bool) -> String {
        let base = "\(folder)/\(date)-\(slug(question))"
        if !exists(base + ".md") { return base + ".md" }
        var n = 2
        while exists("\(base)-\(n).md") { n += 1 }
        return "\(base)-\(n).md"
    }

    /// The document id: its file name without the extension.
    static func id(forPath path: String) -> String {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    // MARK: - Detection (DEC-007)

    /// True for any Markdown whose front matter says `type: research`, wherever it lives.
    static func isResearch(_ text: String) -> Bool {
        FrontMatter.split(text).0.string("type") == "research"
    }

    // MARK: - The AI's answer

    /// The sections the AI writes; the app adds the front matter, title, question and sources.
    struct Answer: Equatable {
        /// The title the AI gave a new research (`## Title`); empty when it gave none.
        var title = ""
        var summary = ""
        var findings: [String] = []
        var recommendations = ""
    }

    /// Reads `Summary`, `Findings` and `Recommendations` headings (any level) from the answer.
    /// Text before the first of them is the agent's narration and is dropped; an answer without
    /// any of them (e.g. cut off early) counts as a summary.
    static func parseAnswer(_ markdown: String) -> Answer {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var parts: [String: [String]] = [:]
        var current: String?
        var sawHeading = false
        for line in lines {
            if let key = answerHeading(line) {
                current = key
                sawHeading = true
                continue
            }
            if let current { parts[current, default: []].append(line) }
        }
        func text(_ key: String) -> String {
            (parts[key] ?? []).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard sawHeading else {
            return Answer(summary: markdown.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return Answer(title: cleanTitle(text("title")), summary: text("summary"), findings: listItems(text("findings")),
                      recommendations: text("recommendations"))
    }

    /// The first line of a `## Title` section without Markdown decoration, at most 120 characters.
    static func cleanTitle(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        var title = line.trimmingCharacters(in: .whitespaces)
        while let first = title.first, "#>*_`\"'“”«»".contains(first) { title.removeFirst() }
        while let last = title.last, "*_`\"'“”«».".contains(last) { title.removeLast() }
        title = title.trimmingCharacters(in: .whitespaces)
        return String(title.prefix(120))
    }

    static func answerHeading(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("#") else { return nil }
        let title = trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces).lowercased()
        for key in ["title", "summary", "findings", "recommendations", "sources"] where title == key || title.hasPrefix(key + " ") || title.hasPrefix(key + ":") {
            return key
        }
        return nil
    }

    /// Items of a Markdown list; lines that are not item starts continue the previous item,
    /// and a paragraph before the first item becomes an item of its own.
    static func listItems(_ markdown: String) -> [String] {
        var items: [String] = []
        for line in markdown.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            let indent = line.prefix { $0 == " " }.count
            if indent < 2, let content = itemContent(trimmed) {
                items.append(content)
            } else if items.isEmpty {
                items.append(trimmed)
            } else {
                items[items.count - 1] += "\n  " + trimmed
            }
        }
        return items
    }

    private static func itemContent(_ trimmed: String) -> String? {
        for marker in ["- ", "* ", "+ "] where trimmed.hasPrefix(marker) {
            return String(trimmed.dropFirst(marker.count))
        }
        let digits = trimmed.prefix { $0.isNumber }
        let rest = trimmed.dropFirst(digits.count)
        if !digits.isEmpty, rest.hasPrefix(". ") || rest.hasPrefix(") ") { return String(rest.dropFirst(2)) }
        return nil
    }
}
