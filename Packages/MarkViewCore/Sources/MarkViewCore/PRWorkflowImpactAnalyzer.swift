/// Unified deterministic workflow impact analyzer for PR X-Ray (`REQ-001`, `DEC-001`, `DEC-002`, `DEC-003`).
///
/// Combines:
/// 1. Revision-verified direct overlap and coverage analysis (`PRWorkflowDirectAnalyzer`).
/// 2. Traceable static call/reference chain indirect impact analysis (`StaticDependencyTracer`).
/// 3. Resolution of persistent workflow-step-to-QA-scenario links (`WorkflowQALink`).
public enum PRWorkflowImpactAnalyzer {
    /// The diff, the saved workflows, their revisions and QA links one report is made from.
    public struct Input: Sendable {
        public var diffText: String
        public var scenarios: [ProcessScenario]
        public var revisions: PRRevisionFiles
        public var currentSignatures: [String: String]
        public var qa: WorkflowQAContext
        /// How many calls or references away from a changed line a step still counts as affected.
        public var maxIndirectDepth = 6

        /// The input of one report on `diffText`.
        public init(
            diffText: String,
            scenarios: [ProcessScenario],
            revisions: PRRevisionFiles,
            currentSignatures: [String: String] = [:],
            qa: WorkflowQAContext = WorkflowQAContext()
        ) {
            self.diffText = diffText
            self.scenarios = scenarios
            self.revisions = revisions
            self.currentSignatures = currentSignatures
            self.qa = qa
        }
    }

    /// The direct and indirect workflow impact of the diff, with the QA scenarios linked to the affected steps.
    public static func analyze(_ input: Input) -> PRWorkflowImpactReport {
        let directInput = PRWorkflowDirectAnalyzer.Input(
            diffText: input.diffText,
            scenarios: input.scenarios,
            revisions: input.revisions,
            currentSignatures: input.currentSignatures
        )
        let direct = PRWorkflowDirectAnalyzer.analyze(directInput)

        let indirectHits: [WorkflowImpactHit]
        if input.revisions.available && !direct.verifiedStepRanges.isEmpty && !direct.parsedDiff.isEmpty {
            indirectHits = StaticDependencyTracer.traceIndirectHits(
                verifiedRanges: direct.verifiedStepRanges,
                parsedDiff: direct.parsedDiff,
                revisions: input.revisions,
                directHits: direct.directHits,
                maxDepth: input.maxIndirectDepth
            )
        } else {
            indirectHits = []
        }

        let report = PRWorkflowImpactReport(
            coverage: PRWorkflowImpactReport.Coverage(
                isComplete: direct.incompleteWorkflows.isEmpty,
                evaluatedWorkflowCount: direct.evaluatedWorkflowCount
            ),
            hits: PRWorkflowImpactReport.Hits(direct: direct.directHits, indirect: indirectHits),
            incompleteWorkflows: direct.incompleteWorkflows,
            staleEvidence: direct.staleEvidence
        )
        return report.applyingQALinks(input.qa.links, scenarios: input.qa.scenarios)
    }
}

/// The saved step-to-scenario links and the QA scenarios they point to.
public struct WorkflowQAContext: Sendable {
    public var links: [WorkflowQALink]
    public var scenarios: [QAScenarioSummary]

    /// The links and scenarios of one project; empty when it has none.
    public init(links: [WorkflowQALink] = [], scenarios: [QAScenarioSummary] = []) {
        self.links = links
        self.scenarios = scenarios
    }
}
