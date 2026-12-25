import Foundation

// MARK: - What the files use

/// One file using another file of the project.
public struct AuditDependency: Equatable, Hashable, Sendable {
    public let path: String
    public let line: Int
    public let target: String
    /// "uses PriceCache", "imports ../components/Toast".
    public let what: String
}

/// One file using a framework a pure layer must not use.
public struct AuditFrameworkUse: Equatable, Hashable, Sendable {
    public let path: String
    public let line: Int
    /// "UI", "storage", "network" or "process".
    public let kind: String
    public let what: String
}

/// What reading the project's imports and references gives.
public struct AuditDependencies: Equatable, Sendable {
    public var uses: [AuditDependency] = []
    public var frameworks: [AuditFrameworkUse] = []
    /// Languages of the project whose imports MarkView does not resolve: the check does not cover their files.
    public var notCovered: [String] = []

    /// Nothing read yet.
    public init() {}
}

// MARK: - The result of the check

/// One place that breaks the dependency rule.
public struct AuditViolation: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// Which half of the dependency rule was broken.
    public enum Rule: String, Codable, Sendable {
        /// An inner layer depends on an outer one.
        case outward
        /// A pure layer uses a UI, storage, network or process framework.
        case pure
    }

    public let path: String
    public let line: Int
    public let from: String
    /// The layer depended on; nil for a pure-layer violation.
    public let to: String?
    public let rule: Rule
    public let what: String
    /// The file depended on; nil for a pure-layer violation.
    public let target: String?

    public var id: String { key }
    /// The same violation in another run or revision, wherever its line moved.
    public var key: String { "\(path)|\(rule.rawValue)|\(to ?? "")|\(what)" }
    public var layers: String { to.map { "\(from) → \($0)" } ?? from }
    public var ruleTitle: String { rule == .pure ? "pure layer" : "depends outward" }
}

/// How much of the project's production code the dependency rule was checked on: a file of no layer, or of a language whose
/// links are not read, is not checked.
public struct AuditLayerCoverage: Codable, Equatable, Sendable {
    public var checked: Int
    public var files: Int

    public var isComplete: Bool { checked == files }
    /// "1,204 of 2,734 source files"
    public var text: String { "\(checked.formatted()) of \(files.formatted()) source files" }
}

/// The dependency rule's result for a project.
public struct AuditLayerCheck: Codable, Equatable, Sendable {
    /// The layers' names, inner first.
    public var layers: [String]
    /// The layers as the rules file declared them for this check; nil in a run saved before they were kept.
    public var rules: AuditRules?
    public var violations: [AuditViolation]
    /// Pairs of layers that depend on each other.
    public var cycles: [[String]]
    /// Production source files that match no layer.
    public var unassigned: [String]
    /// Languages of the project whose links are not read: their files are not checked.
    public var notCovered: [String]
    /// How much of the project's code the check looked at; nil in a run saved before it was counted.
    public var coverage: AuditLayerCoverage?

    /// A result; the lists besides the violations are empty when there is nothing to say.
    public init(layers: [String], violations: [AuditViolation], cycles: [[String]] = [], unassigned: [String] = [], notCovered: [String] = [],
                coverage: AuditLayerCoverage? = nil) {
        self.layers = layers
        self.violations = violations
        self.cycles = cycles
        self.unassigned = unassigned
        self.notCovered = notCovered
        self.coverage = coverage
    }

    /// Violations per pair of layers, most first.
    public var pairs: [(layers: String, count: Int)] {
        Dictionary(grouping: violations, by: \.layers).map { ($0.key, $0.value.count) }
            .sorted { ($1.count, $0.layers) < ($0.count, $1.layers) }
    }
}

// MARK: - Reading, checking, proposing

/// The dependency rule: what files use, what breaks the declared layers, and a layering to start from.
public enum AuditLayers {
    // MARK: Which files a layer holds

    /// How the files spread over layers, for the editor of the layers: the number of files of each layer, in the
    /// layers' order, and the files of no layer. Counts what `check` checks: no test file, known languages only.
    public static func assignment(_ rules: AuditRules, files: [AuditFile]) -> (counts: [Int], unassigned: [String]) {
        let matcher = AuditLayerMatcher(rules)
        var counts = Array(repeating: 0, count: rules.layers.count)
        var unassigned: [String] = []
        for file in files where !file.isTest && SourceLinks.covers(file.path) {
            if let layer = matcher.layer(of: file.path) { counts[layer] += 1 } else { unassigned.append(file.path) }
        }
        return (counts, unassigned)
    }

    // MARK: The check

    /// Checks the dependency rule. Test files are neither checked nor counted as unassigned.
    public static func check(_ rules: AuditRules, files: [AuditFile], dependencies: AuditDependencies) -> AuditLayerCheck {
        let matcher = AuditLayerMatcher(rules)
        var layerOf: [String: Int] = [:]
        var unassigned: [String] = []
        for file in files where !file.isTest && SourceLinks.covers(file.path) {
            if let layer = matcher.layer(of: file.path) { layerOf[file.path] = layer } else { unassigned.append(file.path) }
        }
        var violations: [AuditViolation] = []
        var edges: Set<[Int]> = []
        for use in dependencies.uses {
            guard let from = layerOf[use.path], let to = layerOf[use.target], from != to else { continue }
            edges.insert([from, to])
            if from < to {
                violations.append(AuditViolation(path: use.path, line: use.line, from: rules.layers[from].name, to: rules.layers[to].name,
                                                 rule: .outward, what: use.what, target: use.target))
            }
        }
        for use in dependencies.frameworks {
            guard let layer = layerOf[use.path], rules.layers[layer].pure == true else { continue }
            violations.append(AuditViolation(path: use.path, line: use.line, from: rules.layers[layer].name, to: nil, rule: .pure,
                                             what: "\(use.what) (\(use.kind))", target: nil))
        }
        let cycles = edges.filter { $0[0] < $0[1] && edges.contains([$0[1], $0[0]]) }.sorted { ($0[0], $0[1]) < ($1[0], $1[1]) }
            .map { [rules.layers[$0[0]].name, rules.layers[$0[1]].name] }
        var check = AuditLayerCheck(layers: rules.layers.map(\.name),
                                    violations: violations.sorted { ($0.path, $0.line, $0.what) < ($1.path, $1.line, $1.what) },
                                    cycles: cycles, unassigned: unassigned.sorted(), notCovered: dependencies.notCovered,
                                    coverage: AuditLayerCoverage(checked: layerOf.count, files: files.filter { !$0.isTest }.count))
        check.rules = rules
        return check
    }
}

extension AuditRun {
    /// The dependency rule for this run (REQ-004). With a rules file the rule is checked; with a file that cannot be used
    /// the reason is kept and nothing is checked; without layers (no file, or a file that declares none) a layering is
    /// proposed and nothing is checked.
    public mutating func checkLayers(rulesFile: Data?, texts: [String: String]) {
        checkLayers(rulesFile: rulesFile, dependencies: AuditLayers.read(texts: texts))
    }

    /// The same check from dependencies that were already read.
    public mutating func checkLayers(rulesFile: Data?, dependencies: AuditDependencies, code: AuditCodeMap? = nil) {
        layers = nil
        proposal = nil
        proposalUnassigned = nil
        rulesProblem = nil
        switch AuditRules.declared(in: rulesFile) {
        case .none:
            let proposed = AuditLayers.propose(files: files, dependencies: dependencies, code: code)
            proposal = proposed
            proposalUnassigned = AuditLayers.assignment(proposed, files: files).unassigned.count
        case .layers(let rules): layers = AuditLayers.check(rules, files: files, dependencies: dependencies)
        case .unusable(let problem): rulesProblem = problem.message
        }
    }
}
