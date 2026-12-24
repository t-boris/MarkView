import Foundation

/// Gathers the findings of a direct-impact analysis, one saved workflow at a time.
struct DirectImpactCollector {
    private struct Workflow {
        let id: String
        let title: String
    }

    private struct HitKey: Hashable {
        let workflowID: String
        let stepID: String
        let path: String
        let line: Int
        let endLine: Int
    }

    let diff: DiffIndex
    let revisions: PRRevisionFiles
    private(set) var verifiedStepRanges: [VerifiedSourceRange] = []
    private(set) var incompleteWorkflows: [IncompleteWorkflowCoverage] = []
    private var hitsByKey: [HitKey: WorkflowImpactHit] = [:]
    private var staleEvidence: Set<StaleWorkflowEvidence> = []

    init(diff: DiffIndex, revisions: PRRevisionFiles) {
        self.diff = diff
        self.revisions = revisions
    }

    mutating func evaluate(_ scenario: ProcessScenario) {
        let workflow = Workflow(id: scenario.canonicalWorkflowID, title: scenario.graph.title)
        var gaps: [IncompleteWorkflowCoverage.Gap] = []

        for citation in StepCitation.all(in: scenario.graph) {
            let source = citation.source
            let savedHash = scenario.sourceHashes[source.path].flatMap { $0.isEmpty ? nil : $0 }
            let diffFile = diff.file(for: source.path, savedHash: savedHash, in: revisions)
            let cited = CitedFile(
                source: source,
                savedHash: savedHash,
                basePath: diffFile == nil ? source.path : diffFile?.oldPath,
                headPath: diffFile == nil ? source.path : diffFile?.newPath
            )
            let result = CitationVerification.verify(cited, in: revisions)

            recordStaleness(of: result, citation: citation, in: workflow)
            if result.verification == .unverified {
                gaps.append(gap(for: citation, reason: result.gapReason))
                continue
            }
            verifiedStepRanges.append(verifiedRange(result, cited: cited, citation: citation, in: workflow))
            for location in diffFile?.impactLocations(of: result) ?? [] {
                record(directHit(at: location, result: result, citation: citation, in: workflow))
            }
        }

        recordGaps(gaps, in: workflow)
    }

    var sortedHits: [WorkflowImpactHit] {
        hitsByKey.values.sorted { lhs, rhs in
            if let byWorkflow = Self.titleOrder(lhs.workflowTitle, rhs.workflowTitle) { return byWorkflow }
            if lhs.workflowID != rhs.workflowID { return lhs.workflowID < rhs.workflowID }
            if let byStep = Self.titleOrder(lhs.stepTitle, rhs.stepTitle) { return byStep }
            let left = (lhs.stepID, lhs.diff.path, lhs.diff.line, lhs.diff.endLine)
            let right = (rhs.stepID, rhs.diff.path, rhs.diff.line, rhs.diff.endLine)
            if left != right { return left < right }
            return (lhs.citedPath, lhs.citedLine, lhs.citedEndLine) < (rhs.citedPath, rhs.citedLine, rhs.citedEndLine)
        }
    }

    var sortedStaleEvidence: [StaleWorkflowEvidence] {
        staleEvidence.sorted { lhs, rhs in
            if let byWorkflow = Self.titleOrder(lhs.workflowTitle, rhs.workflowTitle) { return byWorkflow }
            if lhs.workflowID != rhs.workflowID { return lhs.workflowID < rhs.workflowID }
            return (lhs.path, lhs.line, lhs.endLine, lhs.stepID ?? "") < (rhs.path, rhs.line, rhs.endLine, rhs.stepID ?? "")
        }
    }

    /// The case-insensitive order of two titles; nil when they are equal that way.
    private static func titleOrder(_ lhs: String, _ rhs: String) -> Bool? {
        let order = lhs.localizedCaseInsensitiveCompare(rhs)
        return order == .orderedSame ? nil : order == .orderedAscending
    }

    private mutating func recordStaleness(of result: CitationVerification, citation: StepCitation, in workflow: Workflow) {
        guard let reason = result.staleReason else { return }
        staleEvidence.insert(
            StaleWorkflowEvidence(
                workflow: WorkflowRef(id: workflow.id, title: workflow.title),
                step: WorkflowStepLabel(id: citation.stepID, title: citation.stepTitle),
                source: citation.source,
                verification: result.verification,
                reason: reason
            )
        )
    }

    private func gap(for citation: StepCitation, reason: String?) -> IncompleteWorkflowCoverage.Gap {
        IncompleteWorkflowCoverage.Gap(
            step: WorkflowStepLabel(id: citation.stepID, title: citation.stepTitle),
            source: citation.source,
            reason: reason ?? "Saved source citation could not be verified."
        )
    }

    private mutating func recordGaps(_ gaps: [IncompleteWorkflowCoverage.Gap], in workflow: Workflow) {
        guard !gaps.isEmpty else { return }
        let sorted = gaps.sorted { lhs, rhs in
            (lhs.path, lhs.line, lhs.endLine, lhs.stepID ?? "") < (rhs.path, rhs.line, rhs.endLine, rhs.stepID ?? "")
        }
        incompleteWorkflows.append(
            IncompleteWorkflowCoverage(workflowID: workflow.id, workflowTitle: workflow.title, gaps: sorted)
        )
    }

    private func verifiedRange(
        _ result: CitationVerification,
        cited: CitedFile,
        citation: StepCitation,
        in workflow: Workflow
    ) -> VerifiedSourceRange {
        VerifiedSourceRange(
            citation: workflowCitation(citation, result: result, in: workflow),
            base: RevisionSpan(path: result.baseRange != nil ? cited.basePath : nil, range: result.baseRange),
            head: RevisionSpan(path: result.headRange != nil ? cited.headPath : nil, range: result.headRange)
        )
    }

    private func workflowCitation(
        _ citation: StepCitation,
        result: CitationVerification,
        in workflow: Workflow
    ) -> WorkflowCitation {
        WorkflowCitation(
            step: WorkflowStepRef(
                workflow: WorkflowRef(id: workflow.id, title: workflow.title),
                id: citation.stepID, title: citation.stepTitle, symbol: citation.stepSymbol
            ),
            source: citation.source,
            assessment: CitationAssessment(
                verification: result.verification, isStale: result.isStale, note: result.evidenceNote
            )
        )
    }

    private func directHit(
        at location: WorkflowImpactHit.DiffLocation,
        result: CitationVerification,
        citation: StepCitation,
        in workflow: Workflow
    ) -> WorkflowImpactHit {
        WorkflowImpactHit(
            id: "direct|\(workflow.id)|\(citation.stepID)|\(location.path)|\(location.line)-\(location.endLine)",
            kind: .direct,
            citation: workflowCitation(citation, result: result, in: workflow),
            diff: location
        )
    }

    /// Keeps the most trustworthy hit for each step and changed location.
    private mutating func record(_ hit: WorkflowImpactHit) {
        let key = HitKey(
            workflowID: hit.workflowID,
            stepID: hit.stepID,
            path: hit.diff.path,
            line: hit.diff.line,
            endLine: hit.diff.endLine
        )
        if let existing = hitsByKey[key], !Self.shouldPrefer(hit, over: existing) { return }
        hitsByKey[key] = hit
    }

    private static func shouldPrefer(_ candidate: WorkflowImpactHit, over existing: WorkflowImpactHit) -> Bool {
        if candidate.isStale != existing.isStale {
            return !candidate.isStale
        }
        let candidateRank = rank(candidate.verification)
        let existingRank = rank(existing.verification)
        if candidateRank != existingRank {
            return candidateRank > existingRank
        }
        return (candidate.citedLine, candidate.citedEndLine) < (existing.citedLine, existing.citedEndLine)
    }

    private static func rank(_ verification: WorkflowImpactHit.SourceVerification) -> Int {
        switch verification {
        case .verifiedBoth: return 5
        case .verifiedHead: return 4
        case .verifiedBase: return 3
        case .mappedHead: return 2
        case .mappedBase: return 1
        case .unverified: return 0
        }
    }
}
