import Foundation

/// Unified deterministic workflow impact analyzer for PR X-Ray (`REQ-001`, `DEC-001`, `DEC-002`, `DEC-003`).
///
/// Combines:
/// 1. Revision-verified direct overlap and coverage analysis (`PRWorkflowDirectAnalyzer`).
/// 2. Traceable static call/reference chain indirect impact analysis (`StaticDependencyTracer`).
/// 3. Resolution of persistent workflow-step-to-QA-scenario links (`WorkflowQALink`).
public enum PRWorkflowImpactAnalyzer {
    public struct Input: Sendable {
        public var diffText: String
        public var scenarios: [ProcessScenario]
        public var baseFiles: [String: RevisionFileContent]
        public var headFiles: [String: RevisionFileContent]
        public var originFilesByPathAndHash: [String: [String: RevisionFileContent]]
        public var currentSignatures: [String: String]
        public var revisionsAvailable: Bool
        public var qaLinks: [WorkflowQALink]
        public var qaScenarios: [QAScenarioSummary]
        public var maxIndirectDepth: Int

        public init(
            diffText: String,
            scenarios: [ProcessScenario],
            baseFiles: [String: RevisionFileContent],
            headFiles: [String: RevisionFileContent],
            originFilesByPathAndHash: [String: [String: RevisionFileContent]] = [:],
            currentSignatures: [String: String] = [:],
            revisionsAvailable: Bool = true,
            qaLinks: [WorkflowQALink] = [],
            qaScenarios: [QAScenarioSummary] = [],
            maxIndirectDepth: Int = 6
        ) {
            self.diffText = diffText
            self.scenarios = scenarios
            self.baseFiles = baseFiles
            self.headFiles = headFiles
            self.originFilesByPathAndHash = originFilesByPathAndHash
            self.currentSignatures = currentSignatures
            self.revisionsAvailable = revisionsAvailable
            self.qaLinks = qaLinks
            self.qaScenarios = qaScenarios
            self.maxIndirectDepth = maxIndirectDepth
        }
    }

    public static func analyze(_ input: Input) -> PRWorkflowImpactReport {
        let directInput = PRWorkflowDirectAnalyzer.Input(
            diffText: input.diffText,
            scenarios: input.scenarios,
            baseFiles: input.baseFiles,
            headFiles: input.headFiles,
            originFilesByPathAndHash: input.originFilesByPathAndHash,
            currentSignatures: input.currentSignatures,
            revisionsAvailable: input.revisionsAvailable
        )
        let direct = PRWorkflowDirectAnalyzer.analyze(directInput)

        let indirectHits: [WorkflowImpactHit]
        if input.revisionsAvailable && !direct.verifiedStepRanges.isEmpty && !direct.parsedDiff.isEmpty {
            indirectHits = StaticDependencyTracer.traceIndirectHits(
                verifiedRanges: direct.verifiedStepRanges,
                parsedDiff: direct.parsedDiff,
                baseFiles: input.baseFiles,
                headFiles: input.headFiles,
                directHits: direct.directHits,
                maxDepth: input.maxIndirectDepth
            )
        } else {
            indirectHits = []
        }

        let report = PRWorkflowImpactReport(
            coverageComplete: direct.incompleteWorkflows.isEmpty,
            evaluatedWorkflowCount: direct.evaluatedWorkflowCount,
            directHits: direct.directHits,
            indirectHits: indirectHits,
            incompleteWorkflows: direct.incompleteWorkflows,
            staleEvidence: direct.staleEvidence
        )
        return report.applyingQALinks(input.qaLinks, scenarios: input.qaScenarios)
    }
}
