import Foundation

/// Deterministic engine that verifies saved workflow step citations against PR base/head
/// revisions, rejects unreliable stale mappings (`DEC-001`), and computes exact direct hits.
public enum PRWorkflowDirectAnalyzer {
    /// The diff, the saved workflows and the revisions one analysis works from.
    public struct Input: Sendable {
        public var diffText: String
        public var scenarios: [ProcessScenario]
        public var revisions: PRRevisionFiles
        public var currentSignatures: [String: String]

        /// The input of one analysis of `diffText` against the saved workflows.
        public init(
            diffText: String,
            scenarios: [ProcessScenario],
            revisions: PRRevisionFiles = PRRevisionFiles(),
            currentSignatures: [String: String] = [:]
        ) {
            self.diffText = diffText
            self.scenarios = scenarios
            self.revisions = revisions
            self.currentSignatures = currentSignatures
        }
    }

    /// What the analysis found: direct hits, the verified citations, and what could not be trusted.
    public struct Output: Equatable, Sendable {
        public var parsedDiff: [UnifiedDiffFile]
        public var evaluatedWorkflowCount: Int
        public var directHits: [WorkflowImpactHit]
        public var verifiedStepRanges: [VerifiedSourceRange]
        public var incompleteWorkflows: [IncompleteWorkflowCoverage]
        public var staleEvidence: [StaleWorkflowEvidence]
    }

    /// Verifies every saved citation and reports the workflow steps whose cited lines the diff changes.
    public static func analyze(_ input: Input) -> Output {
        let parsedDiff = UnifiedDiffParser.parse(input.diffText)
        let scenarios = deduplicateScenarios(input.scenarios)

        var collector = DirectImpactCollector(diff: DiffIndex(files: parsedDiff), revisions: input.revisions)
        for scenario in scenarios {
            collector.evaluate(scenario)
        }

        return Output(
            parsedDiff: parsedDiff,
            evaluatedWorkflowCount: scenarios.count,
            directHits: collector.sortedHits,
            verifiedStepRanges: collector.verifiedStepRanges,
            incompleteWorkflows: collector.incompleteWorkflows,
            staleEvidence: collector.sortedStaleEvidence
        )
    }

    private static func deduplicateScenarios(_ scenarios: [ProcessScenario]) -> [ProcessScenario] {
        var bestByCanonicalID: [String: ProcessScenario] = [:]
        for scenario in scenarios {
            let key = scenario.canonicalWorkflowID
            if let existing = bestByCanonicalID[key], !shouldPreferScenario(scenario, over: existing) {
                continue
            }
            bestByCanonicalID[key] = scenario
        }
        return bestByCanonicalID.values.sorted { lhs, rhs in
            let titleOrder = lhs.graph.title.localizedCaseInsensitiveCompare(rhs.graph.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            if lhs.graph.title != rhs.graph.title { return lhs.graph.title < rhs.graph.title }
            return lhs.canonicalWorkflowID < rhs.canonicalWorkflowID
        }
    }

    private static func shouldPreferScenario(_ candidate: ProcessScenario, over existing: ProcessScenario) -> Bool {
        let candidateIsOriginal = candidate.originalID == nil || candidate.originalID?.isEmpty == true
        let existingIsOriginal = existing.originalID == nil || existing.originalID?.isEmpty == true
        if candidateIsOriginal != existingIsOriginal {
            return candidateIsOriginal
        }
        if candidate.createdAt != existing.createdAt {
            return candidate.createdAt > existing.createdAt
        }
        return candidate.id < existing.id
    }
}
