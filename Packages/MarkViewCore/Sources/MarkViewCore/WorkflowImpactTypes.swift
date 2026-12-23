import Foundation

// MARK: - Verified Source Ranges (Contract between Direct Analyzer and Indirect Tracer)

/// A saved workflow step citation that has been verified against or reliably mapped to PR base and/or head.
public struct VerifiedSourceRange: Equatable, Hashable, Sendable {
    public var workflowID: String
    public var workflowTitle: String
    public var stepID: String
    public var stepTitle: String
    public var stepSymbol: String?
    public var citedSource: ProcessGraph.Source
    public var verification: WorkflowImpactHit.SourceVerification
    public var isStale: Bool
    public var evidenceNote: String?
    /// File path and verified/mapped 1-based range on PR base, when available.
    public var basePath: String?
    public var baseRange: ClosedRange<Int>?
    /// File path and verified/mapped 1-based range on PR head, when available.
    public var headPath: String?
    public var headRange: ClosedRange<Int>?

    /// The range a citation was verified as, or mapped to, on each side of the PR.
    public init(citation: WorkflowCitation, base: RevisionSpan, head: RevisionSpan) {
        self.workflowID = citation.step.workflow.id
        self.workflowTitle = citation.step.workflow.title
        self.stepID = citation.step.id
        self.stepTitle = citation.step.title
        self.stepSymbol = citation.step.symbol
        self.citedSource = citation.source
        self.verification = citation.assessment.verification
        self.isStale = citation.assessment.isStale
        self.evidenceNote = citation.assessment.note
        self.basePath = base.path
        self.baseRange = base.range
        self.headPath = head.path
        self.headRange = head.range
    }

    /// The saved citation this range was verified from, as a hit reports it.
    public var citation: WorkflowCitation {
        WorkflowCitation(
            step: WorkflowStepRef(
                workflow: WorkflowRef(id: workflowID, title: workflowTitle),
                id: stepID, title: stepTitle, symbol: stepSymbol
            ),
            source: citedSource,
            assessment: CitationAssessment(verification: verification, isStale: isStale, note: evidenceNote)
        )
    }
}

// MARK: - Static Dependency Chain & PR Workflow Impact Report (DEC-001, DEC-002, DEC-003)

/// One traceable static call or reference hop in an indirect workflow hit (`DEC-003`).
public struct StaticChainLink: Codable, Equatable, Hashable, Sendable {
    /// Whether the hop calls its target or only names it.
    public enum LinkKind: String, Codable, Hashable, Sendable {
        case call
        case reference
    }

    public var fromSymbol: String
    public var fromPath: String
    public var fromLine: Int
    public var toSymbol: String
    public var toPath: String
    public var toLine: Int
    public var kind: LinkKind
    public var expression: String

    /// The hop from `from`, where `expression` is written, to the declaration `to` that it names.
    public init(from: CodeSymbolLocation, to: CodeSymbolLocation, kind: LinkKind, expression: String) {
        self.fromSymbol = from.symbol
        self.fromPath = from.path
        self.fromLine = from.line
        self.toSymbol = to.symbol
        self.toPath = to.path
        self.toLine = to.line
        self.kind = kind
        self.expression = expression
    }
}

/// One confirmed direct or indirect workflow step hit in PR X-Ray.
public struct WorkflowImpactHit: Codable, Equatable, Hashable, Sendable {
    /// Direct: the diff touches the cited lines. Indirect: it touches code they reach.
    public enum Kind: String, Codable, Hashable, Sendable {
        case direct
        case indirect
    }

    /// Which PR revisions the saved citation was checked against, and whether it had to be moved.
    public enum SourceVerification: String, Codable, Hashable, Sendable {
        case verifiedBoth
        case verifiedBase
        case verifiedHead
        case mappedBase
        case mappedHead
        case unverified
    }

    /// Where in the PR diff a hit points.
    public struct DiffLocation: Codable, Equatable, Hashable, Sendable {
        public var path: String
        /// Primary line in the PR viewer (head line, or base line when the file is deleted).
        public var line: Int
        public var endLine: Int
        /// Base-side line range when lines were deleted/replaced.
        public var baseLine: Int?
        public var baseEndLine: Int?
        public var hunkHeader: String?
        public var deleted: Bool

        /// A location at `lines`; `baseLines` are the base-side lines that were deleted or replaced, when any were.
        public init(
            path: String,
            lines: ClosedRange<Int>,
            baseLines: ClosedRange<Int>? = nil,
            hunkHeader: String? = nil,
            deleted: Bool = false
        ) {
            self.path = path
            self.line = lines.lowerBound
            self.endLine = lines.upperBound
            self.baseLine = baseLines?.lowerBound
            self.baseEndLine = baseLines?.upperBound
            self.hunkHeader = hunkHeader
            self.deleted = deleted
        }
    }

    /// The QA scenario that covers the hit's step, as far as the saved links say.
    public struct QAScenarioLinkStatus: Codable, Equatable, Hashable, Sendable {
        /// Linked to an existing scenario, never linked, or linked to one that is gone.
        public enum State: String, Codable, Hashable, Sendable {
            case linked
            case noLink
            case deleted
        }

        public var state: State
        public var scenarioID: String?
        public var scenarioTitle: String?

        /// The scenario fields stay nil for a step that was never linked.
        public init(state: State, scenarioID: String? = nil, scenarioTitle: String? = nil) {
            self.state = state
            self.scenarioID = scenarioID
            self.scenarioTitle = scenarioTitle
        }
    }

    public var id: String
    public var kind: Kind
    public var workflowID: String
    public var workflowTitle: String
    public var stepID: String
    public var stepTitle: String
    public var stepSymbol: String?
    public var citedPath: String
    public var citedLine: Int
    public var citedEndLine: Int
    public var verification: SourceVerification
    public var isStale: Bool
    public var evidenceNote: String?
    public var diff: DiffLocation
    public var chain: [StaticChainLink]
    public var qaScenario: QAScenarioLinkStatus

    /// How a hit was reached and what covers it; a direct hit has no chain, and QA links are applied to the finished report.
    public struct Trace: Sendable {
        let chain: [StaticChainLink]
        let qaScenario: QAScenarioLinkStatus

        /// Empty for a direct hit that no link has been applied to yet.
        public init(chain: [StaticChainLink] = [], qaScenario: QAScenarioLinkStatus = QAScenarioLinkStatus(state: .noLink)) {
            self.chain = chain
            self.qaScenario = qaScenario
        }
    }

    /// A hit of the step named by `citation` at `diff`; `id` is what tells it apart in the report.
    public init(id: String, kind: Kind, citation: WorkflowCitation, diff: DiffLocation, trace: Trace = Trace()) {
        self.id = id
        self.kind = kind
        self.workflowID = citation.step.workflow.id
        self.workflowTitle = citation.step.workflow.title
        self.stepID = citation.step.id
        self.stepTitle = citation.step.title
        self.stepSymbol = citation.step.symbol
        self.citedPath = citation.source.path
        self.citedLine = citation.source.line
        self.citedEndLine = citation.source.endLine
        self.verification = citation.assessment.verification
        self.isStale = citation.assessment.isStale
        self.evidenceNote = citation.assessment.note
        self.diff = diff
        self.chain = trace.chain
        self.qaScenario = trace.qaScenario
    }
}

/// Workflow whose coverage is incomplete because at least one saved source range could not be verified or reliably mapped.
public struct IncompleteWorkflowCoverage: Codable, Equatable, Hashable, Sendable {
    /// One saved citation of the workflow that could not be checked, and why.
    public struct Gap: Codable, Equatable, Hashable, Sendable {
        public var stepID: String?
        public var stepTitle: String?
        public var path: String
        public var line: Int
        public var endLine: Int
        public var reason: String

        /// The gap left by the citation `source`, which `step` saved.
        public init(step: WorkflowStepLabel, source: ProcessGraph.Source, reason: String) {
            self.stepID = step.id
            self.stepTitle = step.title
            self.path = source.path
            self.line = source.line
            self.endLine = source.endLine
            self.reason = reason
        }
    }

    public var workflowID: String
    public var workflowTitle: String
    public var gaps: [Gap]

    /// A workflow with the citations that keep its coverage incomplete.
    public init(workflowID: String, workflowTitle: String, gaps: [Gap]) {
        self.workflowID = workflowID
        self.workflowTitle = workflowTitle
        self.gaps = gaps
    }
}

/// One saved source citation identified as stale relative to the PR revisions.
public struct StaleWorkflowEvidence: Codable, Equatable, Hashable, Sendable {
    public var workflowID: String
    public var workflowTitle: String
    public var stepID: String?
    public var stepTitle: String?
    public var path: String
    public var line: Int
    public var endLine: Int
    public var verification: WorkflowImpactHit.SourceVerification
    public var reason: String

    /// The citation `source` of `step` in `workflow`, found stale for `reason`.
    public init(
        workflow: WorkflowRef,
        step: WorkflowStepLabel,
        source: ProcessGraph.Source,
        verification: WorkflowImpactHit.SourceVerification,
        reason: String
    ) {
        self.workflowID = workflow.id
        self.workflowTitle = workflow.title
        self.stepID = step.id
        self.stepTitle = step.title
        self.path = source.path
        self.line = source.line
        self.endLine = source.endLine
        self.verification = verification
        self.reason = reason
    }
}

/// Complete deterministic PR X-Ray workflow impact report (`REQ-001`, `DEC-001`, `DEC-002`, `DEC-003`).
public struct PRWorkflowImpactReport: Codable, Equatable, Sendable {
    public static let noAffectedWorkflowsMessage = "No affected workflows found"

    public var coverageComplete: Bool
    public var evaluatedWorkflowCount: Int
    public var directHits: [WorkflowImpactHit]
    public var indirectHits: [WorkflowImpactHit]
    public var incompleteWorkflows: [IncompleteWorkflowCoverage]
    public var staleEvidence: [StaleWorkflowEvidence]
    /// Strictly `"No affected workflows found"` ONLY when `evaluatedWorkflowCount > 0 && coverageComplete && directHits.isEmpty && indirectHits.isEmpty`.
    public var emptyStateMessage: String?

    /// How far the evaluation reached.
    public struct Coverage: Sendable {
        let isComplete: Bool
        let evaluatedWorkflowCount: Int

        /// `isComplete` is what the caller knows; incomplete workflows in the report override it.
        public init(isComplete: Bool, evaluatedWorkflowCount: Int) {
            self.isComplete = isComplete
            self.evaluatedWorkflowCount = evaluatedWorkflowCount
        }
    }

    /// The affected workflow steps, by how the diff reaches them.
    public struct Hits: Sendable {
        let direct: [WorkflowImpactHit]
        let indirect: [WorkflowImpactHit]

        /// Both lists are empty when the diff reaches no saved step.
        public init(direct: [WorkflowImpactHit] = [], indirect: [WorkflowImpactHit] = []) {
            self.direct = direct
            self.indirect = indirect
        }
    }

    /// Builds the report and decides `coverageComplete` and `emptyStateMessage` from what it holds.
    public init(
        coverage: Coverage,
        hits: Hits = Hits(),
        incompleteWorkflows: [IncompleteWorkflowCoverage] = [],
        staleEvidence: [StaleWorkflowEvidence] = []
    ) {
        let complete = coverage.isComplete && incompleteWorkflows.isEmpty
        let evaluatedWorkflowCount = coverage.evaluatedWorkflowCount
        let directHits = hits.direct
        let indirectHits = hits.indirect
        self.coverageComplete = complete
        self.evaluatedWorkflowCount = evaluatedWorkflowCount
        self.directHits = directHits
        self.indirectHits = indirectHits
        self.incompleteWorkflows = incompleteWorkflows
        self.staleEvidence = staleEvidence
        if evaluatedWorkflowCount > 0 && complete && directHits.isEmpty && indirectHits.isEmpty {
            self.emptyStateMessage = Self.noAffectedWorkflowsMessage
        } else {
            self.emptyStateMessage = nil
        }
    }

    /// Returns a copy with every direct and indirect hit's `qaScenario` resolved against current links and scenarios.
    public func applyingQALinks(
        _ links: [WorkflowQALink],
        scenarios: [QAScenarioSummary]
    ) -> PRWorkflowImpactReport {
        let linksByKey = Dictionary(
            links.map { (WorkflowQALink.stepKey(workflowID: $0.workflowID, stepID: $0.stepID), $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        let scenariosByID = Dictionary(
            scenarios.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var copy = self
        copy.directHits = directHits.map { hit in
            var next = hit
            next.qaScenario = WorkflowQALink.resolve(
                workflowID: hit.workflowID,
                stepID: hit.stepID,
                linksByStepKey: linksByKey,
                scenariosByID: scenariosByID
            )
            return next
        }
        copy.indirectHits = indirectHits.map { hit in
            var next = hit
            next.qaScenario = WorkflowQALink.resolve(
                workflowID: hit.workflowID,
                stepID: hit.stepID,
                linksByStepKey: linksByKey,
                scenariosByID: scenariosByID
            )
            return next
        }
        return copy
    }
}
