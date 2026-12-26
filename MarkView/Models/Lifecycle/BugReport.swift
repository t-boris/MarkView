import Foundation

/// A bug report in docs/bugs/ (made by "New Bug", or written by hand).
struct BugReport: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    var key: String
    var title: String
    var status: String
    var severity: String
    var issueNumbers: [Int]
    /// Questions the AI asked to investigate the bug (front matter `questions`).
    var questions: [BugQuestion] = []
    /// Front matter `updated` and `created`, as written; with `modified`, the Issues list's date.
    var updated = ""
    var created = ""
    var modified: Date?
    /// The report has a `status` (`status` reads "open" without one).
    var hasStatus = true
    /// Front matter `feature:` when the report names the feature it belongs to; usually empty.
    var feature = ""
    var discussion = ""
    /// The "Validity check" section: the latest check of the report against main (BugValidity).
    var validity = ""
    var readyToFix = false
    /// Front matter `duplicate_of`: the bug this one repeats.
    var duplicateOf = ""
    /// Front matter `regression_of`: the feature or bug whose completed work this report says came back (issue lifecycle, DEC-009).
    var regressionOf = ""

    var openQuestions: [BugQuestion] { questions.filter { $0.status == "open" } }
    var answeredQuestions: [BugQuestion] { questions.filter { $0.status != "open" } }

    /// Sections whose text may carry explicit issue links for this report: excludes auto-generated Validity check records (BUG-173).
    static func linkableTexts(in sections: [(heading: String, text: String)]) -> [String] {
        sections.filter { $0.heading.caseInsensitiveCompare(BugValidity.sectionName) != .orderedSame }.map(\.text)
    }

    static func load(_ url: URL) -> BugReport? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let (front, body) = FrontMatter.split(text)
        let sections = BugReportLayout.sections(body)
        let heading = body.components(separatedBy: "\n").first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)) }
        let name = url.deletingPathExtension().lastPathComponent
        return BugReport(url: url, key: front.string("id").isEmpty ? String(name.prefix(7)) : front.string("id"),
                         title: front.string("title").isEmpty ? (heading ?? name) : front.string("title"),
                         status: front.string("status").isEmpty ? "open" : front.string("status"),
                         severity: front.string("severity"),
                         issueNumbers: Feature.issueReferences(in: linkableTexts(in: sections), front: front),
                         questions: (front["questions"]?.list ?? []).compactMap(BugQuestion.init),
                         updated: front.string("updated"), created: front.string("created"),
                         modified: fileModificationDate(url), hasStatus: !front.string("status").isEmpty,
                         feature: front.string("feature"),
                         discussion: sections.first { $0.heading == "Discussion" }?.text ?? "",
                         validity: sections.first { $0.heading == BugValidity.sectionName }?.text ?? "",
                         readyToFix: front.string("ready_to_fix") == "true", duplicateOf: front.string("duplicate_of"),
                         regressionOf: front.string("regression_of"))
    }
}

/// Modification time of a file; nil when it cannot be read.
func fileModificationDate(_ url: URL) -> Date? {
    (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
}

extension BugReport {
    var issueFacts: IssueFacts {
        IssueFacts(kind: .bug, id: key, title: title, status: hasStatus ? status : "", priority: severity,
                   updated: updated, created: created, modified: modified)
    }

    /// The facts with the role the project's workflow gives the status; a bug without a status is open.
    func issueFacts(in workflow: ProjectWorkflow) -> IssueFacts {
        var facts = issueFacts
        facts.role = hasStatus ? workflow.role(.bug, IssueStatus.normalize(status)) : .notStarted
        return facts
    }
}

/// A question about a bug, kept in its report's front matter: what is missing to reproduce it
/// or to locate the cause. `status`: open, answered or skipped (the user does not know).
struct BugQuestion: Identifiable, Hashable {
    struct Option: Hashable { var label: String; var text: String }

    var id: String
    var text: String
    var why: String
    var options: [Option]
    var status: String = "open"
    var answer: String = ""

    var yaml: YAMLValue {
        var entries: [(key: String, value: YAMLValue)] = [("id", .string(id)), ("text", .string(text)), ("why", .string(why))]
        if !options.isEmpty {
            entries.append(("options", .list(options.map { .map([("label", .string($0.label)), ("text", .string($0.text))]) })))
        }
        entries.append(("status", .string(status)))
        if !answer.isEmpty { entries.append(("answer", .string(answer))) }
        return .map(entries)
    }
}

extension BugQuestion {
    init?(_ value: YAMLValue) {
        guard let id = value["id"]?.string, !id.isEmpty else { return nil }
        self.init(id: id, text: value["text"]?.string ?? "", why: value["why"]?.string ?? "",
                  options: (value["options"]?.list ?? []).map { Option(label: $0["label"]?.string ?? "", text: $0["text"]?.string ?? "") },
                  status: value["status"]?.string ?? "open", answer: value["answer"]?.string ?? "")
    }
}
