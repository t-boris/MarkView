import Foundation

/// One traced scenario of the Code view. Fields after `createdAt` are additive:
/// a sequence saved before they existed decodes as a manual trace without cited
/// paths, whose staleness falls back to the root signature.
struct CodeSequence: Codable {
    /// Code-view node id the trace started from ("code:" for the whole project).
    var scope: String
    /// Root signature of the Modules view when the trace was made.
    var signature: String
    var diagram: DiagramSpec
    var createdAt: Date
    /// Traced by the automatic run. Manual traces (`false`) are never discarded by an
    /// automatic refresh (DEC-002).
    var auto: Bool = false
    /// Project-relative paths the diagram cites as participant sources and message
    /// evidence, sorted and unique.
    var citedPaths: [String] = []
    /// File signature of each cited path when the trace was made, for the paths the
    /// Modules view knew. A sequence is stale only when one of these changed.
    var citedSignatures: [String: String] = [:]

    private enum CodingKeys: String, CodingKey {
        case scope, signature, diagram, createdAt, auto, citedPaths, citedSignatures
    }

    /// A manual trace that records no citations.
    init(scope: String, signature: String, diagram: DiagramSpec, createdAt: Date) {
        self.scope = scope
        self.signature = signature
        self.diagram = diagram
        self.createdAt = createdAt
    }

    /// A trace of `diagram` with its citations and their signatures taken from `modules`.
    init(scope: String, diagram: DiagramSpec, modules: ArchView, auto: Bool, createdAt: Date = Date()) {
        let signatures = Dictionary(modules.nodes.filter { $0.kind == "file" }.compactMap { node in
            node.path.flatMap { path in node.signature.map { (path, $0) } }
        }, uniquingKeysWith: { a, _ in a })
        let cited = Self.citedPaths(of: diagram)
        self.init(scope: scope, signature: modules.nodes.first { $0.id == "m:" }?.signature ?? "",
                  diagram: diagram, createdAt: createdAt)
        self.auto = auto
        citedPaths = cited
        citedSignatures = Dictionary(cited.compactMap { path in signatures[path].map { (path, $0) } },
                                     uniquingKeysWith: { a, _ in a })
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        scope = try container.decode(String.self, forKey: .scope)
        signature = try container.decode(String.self, forKey: .signature)
        diagram = try container.decode(DiagramSpec.self, forKey: .diagram)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        auto = try container.decodeIfPresent(Bool.self, forKey: .auto) ?? false
        citedPaths = try container.decodeIfPresent([String].self, forKey: .citedPaths) ?? []
        citedSignatures = try container.decodeIfPresent([String: String].self, forKey: .citedSignatures) ?? [:]
    }

    /// The paths a diagram cites ("path" or "path:line"), sorted and unique.
    static func citedPaths(of diagram: DiagramSpec) -> [String] {
        func path(_ citation: String?) -> String? {
            guard let citation, !citation.isEmpty else { return nil }
            if let colon = citation.lastIndex(of: ":"), Int(citation[citation.index(after: colon)...]) != nil {
                let path = String(citation[..<colon])
                return path.isEmpty ? nil : path
            }
            return citation
        }
        return Set(diagram.nodes.compactMap { path($0.source) } + diagram.edges.compactMap { path($0.evidence) }).sorted()
    }

    /// Stale when a cited file changed, appeared in or vanished from `modules` since the
    /// trace; other changes in the project do not matter. A sequence without cited
    /// paths (saved before they were recorded) compares the root signature instead.
    func isStale(modules: ArchView) -> Bool {
        guard !citedPaths.isEmpty else {
            return modules.nodes.first { $0.id == "m:" }?.signature != signature
        }
        let current = Dictionary(modules.nodes.filter { $0.kind == "file" }.compactMap { node in
            node.path.flatMap { path in node.signature.map { (path, $0) } }
        }, uniquingKeysWith: { a, _ in a })
        return citedPaths.contains { current[$0] != citedSignatures[$0] }
    }
}
