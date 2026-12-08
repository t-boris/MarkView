import CryptoKit
import Foundation

// MARK: - Canonical Workflow Identity & QA Links (DEC-002)

extension ProcessScenario {
    /// Stable workflow identifier across translations and app restarts.
    public var canonicalWorkflowID: String {
        if let originalID, !originalID.isEmpty { return originalID }
        return id
    }
}

/// Lightweight summary of an existing project QA scenario (from `.markview/qa/scenarios/`).
public struct QAScenarioSummary: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? id : trimmed
    }
}

/// Stable association between one Process Explorer workflow step and one project QA scenario.
public struct WorkflowQALink: Codable, Equatable, Hashable, Sendable {
    /// Stable workflow identifier (`ProcessScenario.canonicalWorkflowID`).
    public var workflowID: String
    /// Stable step identifier (`ProcessGraph.Node.id`).
    public var stepID: String
    /// Stable QA scenario identifier (`QAScenario.id`).
    public var scenarioID: String
    /// Last known scenario title when the link was saved (shown if the scenario is later deleted).
    public var scenarioTitle: String?
    public var updatedAt: Date

    public init(workflowID: String, stepID: String, scenarioID: String, scenarioTitle: String? = nil, updatedAt: Date = Date()) {
        self.workflowID = workflowID
        self.stepID = stepID
        self.scenarioID = scenarioID
        self.scenarioTitle = scenarioTitle
        self.updatedAt = updatedAt
    }

    /// Key uniquely identifying a workflow step (`workflowID|stepID`).
    public static func stepKey(workflowID: String, stepID: String) -> String {
        workflowID + "|" + stepID
    }

    /// Resolve a step's QA scenario status against saved links and currently existing QA scenarios.
    public static func resolve(
        workflowID: String,
        stepID: String,
        linksByStepKey: [String: WorkflowQALink],
        scenariosByID: [String: QAScenarioSummary]
    ) -> WorkflowImpactHit.QAScenarioLinkStatus {
        guard let link = linksByStepKey[stepKey(workflowID: workflowID, stepID: stepID)] else {
            return WorkflowImpactHit.QAScenarioLinkStatus(state: .noLink, scenarioID: nil, scenarioTitle: nil)
        }
        if let existing = scenariosByID[link.scenarioID] {
            return WorkflowImpactHit.QAScenarioLinkStatus(
                state: .linked,
                scenarioID: existing.id,
                scenarioTitle: existing.displayTitle
            )
        }
        return WorkflowImpactHit.QAScenarioLinkStatus(
            state: .deleted,
            scenarioID: link.scenarioID,
            scenarioTitle: link.scenarioTitle
        )
    }
}

/// Persisted payload for project-level workflow step to QA scenario links.
public struct WorkflowQALinkCollection: Codable, Equatable, Sendable {
    public var links: [WorkflowQALink]

    public init(links: [WorkflowQALink] = []) {
        self.links = links
    }
}

// MARK: - Revision File Content & Two-Sided Unified Diff

/// Exact UTF-8 file content at a specific revision (base, head, or saved origin).
public struct RevisionFileContent: Equatable, Sendable {
    public let path: String
    public let text: String
    public let sha256: String
    public let lines: [String]

    public init(path: String, text: String, sha256: String) {
        self.path = path
        self.text = text
        self.sha256 = sha256
        self.lines = Self.normalizedLines(text)
    }

    public init(path: String, text: String) {
        let data = Data(text.utf8)
        self.init(path: path, text: text, sha256: Self.sha256Hex(data))
    }

    public init?(path: String, data: Data) {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        self.init(path: path, text: text, sha256: Self.sha256Hex(data))
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func normalizedLines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
    }
}

/// One line inside a unified diff hunk carrying both base (old) and head (new) line numbers.
public struct UnifiedDiffLine: Equatable, Hashable, Sendable {
    public enum Kind: String, Equatable, Hashable, Sendable {
        case context
        case removed
        case added
    }

    public let kind: Kind
    public let oldLine: Int?
    public let newLine: Int?
    public let text: String

    public init(kind: Kind, oldLine: Int?, newLine: Int?, text: String) {
        self.kind = kind
        self.oldLine = oldLine
        self.newLine = newLine
        self.text = text
    }
}

/// One contiguous run of `-` and/or `+` lines within a unified diff hunk.
public struct UnifiedDiffChangeBlock: Equatable, Hashable, Sendable {
    /// 1-based base-file line range of removed lines, or nil for a pure addition.
    public let deletedBaseLines: ClosedRange<Int>?
    /// 1-based head-file line range of added lines, or nil for a pure deletion.
    public let addedHeadLines: ClosedRange<Int>?
    /// Last unchanged base line immediately preceding this block (0 if at start of file).
    public let prevOldLine: Int
    /// First unchanged base line immediately following this block (`Int.max` if at end of file).
    public let nextOldLine: Int
    /// Last unchanged head line immediately preceding this block (0 if at start of file).
    public let prevNewLine: Int
    /// First unchanged head line immediately following this block (`Int.max` if at end of file).
    public let nextNewLine: Int
    /// The `@@ ... @@` header of the enclosing hunk.
    public let hunkHeader: String

    public init(
        deletedBaseLines: ClosedRange<Int>?,
        addedHeadLines: ClosedRange<Int>?,
        prevOldLine: Int,
        nextOldLine: Int,
        prevNewLine: Int,
        nextNewLine: Int,
        hunkHeader: String
    ) {
        self.deletedBaseLines = deletedBaseLines
        self.addedHeadLines = addedHeadLines
        self.prevOldLine = prevOldLine
        self.nextOldLine = nextOldLine
        self.prevNewLine = prevNewLine
        self.nextNewLine = nextNewLine
        self.hunkHeader = hunkHeader
    }

    /// Head-side start line for diff navigation (anchor when pure deletion).
    public var headAnchorLine: Int {
        addedHeadLines?.lowerBound ?? max(prevNewLine, 1)
    }

    /// Head-side end line for diff navigation (anchor when pure deletion).
    public var headAnchorEndLine: Int {
        addedHeadLines?.upperBound ?? max(prevNewLine, 1)
    }

    /// Returns true if this change block overlaps `baseRange` on the base revision
    /// (deleted lines overlap `baseRange`, OR a pure insertion occurs strictly between two lines of `baseRange`).
    public func overlapsBaseRange(_ baseRange: ClosedRange<Int>) -> Bool {
        if let deleted = deletedBaseLines, deleted.overlaps(baseRange) {
            return true
        }
        if deletedBaseLines == nil, addedHeadLines != nil {
            // Pure insertion strictly inside baseRange (between two lines of the cited range).
            if prevOldLine >= baseRange.lowerBound && nextOldLine <= baseRange.upperBound {
                return true
            }
        }
        return false
    }

    /// Returns true if this change block overlaps `headRange` on the head revision
    /// (added lines overlap `headRange`, OR a pure deletion occurred strictly between two lines of `headRange`).
    public func overlapsHeadRange(_ headRange: ClosedRange<Int>) -> Bool {
        if let added = addedHeadLines, added.overlaps(headRange) {
            return true
        }
        if addedHeadLines == nil, deletedBaseLines != nil {
            // Pure deletion strictly inside headRange (between two surviving lines of the cited range).
            if prevNewLine >= headRange.lowerBound && nextNewLine <= headRange.upperBound {
                return true
            }
        }
        return false
    }
}

/// One hunk (`@@ -a,b +c,d @@`) of a unified diff file.
public struct UnifiedDiffHunk: Equatable, Hashable, Sendable {
    public let oldStart: Int
    public let oldCount: Int
    public let newStart: Int
    public let newCount: Int
    public let header: String
    public let lines: [UnifiedDiffLine]
    public let changeBlocks: [UnifiedDiffChangeBlock]

    public init(
        oldStart: Int,
        oldCount: Int,
        newStart: Int,
        newCount: Int,
        header: String,
        lines: [UnifiedDiffLine],
        changeBlocks: [UnifiedDiffChangeBlock]
    ) {
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
        self.header = header
        self.lines = lines
        self.changeBlocks = changeBlocks
    }
}

/// One file entry parsed from a unified diff with both old and new paths and hunks.
public struct UnifiedDiffFile: Equatable, Hashable, Sendable {
    public let oldPath: String?
    public let newPath: String?
    public let isDeleted: Bool
    public let isAdded: Bool
    public let isRenamed: Bool
    public let hunks: [UnifiedDiffHunk]

    public init(
        oldPath: String?,
        newPath: String?,
        isDeleted: Bool,
        isAdded: Bool,
        isRenamed: Bool,
        hunks: [UnifiedDiffHunk]
    ) {
        self.oldPath = oldPath
        self.newPath = newPath
        self.isDeleted = isDeleted
        self.isAdded = isAdded
        self.isRenamed = isRenamed
        self.hunks = hunks
    }

    /// Canonical display/navigation path (new path for modified/added/renamed files, old path for deleted files).
    public var path: String {
        newPath ?? oldPath ?? ""
    }
}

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

    public init(
        workflowID: String,
        workflowTitle: String,
        stepID: String,
        stepTitle: String,
        stepSymbol: String?,
        citedSource: ProcessGraph.Source,
        verification: WorkflowImpactHit.SourceVerification,
        isStale: Bool,
        evidenceNote: String?,
        basePath: String?,
        baseRange: ClosedRange<Int>?,
        headPath: String?,
        headRange: ClosedRange<Int>?
    ) {
        self.workflowID = workflowID
        self.workflowTitle = workflowTitle
        self.stepID = stepID
        self.stepTitle = stepTitle
        self.stepSymbol = stepSymbol
        self.citedSource = citedSource
        self.verification = verification
        self.isStale = isStale
        self.evidenceNote = evidenceNote
        self.basePath = basePath
        self.baseRange = baseRange
        self.headPath = headPath
        self.headRange = headRange
    }
}

// MARK: - Static Dependency Chain & PR Workflow Impact Report (DEC-001, DEC-002, DEC-003)

/// One traceable static call or reference hop in an indirect workflow hit (`DEC-003`).
public struct StaticChainLink: Codable, Equatable, Hashable, Sendable {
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

    public init(
        fromSymbol: String,
        fromPath: String,
        fromLine: Int,
        toSymbol: String,
        toPath: String,
        toLine: Int,
        kind: LinkKind,
        expression: String
    ) {
        self.fromSymbol = fromSymbol
        self.fromPath = fromPath
        self.fromLine = fromLine
        self.toSymbol = toSymbol
        self.toPath = toPath
        self.toLine = toLine
        self.kind = kind
        self.expression = expression
    }
}

/// One confirmed direct or indirect workflow step hit in PR X-Ray.
public struct WorkflowImpactHit: Codable, Equatable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable {
        case direct
        case indirect
    }

    public enum SourceVerification: String, Codable, Hashable, Sendable {
        case verifiedBoth
        case verifiedBase
        case verifiedHead
        case mappedBase
        case mappedHead
        case unverified
    }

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

        public init(
            path: String,
            line: Int,
            endLine: Int,
            baseLine: Int? = nil,
            baseEndLine: Int? = nil,
            hunkHeader: String? = nil,
            deleted: Bool = false
        ) {
            self.path = path
            self.line = line
            self.endLine = endLine
            self.baseLine = baseLine
            self.baseEndLine = baseEndLine
            self.hunkHeader = hunkHeader
            self.deleted = deleted
        }
    }

    public struct QAScenarioLinkStatus: Codable, Equatable, Hashable, Sendable {
        public enum State: String, Codable, Hashable, Sendable {
            case linked
            case noLink
            case deleted
        }

        public var state: State
        public var scenarioID: String?
        public var scenarioTitle: String?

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

    public init(
        id: String,
        kind: Kind,
        workflowID: String,
        workflowTitle: String,
        stepID: String,
        stepTitle: String,
        stepSymbol: String? = nil,
        citedPath: String,
        citedLine: Int,
        citedEndLine: Int,
        verification: SourceVerification,
        isStale: Bool,
        evidenceNote: String? = nil,
        diff: DiffLocation,
        chain: [StaticChainLink] = [],
        qaScenario: QAScenarioLinkStatus = QAScenarioLinkStatus(state: .noLink)
    ) {
        self.id = id
        self.kind = kind
        self.workflowID = workflowID
        self.workflowTitle = workflowTitle
        self.stepID = stepID
        self.stepTitle = stepTitle
        self.stepSymbol = stepSymbol
        self.citedPath = citedPath
        self.citedLine = citedLine
        self.citedEndLine = citedEndLine
        self.verification = verification
        self.isStale = isStale
        self.evidenceNote = evidenceNote
        self.diff = diff
        self.chain = chain
        self.qaScenario = qaScenario
    }
}

/// Workflow whose coverage is incomplete because at least one saved source range could not be verified or reliably mapped.
public struct IncompleteWorkflowCoverage: Codable, Equatable, Hashable, Sendable {
    public struct Gap: Codable, Equatable, Hashable, Sendable {
        public var stepID: String?
        public var stepTitle: String?
        public var path: String
        public var line: Int
        public var endLine: Int
        public var reason: String

        public init(stepID: String?, stepTitle: String?, path: String, line: Int, endLine: Int, reason: String) {
            self.stepID = stepID
            self.stepTitle = stepTitle
            self.path = path
            self.line = line
            self.endLine = endLine
            self.reason = reason
        }
    }

    public var workflowID: String
    public var workflowTitle: String
    public var gaps: [Gap]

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

    public init(
        workflowID: String,
        workflowTitle: String,
        stepID: String?,
        stepTitle: String?,
        path: String,
        line: Int,
        endLine: Int,
        verification: WorkflowImpactHit.SourceVerification,
        reason: String
    ) {
        self.workflowID = workflowID
        self.workflowTitle = workflowTitle
        self.stepID = stepID
        self.stepTitle = stepTitle
        self.path = path
        self.line = line
        self.endLine = endLine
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

    public init(
        coverageComplete: Bool,
        evaluatedWorkflowCount: Int,
        directHits: [WorkflowImpactHit] = [],
        indirectHits: [WorkflowImpactHit] = [],
        incompleteWorkflows: [IncompleteWorkflowCoverage] = [],
        staleEvidence: [StaleWorkflowEvidence] = []
    ) {
        let complete = coverageComplete && incompleteWorkflows.isEmpty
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
