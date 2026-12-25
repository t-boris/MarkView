import Foundation

/// Observations about individual declarations. Neither a file name nor a sibling file provides evidence.
public extension SourceIndexSnapshot {
    func technicalRole(in path: String) -> String? {
        guard let file = files[path] else { return nil }
        return SourceIndexLayers.classify([path], files: [path: file], imports: links.imports)?.name
    }

    /// A file revision for consumers that cache summaries of declaration bodies.
    func revision(of path: String) -> String? { versions[path] }

    func matches(_ path: String, in other: SourceIndexSnapshot) -> Bool {
        versions[path] != nil && versions[path] == other.versions[path]
    }

    /// Group action names across implementation boundaries. Keep the verb in the leaf
    /// and use the explicit object of the action as its provisional subject.
    static func action(_ symbol: StaticSymbol) -> (subject: String, operation: String)? {
        guard symbol.kind == .function || symbol.kind == .method else { return nil }
        let words = OrganismTextScan.identifierTokens(symbol.name)
        guard let verb = words.first, verbs.contains(verb) else { return nil }
        var object = Array(words.dropFirst())
        if object.isEmpty, let owner = symbol.container {
            object = OrganismTextScan.identifierTokens(owner)
            if let last = object.last, suffixes.contains(last) { object.removeLast() }
        }
        guard let first = object.first, first.count > 1, !generic.contains(first) else { return nil }
        let noun = object.joined(separator: " ")
        return (first.capitalized, verb.capitalized + " " + noun)
    }

    private static let verbs: Set<String> = [
        "add", "apply", "approve", "archive", "book", "build", "calculate", "cancel", "capture", "change",
        "check", "close", "compare", "compute", "connect", "create", "delete", "deploy", "discover", "edit",
        "evaluate", "execute", "export", "fetch", "generate", "import", "load", "manage", "modify", "open",
        "parse", "place", "process", "publish", "receive", "record", "refresh", "register", "remove", "render",
        "replay", "request", "resolve", "restore", "run", "save", "scan", "search", "select", "send", "show",
        "simulate", "start", "stop", "submit", "sync", "trace", "track", "update", "validate", "verify"
    ]
    private static let suffixes: Set<String> = ["controller", "handler", "manager", "repository", "service", "store", "view"]
    private static let generic: Set<String> = ["all", "and", "by", "data", "for", "from", "if", "in", "it", "new", "on", "the", "to", "with"]
}
