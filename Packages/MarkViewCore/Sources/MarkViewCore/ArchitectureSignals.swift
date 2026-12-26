import Foundation

/// Observations about individual declarations. Neither a file name nor a sibling file provides evidence.
public extension SourceIndexSnapshot {
    func isTest(_ path: String) -> Bool { files[path]?.isTest == true }

    /// In this order: the frameworks the file imports or its program entry, what its lines touch, and for code that
    /// touches nothing outside itself, the rules it computes. Nil when the code shows none of these.
    func technicalRole(in path: String) -> String? {
        guard let file = files[path] else { return nil }
        if let role = SourceIndexLayers.classify([path], files: [path: file], imports: links.imports)?.name { return role }
        if let role = file.layerRole { return role }
        return Self.statesRules(file) ? "domain" : nil
    }

    /// Code with no screen, storage, network or process in it that decides or transforms something, or declares
    /// the values such code works on.
    private static func statesRules(_ file: IndexedSourceFile) -> Bool {
        file.symbols.contains { symbol in
            guard symbol.kind == .function || symbol.kind == .method,
                  let verb = OrganismTextScan.identifierTokens(symbol.name).first else { return false }
            return rules.contains(verb)
        }
    }

    private static let rules: Set<String> = [
        "apply", "build", "calculate", "can", "check", "classify", "compare", "compute", "decide", "detect", "evaluate",
        "filter", "match", "measure", "merge", "normalize", "parse", "plan", "rank", "rejection", "resolve", "score",
        "should", "simulate", "sort", "validate", "verify"
    ]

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
    private static let generic: Set<String> = [
        "aborted", "active", "add", "added", "adding", "after", "again", "all", "already", "and", "any", "are",
        "been", "before", "being", "between", "both", "by", "can", "changed", "current", "data", "default",
        "did", "done", "each", "else", "empty", "enabled", "end", "failed", "false", "first", "for", "from",
        "get", "has", "have", "here", "if", "in", "into", "is", "it", "its", "just", "last", "left", "may",
        "more", "most", "new", "next", "none", "not", "now", "off", "old", "on", "once", "one", "only", "or",
        "other", "out", "over", "own", "pending", "previous", "ready", "recent", "same", "set", "should",
        "since", "some", "still", "such", "than", "that", "the", "their", "them", "then", "there", "these",
        "they", "this", "through", "to", "true", "two", "under", "until", "used", "using", "valid", "value",
        "values", "via", "was", "were", "what", "when", "where", "which", "while", "who", "will", "with",
        "without", "yet"
    ]
}
