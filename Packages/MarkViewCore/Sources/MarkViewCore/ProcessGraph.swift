import Foundation

/// One traced process of the project: blocks and the transitions between them, each backed by source ranges.
/// The stored JSON is flat; the grouped initializer arguments exist only in code.
public struct ProcessGraph: Codable, Equatable, Sendable {
    /// A line range of a project file that backs a block or a transition.
    public struct Source: Codable, Hashable, Sendable {
        public var path: String
        public var line: Int
        public var endLine: Int
        public var note: String?

        /// `line` and `endLine` are 1-based and inclusive.
        public init(path: String, line: Int, endLine: Int, note: String? = nil) {
            self.path = path
            self.line = line
            self.endLine = endLine
            self.note = note
        }

        public var isProjectRelative: Bool {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            return !path.isEmpty && path.count <= 1000 && !path.hasPrefix("/") && !path.contains("\\")
                && !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
        }
    }

    /// A block of the process; `parent` puts it inside a group block.
    public struct Node: Codable, Equatable, Sendable {
        /// The role a block plays in the flow, which decides how it is drawn and checked.
        public enum Kind: String, Codable, CaseIterable, Sendable {
            case entry, action, decision, fork, join, exit, group, external
        }

        public var id: String
        public var parent: String?
        public var kind: Kind
        public var title: String
        public var symbol: String
        public var explanation: String
        public var input: String
        public var output: String
        public var sources: [Source]

        /// What a block says about itself to the reader: its name, what it does and what passes through it.
        public struct Details: Sendable {
            let title: String
            let symbol: String
            let explanation: String
            let input: String
            let output: String

            /// `symbol` names the code declaration the block stands for, when there is one.
            public init(title: String, symbol: String = "", explanation: String, input: String, output: String) {
                self.title = title
                self.symbol = symbol
                self.explanation = explanation
                self.input = input
                self.output = output
            }
        }

        /// A block as a trace or a test builds it; a decoded graph fills the same stored properties from JSON.
        public init(id: String, parent: String? = nil, kind: Kind = .action, details: Details, sources: [Source]) {
            self.id = id
            self.parent = parent
            self.kind = kind
            self.title = details.title
            self.symbol = details.symbol
            self.explanation = details.explanation
            self.input = details.input
            self.output = details.output
            self.sources = sources
        }
    }

    /// A transition from one block to another, labelled with its condition or handoff.
    public struct Edge: Codable, Equatable, Sendable {
        /// How control passes; only `return` may close a cycle.
        public enum Kind: String, Codable, CaseIterable, Sendable {
            case next, branch, parallel, `return`, error
        }

        public var id: String
        public var from: String
        public var to: String
        public var kind: Kind
        public var label: String
        public var sources: [Source]

        /// The ids of the two blocks a transition joins.
        public struct Ends: Sendable {
            let from: String
            let to: String

            /// Control leaves `from` and arrives at `to`.
            public init(from: String, to: String) {
                self.from = from
                self.to = to
            }
        }

        /// A transition as a trace or a test builds it.
        public init(id: String, ends: Ends, kind: Kind = .next, label: String, sources: [Source]) {
            self.id = id
            self.from = ends.from
            self.to = ends.to
            self.kind = kind
            self.label = label
            self.sources = sources
        }
    }

    /// One drill-down level: its blocks, the transitions lifted onto them, and the ones that leave the level.
    public struct Level: Codable, Equatable, Sendable {
        public var nodes: [Node]
        public var edges: [Edge]
        public var boundary: [Edge]
    }

    /// Every rule a graph broke, so that all of them can be reported at once.
    public struct ValidationError: LocalizedError, Equatable {
        public let problems: [String]
        public var errorDescription: String? { problems.prefix(20).joined(separator: "; ") }
    }

    public static let maxNodes = 400
    public static let maxEdges = 1200
    public static let maxSiblings = 24
    public static let maxDepth = 8

    public var version: Int
    public var title: String
    public var question: String
    public var takeaway: String
    public var omitted: String
    public var nodes: [Node]
    public var edges: [Edge]

    /// The prose that introduces a process as a whole.
    public struct Summary: Sendable {
        let title: String
        let question: String
        let takeaway: String
        let omitted: String

        /// `omitted` says what the trace deliberately leaves out.
        public init(title: String, question: String, takeaway: String, omitted: String = "") {
            self.title = title
            self.question = question
            self.takeaway = takeaway
            self.omitted = omitted
        }
    }

    /// A graph as built in code; `validate(lineCounts:)` checks it afterwards.
    public init(summary: Summary, nodes: [Node], edges: [Edge], version: Int = 1) {
        self.version = version
        self.title = summary.title
        self.question = summary.question
        self.takeaway = summary.takeaway
        self.omitted = summary.omitted
        self.nodes = nodes
        self.edges = edges
    }

    public var sources: [Source] {
        Array(Set(nodes.flatMap(\.sources) + edges.flatMap(\.sources))).sorted {
            ($0.path, $0.line, $0.endLine) < ($1.path, $1.line, $1.endLine)
        }
    }

    /// The blocks and transitions visible inside `parent`, or at the top level when it is nil.
    public func level(parent: String? = nil) -> Level {
        let byID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let visible = nodes.filter { $0.parent == parent }
        func representative(_ id: String) -> String? {
            var cursor = byID[id]
            var seen = Set<String>()
            while let node = cursor, seen.insert(node.id).inserted {
                if node.parent == parent { return node.id }
                cursor = node.parent.flatMap { byID[$0] }
            }
            return nil
        }
        var projected: [Edge] = []
        var boundary: [Edge] = []
        for edge in edges {
            let from = representative(edge.from), to = representative(edge.to)
            if let from, let to {
                guard from != to || (edge.from == edge.to && edge.from == from) else { continue }
                var lifted = edge
                lifted.from = from
                lifted.to = to
                projected.append(lifted)
            } else if from != nil || to != nil {
                boundary.append(edge)
            }
        }
        return Level(nodes: visible, edges: projected, boundary: boundary)
    }
}

/// A saved trace together with the state of the sources it was read from.
public struct ProcessScenario: Codable, Equatable, Sendable {
    public var id: String
    public var graph: ProcessGraph
    public var createdAt: Date
    public var signatures: [String: String]
    public var sourceHashes: [String: String]
    public var scope: String?
    public var scopeSignature: String?
    public var language: String?
    /// Identifies translations of this particular revision of a trace.
    public var originalID: String?

    /// A scenario for a fresh trace; scope, language and translation origin are set afterwards.
    public init(id: String = UUID().uuidString, graph: ProcessGraph, createdAt: Date = Date(),
                signatures: [String: String], sourceHashes: [String: String]) {
        self.id = id
        self.graph = graph
        self.createdAt = createdAt
        self.signatures = signatures
        self.sourceHashes = sourceHashes
    }

    /// Whether any source file differs from the signature recorded with the trace.
    public func isStale(currentSignatures: [String: String]) -> Bool {
        signatures.contains { path, signature in currentSignatures[path] != signature }
    }
}
