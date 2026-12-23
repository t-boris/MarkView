import Foundation

// Feature workspaces: a feature is a folder `docs/features/<slug>/` of Markdown files — an
// overview plus one file per requirement, question, decision, finding, research note and
// source. Front matter holds the structure (ids, statuses, links); the body stays prose.
// Everything the app shows is read back from these files.

/// The kinds of objects a feature holds, each in its own folder with its own id prefix.
enum FeatureObjectKind: String, CaseIterable, Codable, Sendable {
    case requirement, question, decision, finding, research, source

    var prefix: String {
        switch self {
        case .requirement: return "REQ"
        case .question: return "Q"
        case .decision: return "DEC"
        case .finding: return "F"
        case .research: return "R"
        case .source: return "SRC"
        }
    }

    var folder: String {
        switch self {
        case .requirement: return "requirements"
        case .question: return "questions"
        case .decision: return "decisions"
        case .finding: return "findings"
        case .research: return "research"
        case .source: return "references"
        }
    }

    var title: String {
        switch self {
        case .requirement: return "Requirements"
        case .question: return "Questions"
        case .decision: return "Decisions"
        case .finding: return "Findings"
        case .research: return "Research"
        case .source: return "References"
        }
    }

    var icon: String {
        switch self {
        case .requirement: return "checklist"
        case .question: return "questionmark.bubble"
        case .decision: return "signpost.right"
        case .finding: return "exclamationmark.triangle"
        case .research: return "books.vertical"
        case .source: return "paperclip"
        }
    }

    /// Kind of an id like "REQ-014".
    static func of(id: String) -> FeatureObjectKind? {
        let prefix = id.split(separator: "-").first.map(String.init) ?? ""
        return allCases.first { $0.prefix == prefix }
    }
}

/// One object file (REQ, Q, DEC, F, R, SRC).
struct FeatureObject: Identifiable, Hashable, Sendable {
    let kind: FeatureObjectKind
    let id: String
    var url: URL
    var front: FrontMatter
    var body: String

    static func == (a: FeatureObject, b: FeatureObject) -> Bool { a.url == b.url && a.front == b.front && a.body == b.body }
    func hash(into hasher: inout Hasher) { hasher.combine(url) }

    var title: String {
        let t = front.string("title")
        if !t.isEmpty { return t }
        for line in body.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            return trimmed.hasPrefix("#") ? trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces) : String(trimmed.prefix(120))
        }
        return id
    }

    var status: String { front.string("status") }

    /// Ids this object links to, with the relation (front matter keys).
    var links: [(relation: String, target: String)] {
        let keys = ["depends_on", "decisions", "sources", "blocking", "resolved_by", "produces", "requirements",
                    "questions", "related", "supersedes", "refs"]
        var out: [(String, String)] = []
        for key in keys { for target in front.strings(key) { out.append((key, target)) } }
        return out
    }

    /// The body of a requirement file: its statement and its criteria, none of them done yet. `acceptanceCriteria(in:)` reads it back.
    static func requirementBody(statement: String, criteria: [String]) -> String {
        "## Statement\n\n\(statement)\n\n## Acceptance Criteria\n\n" + criteria.map { "- [ ] \($0)" }.joined(separator: "\n") + "\n"
    }

    /// `- [ ]` / `- [x]` lines under "## Acceptance Criteria".
    var acceptanceCriteria: [(text: String, done: Bool)] { Self.acceptanceCriteria(in: body) }

    static func acceptanceCriteria(in body: String) -> [(text: String, done: Bool)] {
        var inSection = false
        var items: [(String, Bool)] = []
        for line in body.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                inSection = trimmed.lowercased().contains("acceptance criteria")
                continue
            }
            guard inSection, trimmed.hasPrefix("- ") else { continue }
            let rest = trimmed.dropFirst(2)
            if rest.hasPrefix("[x]") || rest.hasPrefix("[X]") { items.append((rest.dropFirst(3).trimmingCharacters(in: .whitespaces), true)) }
            else if rest.hasPrefix("[ ]") { items.append((rest.dropFirst(3).trimmingCharacters(in: .whitespaces), false)) }
            else { items.append((String(rest), false)) }
        }
        return items
    }

    /// A body section's text ("## Decision" → its paragraphs).
    func section(_ name: String) -> String {
        var inSection = false
        var lines: [String] = []
        for line in body.components(separatedBy: "\n") {
            if line.hasPrefix("## ") {
                if inSection { break }
                inSection = line.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased() == name.lowercased()
                continue
            }
            if inSection { lines.append(line) }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Is this question blocking something (a requirement, or the feature itself)?
    var isBlocking: Bool {
        kind == .question && (!front.strings("blocking").isEmpty || front.string("priority") == "blocking")
    }

    var isClosed: Bool {
        switch kind {
        case .question: return status == "answered" || status == "deferred"
        case .finding: return ["resolved", "accepted-risk", "dismissed"].contains(status)
        case .decision: return status != "proposed"
        case .requirement: return ["approved", "implemented", "rejected", "superseded"].contains(status)
        default: return false
        }
    }

    /// How a closed finding was settled: its resolution, or why it was dismissed or accepted as a
    /// risk. The review reads it so that a settled problem is not reported again (BUG-023).
    var settlement: String {
        guard kind == .finding, isClosed else { return "" }
        switch status {
        case "dismissed": return "dismissed: " + front.string("dismissed_reason")
        case "accepted-risk": return "risk accepted"
        default: return section("Resolution")
        }
    }

    func text() -> String { front.join(body: body) }

    /// `body` with the text of section `## name` replaced by `text` (heading kept, other sections
    /// untouched); the section is appended when the body has none.
    static func replacingSection(_ name: String, in body: String, with text: String) -> String {
        var lines = body.components(separatedBy: "\n")
        let isHeading = { (line: String) in line.hasPrefix("## ") }
        let content = ["", text.trimmingCharacters(in: .whitespacesAndNewlines), ""]
        guard let start = lines.firstIndex(where: {
            isHeading($0) && $0.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased() == name.lowercased()
        }) else {
            let trimmed = body.trimmingCharacters(in: .newlines)
            return (trimmed.isEmpty ? "" : trimmed + "\n\n") + "## \(name)\n" + content.joined(separator: "\n")
        }
        let end = lines[(start + 1)...].firstIndex(where: isHeading) ?? lines.endIndex
        lines.replaceSubrange((start + 1)..<end, with: content)
        return lines.joined(separator: "\n")
    }

    /// `text` with each edit's `find` replaced by its `replace`. An edit whose `find` is empty, missing
    /// or not unique in the text is skipped, so an inexact edit never touches the wrong passage.
    /// Returns the text and how many edits were made.
    static func applyingEdits(_ edits: [(find: String, replace: String)], to text: String) -> (text: String, applied: Int) {
        var out = text
        var applied = 0
        for edit in edits where !edit.find.isEmpty {
            guard let range = out.range(of: edit.find),
                  out.range(of: edit.find, range: range.upperBound..<out.endIndex) == nil else { continue }
            out.replaceSubrange(range, with: edit.replace)
            applied += 1
        }
        return (out, applied)
    }

    static func load(kind: FeatureObjectKind, url: URL) -> FeatureObject? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let (front, body) = FrontMatter.split(text)
        let id = front.string("id").isEmpty ? url.deletingPathExtension().lastPathComponent : front.string("id")
        return FeatureObject(kind: kind, id: id, url: url, front: front, body: body)
    }
}

/// One proposed implementation issue (implementation/plan.md).
struct PlannedIssue: Identifiable, Hashable {
    var id: String            // I-1, I-2…
    var title: String
    var summary: String
    var requirements: [String]
    var decisions: [String]
    /// GitHub issue number once created.
    var github: Int?

    var yaml: YAMLValue {
        var entries: [(key: String, value: YAMLValue)] = [("id", .string(id)), ("title", .string(title)),
                                                          ("summary", .string(summary)),
                                                          ("requirements", .list(requirements.map { .string($0) })),
                                                          ("decisions", .list(decisions.map { .string($0) }))]
        if let github { entries.append(("github", .string(String(github)))) }
        return .map(entries)
    }
}

extension PlannedIssue {
    init(_ value: YAMLValue) {
        id = value["id"]?.string ?? UUID().uuidString.prefix(4).description
        title = value["title"]?.string ?? ""
        summary = value["summary"]?.string ?? ""
        requirements = value["requirements"]?.strings ?? []
        decisions = value["decisions"]?.strings ?? []
        github = value["github"]?.string.flatMap(Int.init)
    }
}

/// "WhatsApp Communication Mirroring" → "whatsapp-communication-mirroring"
func featureSlug(_ title: String) -> String {
    let base = title.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
    return String(base).split(separator: "-").prefix(8).joined(separator: "-")
}

/// What "Clean up…" can remove from a feature.
enum FeatureCleanup: String, CaseIterable, Identifiable {
    case requirements, questions, findings, decisions
    var id: String { rawValue }

    var title: String {
        switch self {
        case .requirements: return "Outdated requirements"
        case .questions: return "Answered questions"
        case .findings: return "Closed findings"
        case .decisions: return "Cancelled decisions"
        }
    }

    var detail: String {
        switch self {
        case .requirements: return "Merged in a consolidation (superseded) or rejected"
        case .questions: return "Answered, the answer kept in its decision"
        case .findings: return "Resolved or dismissed, or about requirements that are gone"
        case .decisions: return "Rejected, superseded, or marked outdated"
        }
    }
}
