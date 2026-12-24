import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// A work of the app that asks the assistant in the background: one `AIOperation`, repairs included. Its questions, progress notes and
/// end are shown under its name.
struct AssistantWork: Sendable {
    let id = UUID()
    let name: String
    let project: URL?

    init(label: String, project: URL?) {
        name = Self.name(of: label)
        self.project = project
    }

    var asker: AssistantAsker {
        AssistantAsker(id: id, kind: .background, name: name, project: AssistantQuestions.key(of: project))
    }

    /// The names of the call-log labels (before the first ":"), as the person knows the work.
    private static let names = [
        "xray": "X-Ray", "xray-book": "X-Ray book", "xray-describe": "X-Ray description", "xray-finding": "X-Ray finding",
        "xray-pr-question": "Pull request question", "code-architecture": "X-Ray code analysis", "code-sequence": "X-Ray trace",
        "code-question": "Code question", "importance": "File importance", "change-review": "Change review", "explain-file": "Explain file",
        "process-discovery": "Process discovery", "process-graph": "Process diagram", "process-translation": "Process translation",
        "search-terms": "Search", "translate-chunk": "Translation", "insight-skeleton": "Insight", "insight-classify": "Insight",
        "audit": "Audit plan", "qa-generate": "QA scenarios", "qa-discuss": "QA discussion", "qa-summary": "QA discussion",
        "qa-review": "QA review", "qa-step": "QA run", "cockpit-plan": "Cockpit plan", "cockpit-supervisor": "Cockpit supervisor",
        "cockpit-conversation": "Cockpit supervisor", "ui-studio": "UI Studio", "pdf-book": "Book PDF", "discussion": "Discussion",
        "github-explain-failure": "Failed run explanation", "deployments": "Deployments", "deployments-ask": "Deployments",
        "xray-link": "X-Ray link", "xray-pr-review": "Pull request review", "xray-search": "X-Ray search", "codemap": "Code map",
        "intake": "New feature", "explore": "Feature questions", "map-report": "Research report", "map-translate": "Map translation",
        "map-draw": "Map drawing", "map-report-diagram": "Research diagram", "custom-filters": "Filters", "selection-action": "Selection",
        "understand": "Explanation", "understand-scope": "Explanation", "project-operations": "Project operations",
    ]

    /// A label like "qa-generate:login" read as a name; one without an entry is read as words.
    static func name(of label: String) -> String {
        if let head = label.split(separator: ":").first.map(String.init) {
            if let name = names[head] { return name }
            // "Audit: check findings" names itself.
            if label.contains(": ") { return head }
            let words = head.replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces)
            if !words.isEmpty { return words.prefix(1).uppercased() + words.dropFirst() }
        }
        return "Assistant"
    }
}
