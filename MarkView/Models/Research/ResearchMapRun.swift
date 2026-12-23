import Foundation

/// One AI run over a map: parses the agent's stream line by line and applies the nodes that pass the
/// guards. A value of this type belongs to one run.
struct ResearchMapRun {
    enum Mode: Equatable {
        case research
        /// Expand topic: add children under the node with this id.
        case develop(node: String)
        case continuation
        /// Expand description: rewrite and extend the description of this node (REQ-006).
        case describe(node: String)
        /// Correct: rewrite this node after what the person said is wrong.
        case correct(node: String)
        /// Research: add findings to this node.
        case investigate(node: String)

        /// The one node an action on a single node may change; nil for the runs that add nodes.
        var singleNode: String? {
            switch self {
            case .describe(let node), .correct(let node), .investigate(let node): return node
            case .research, .develop, .continuation: return nil
            }
        }
    }

    struct Limits: Equatable {
        /// New nodes in total.
        var nodes: Int
        /// Levels below the root (research, continuation) or below the developed node.
        var depth: Int
        /// Children under one node.
        var children: Int
    }

    static func limits(for mode: Mode) -> Limits {
        switch mode {
        case .research: return Limits(nodes: 60, depth: 3, children: 12)
        case .develop: return Limits(nodes: 24, depth: 2, children: 12)
        case .continuation: return Limits(nodes: 40, depth: 3, children: 12)
        case .describe, .correct, .investigate: return Limits(nodes: 0, depth: 0, children: 0)
        }
    }

    enum Event: Equatable {
        case root(Draft)
        case node(ref: String, parent: String, draft: Draft)
        /// A change to the one node of a single-node run; a key the agent left out is nil.
        case update(Patch)
    }

    /// What an `UPDATE` line says about the node.
    struct Patch: Equatable {
        var title: String?
        var description: String?
        var evidence: [Evidence]?
    }

    /// A parsed node, before the guards.
    struct Draft: Equatable {
        var title: String
        var description: String
        var tags: [String]
        var evidence: [Evidence]
        /// Only when the order of siblings matters (a badge before the title).
        var number: Int? = nil
    }

    struct Evidence: Equatable {
        var label: ResearchMap.Label
        var text: String
        var source: String
    }

    let mode: Mode
    let limits: Limits
    /// Lines that started like a node but could not be read.
    private(set) var malformedLines = 0
    /// Nodes added to the map by this run.
    var added = 0
    /// Nodes the guards refused (unknown parent, too deep, too many, repeated) and updates that changed nothing.
    var refused = 0
    /// Single-node runs: 1 once the node was changed.
    var updated = 0
    private var buffer = ""
    var refs: [String: String] = [:]

    init(mode: Mode) {
        self.mode = mode
        self.limits = Self.limits(for: mode)
    }

    // MARK: Parsing

    /// Text the agent streamed; returns the node lines completed by it.
    mutating func feed(_ text: String) -> [Event] {
        buffer += text
        var events: [Event] = []
        while let newline = buffer.firstIndex(of: "\n") {
            let line = String(buffer[..<newline])
            buffer = String(buffer[buffer.index(after: newline)...])
            if let event = parse(line) { events.append(event) }
        }
        // A runaway line without a break is not a node line.
        if buffer.count > 60_000 { buffer = "" }
        return events
    }

    /// The last line, when the stream ended without a final newline.
    mutating func finish() -> [Event] {
        let rest = buffer
        buffer = ""
        return parse(rest).map { [$0] } ?? []
    }

    private mutating func parse(_ raw: String) -> Event? {
        var line = raw.trimmingCharacters(in: .whitespaces)
        for prefix in ["- ", "* ", "> ", "`", "**"] where line.hasPrefix(prefix) { line.removeFirst(prefix.count) }
        while line.hasSuffix("`") { line.removeLast() }
        if line.hasPrefix("UPDATE ") { return parseUpdate(String(line.dropFirst(7))) }
        let isRoot = line.hasPrefix("ROOT ")
        guard isRoot || line.hasPrefix("NODE ") else { return nil }
        let json = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard json.hasPrefix("{"), let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let title = (object["title"] as? String).map({ ResearchMap.clean(title: $0) }), !title.isEmpty else {
            malformedLines += 1
            return nil
        }
        let draft = Draft(title: title,
                          description: String(((object["description"] as? String) ?? "").prefix(4000)),
                          tags: Self.tags(object["tags"]),
                          evidence: Self.evidence(object["evidence"]),
                          number: Self.number(object["number"]))
        if isRoot { return .root(draft) }
        let ref = Self.text(object["ref"])
        let parent = Self.text(object["parent"])
        return .node(ref: ref, parent: parent, draft: draft)
    }

    /// An UPDATE line counts only in a single-node run; elsewhere it is not a node line.
    private mutating func parseUpdate(_ raw: String) -> Event? {
        guard mode.singleNode != nil else { return nil }
        let json = raw.trimmingCharacters(in: .whitespaces)
        guard json.hasPrefix("{"), let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            malformedLines += 1
            return nil
        }
        var patch = Patch()
        if let title = object["title"] as? String { patch.title = title }
        if let description = object["description"] as? String { patch.description = String(description.prefix(8000)) }
        if object["evidence"] is [[String: Any]] { patch.evidence = Self.evidence(object["evidence"]) }
        guard patch.title != nil || patch.description != nil || patch.evidence != nil else {
            malformedLines += 1
            return nil
        }
        return .update(patch)
    }

    private static func text(_ value: Any?) -> String {
        if let s = value as? String { return s.trimmingCharacters(in: .whitespaces) }
        if let n = value as? NSNumber { return n.stringValue }
        return ""
    }

    /// A badge number: an integer (or a whole number written as text) within the map's limit; anything else is ignored.
    private static func number(_ value: Any?) -> Int? {
        let parsed: Int?
        if let integer = value as? Int { parsed = integer } else if let text = value as? String { parsed = Int(text.trimmingCharacters(in: .whitespaces)) } else { parsed = nil }
        return parsed.flatMap { ResearchMap.isNumber($0) ? $0 : nil }
    }

    private static func tags(_ value: Any?) -> [String] {
        let items = (value as? [String]) ?? (value as? String)?.components(separatedBy: ",") ?? []
        return items.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func evidence(_ value: Any?) -> [Evidence] {
        guard let items = value as? [[String: Any]] else { return [] }
        return items.prefix(8).compactMap { item in
            let text = String((item["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
            guard !text.isEmpty else { return nil }
            let name = (item["label"] as? String ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            let label = ResearchMap.Label.allCases.first { $0.rawValue.lowercased() == name } ?? .aiInference
            return Evidence(label: label, text: text, source: (item["source"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
