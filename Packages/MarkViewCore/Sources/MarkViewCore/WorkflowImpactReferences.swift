import Foundation

// The values that travel together when workflow impact results are built. The stored and encoded results stay flat;
// these group only the initializer arguments.

/// A saved workflow, by its stable id and the title shown for it.
public struct WorkflowRef: Equatable, Hashable, Sendable {
    let id: String
    let title: String

    /// `id` is `ProcessScenario.canonicalWorkflowID`.
    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

/// One step of a saved workflow.
public struct WorkflowStepRef: Equatable, Hashable, Sendable {
    let workflow: WorkflowRef
    let id: String
    let title: String
    let symbol: String?

    /// `symbol` is the code symbol the step names, when it names one.
    public init(workflow: WorkflowRef, id: String, title: String, symbol: String?) {
        self.workflow = workflow
        self.id = id
        self.title = title
        self.symbol = symbol
    }
}

/// The step a source citation came from, when it came from a step at all.
public struct WorkflowStepLabel: Equatable, Hashable, Sendable {
    let id: String?
    let title: String?

    /// Both are nil for a citation that belongs to no step.
    public init(id: String?, title: String?) {
        self.id = id
        self.title = title
    }
}

/// What checking a saved citation against the PR revisions concluded.
public struct CitationAssessment: Equatable, Hashable, Sendable {
    let verification: WorkflowImpactHit.SourceVerification
    let isStale: Bool
    let note: String?

    /// `note` explains a stale or moved citation.
    public init(verification: WorkflowImpactHit.SourceVerification, isStale: Bool, note: String? = nil) {
        self.verification = verification
        self.isStale = isStale
        self.note = note
    }
}

/// A step's saved source citation together with what checking it concluded.
public struct WorkflowCitation: Equatable, Hashable, Sendable {
    let step: WorkflowStepRef
    let source: ProcessGraph.Source
    let assessment: CitationAssessment

    /// `source` is the range as it was saved, not as it maps onto the PR.
    public init(step: WorkflowStepRef, source: ProcessGraph.Source, assessment: CitationAssessment) {
        self.step = step
        self.source = source
        self.assessment = assessment
    }
}

/// A file and line range on one side of a PR; both nil when the citation could not be placed on that side.
public struct RevisionSpan: Equatable, Hashable, Sendable {
    let path: String?
    let range: ClosedRange<Int>?

    /// `range` is 1-based and inclusive.
    public init(path: String?, range: ClosedRange<Int>?) {
        self.path = path
        self.range = range
    }
}

/// A symbol and the line in its file that one end of a static dependency hop refers to.
public struct CodeSymbolLocation: Equatable, Hashable, Sendable {
    let symbol: String
    let path: String
    let line: Int

    /// `symbol` is the qualified name.
    public init(symbol: String, path: String, line: Int) {
        self.symbol = symbol
        self.path = path
        self.line = line
    }
}
