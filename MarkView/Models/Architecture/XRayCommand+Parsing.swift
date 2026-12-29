import Foundation
import MarkViewCore

/// The loose payload of one X-Ray page message, read the ways the command parsers need it.
struct XRayPayload {
    let values: [String: Any]

    subscript(key: String) -> Any? { values[key] }

    func string(_ key: String) -> String? { values[key] as? String }
    func text(_ key: String) -> String { string(key) ?? "" }
    func flag(_ key: String) -> Bool { values[key] as? Bool == true }
    func int(_ key: String) -> Int? { values[key] as? Int }
    func trimmed(_ key: String) -> String { text(key).trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The trimmed string, or nil when it is absent or blank.
    func optionalTrimmed(_ key: String) -> String? {
        let value = trimmed(key)
        return value.isEmpty ? nil : value
    }

    /// A trimmed identifier that is present and no longer than `limit`.
    func identifier(_ key: String, limit: Int = 256) -> String? {
        optionalTrimmed(key).flatMap { $0.count <= limit ? $0 : nil }
    }

    /// A line number: an integer (or a JavaScript number) above zero.
    func lineNumber(_ key: String) -> Int? {
        let number = int(key) ?? (values[key] as? Double).map { Int($0) }
        return number.flatMap { $0 > 0 ? $0 : nil }
    }
}

extension XRayCommand {
    /// Turns the payload of one action into its command, or nil when the request lacks what it needs.
    typealias Parser = @Sendable (XRayPayload) -> XRayCommand?

    /// The command a page message stands for, or nil for an unknown action or a request missing what it needs.
    static func parse(_ action: String, payload: [String: Any]) -> XRayCommand? {
        let parser = projectParsers[action] ?? pullRequestParsers[action] ?? processParsers[action] ??
            developmentParsers[action]
        return parser.flatMap { $0(XRayPayload(values: payload)) }
    }

    /// `kind` "reset" forgets the saved grouping; a rule that lacks what its kind needs is dropped.
    private static func parseRegroup(_ p: XRayPayload) -> XRayCommand? {
        if p.text("kind") == "reset" { return .livingRegroup(nil) }
        guard let kind = LivingGroups.Rule.Kind(rawValue: p.text("kind")) else { return nil }
        let rule = LivingGroups.Rule(kind: kind, file: p.text("file"), unit: p.text("unit"), system: p.trimmed("system"),
                                     module: p.trimmed("module"), name: p.trimmed("name"))
        return rule.isComplete ? .livingRegroup(rule) : nil
    }

    /// `kind` "declare" names a type or a function and what it reaches; "remove" takes a declaration back.
    private static func parseContact(_ p: XRayPayload) -> XRayCommand? {
        let name = p.trimmed("name"), file = p.text("file")
        guard !name.isEmpty else { return nil }
        switch p.text("kind") {
        case "declare":
            guard let reaches = ContactPoints.Resource(rawValue: p.text("reaches")) else { return nil }
            return .livingContact(.declare(.init(name: name, file: file, reaches: reaches, note: p.trimmed("note"))))
        case "remove":
            return .livingContact(.remove(name: name, file: file))
        default:
            return nil
        }
    }

    /// The operations strip, files, the book, filters and the diagram.
    private static let projectParsers: [String: Parser] = [
        "operationRun": { p in p.string("id").map { .operation(.run(id: $0)) } },
        "operationOpen": { p in p.string("id").map { .operation(.open(id: $0)) } },
        "operationEdit": { p in p.string("id").map { .operation(.edit(id: $0)) } },
        "operationAdd": { _ in .operation(.add) },
        "operationAdopt": { p in p.string("id").map { .operation(.adopt(id: $0)) } },
        "operationDiscover": { _ in .operation(.discover) },
        "operationCancelDiscovery": { _ in .operation(.cancelDiscovery) },
        "operationDismissReport": { _ in .operation(.dismissReport) },
        "operationAcceptProposal": { p in p.int("index").map { .operation(.acceptProposal(index: $0)) } },
        "operationRejectProposal": { p in p.int("index").map { .operation(.rejectProposal(index: $0)) } },
        "operationAddUnknown": { p in p.int("index").map { .operation(.addUnknown(index: $0)) } },
        "openFile": { p in parseOpenFile(p) },
        "rescan": { _ in .rescan },
        "bookBuild": { _ in .bookBuild },
        "bookStop": { _ in .bookStop },
        "livingBuild": { _ in .livingBuild },
        "livingSearch": { p in p.optionalTrimmed("query").map { .livingSearch(query: $0, ask: false) } },
        "livingAsk": { p in p.optionalTrimmed("query").map { .livingSearch(query: $0, ask: true) } },
        "livingExplain": { p in p.optionalTrimmed("query").map { .livingExplain(target: $0) } },
        "livingRevisions": { _ in .livingRevisions },
        "livingCompare": { p in p.identifier("base").map { .livingCompare(base: $0, target: p.trimmed("target")) } },
        "livingScenario": { p in p.int("brick").map { .livingScenario(brick: $0) } },
        "livingSource": { p in p.int("brick").map { .livingSource(brick: $0) } },
        "livingRegroup": { p in parseRegroup(p) },
        "livingContact": { p in parseContact(p) },
        "analyze": { _ in .analyze },
        "describeBook": { p in .describeBook(path: p.string("path")) },
        "recursiveInsight": { p in .recursiveInsight(path: p.text("path")) },
        // A question about the book, answered like "I need to understand": what, why, how, origin, with sources.
        "askBook": { p in p.optionalTrimmed("question").map { .askBook(question: $0) } },
        "cancelAnalysis": { _ in .cancelAnalysis },
        "tempFilter": { p in .temporaryFilter(criterion: p.text("criterion")) },
        "filterSearch": { p in .filterSearch(filter: p.text("filter")) },
        "openURL": { p in parseGitHubLink(p) },
        "setComponent": { p in .setComponent(path: p.text("path"), component: p.text("component")) },
        "rateImportance": { p in
            .rateImportance(view: p.string("view") ?? "modules", parent: p.text("parent"), filter: p.string("filter") ?? "importance")
        },
        "createFilter": { p in .createFilter(name: p.text("name"), criterion: p.text("criterion")) },
        "deleteFilter": { p in .deleteFilter(id: p.text("id")) },
        "outlineFile": { p in
            guard let path = p.string("path"), !path.isEmpty else { return nil }
            return .outlineFile(path: path)
        },
        "saveSearchAnswer": { p in .saveSearchAnswer(filter: p.text("filter")) },
        "retryUnderstanding": { p in .retryUnderstanding(filter: p.text("filter")) },
        "openUnderstandingSource": { p in .openUnderstandingSource(filter: p.text("filter"), source: p.text("source")) },
        "explainEdge": { p in parseExplainEdge(p) },
        "describe": { p in .describe(view: p.string("view") ?? "modules", id: p.text("id")) }
    ]

    private static func parseOpenFile(_ p: XRayPayload) -> XRayCommand? {
        guard let path = p.string("path"), !path.isEmpty else { return nil }
        return .openFile(OpenFile(path: path, line: p.int("line"), endLine: p.int("endLine"), find: p.string("find"),
                                  fromSearch: p.flag("fromSearch"), fromPR: p.flag("fromPR"), explain: p.flag("explain")))
    }

    /// Only GitHub links, opened in the browser.
    private static func parseGitHubLink(_ p: XRayPayload) -> XRayCommand? {
        guard let link = URL(string: p.text("url")), link.scheme == "https", link.host == "github.com" else { return nil }
        return .openURL(link)
    }

    private static func parseExplainEdge(_ p: XRayPayload) -> XRayCommand? {
        guard let source = p.string("source"), let target = p.string("target") else { return nil }
        return .explainEdge(view: p.string("view") ?? "modules", source: source, target: target,
                            kind: p.string("kind") ?? "uses", label: p.string("label"), again: p.flag("again"))
    }
}
