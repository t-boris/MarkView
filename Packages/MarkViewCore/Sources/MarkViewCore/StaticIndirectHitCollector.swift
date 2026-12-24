import Foundation

/// Gathers the indirect hits of a trace: none where a direct hit already is, and the shortest chain per target and change.
struct StaticIndirectHitCollector {
    private struct DirectKey: Hashable {
        let workflowID: String
        let stepID: String
        let path: String
        let line: Int
        let endLine: Int
    }

    private struct DedupKey: Hashable {
        let workflowID: String
        let stepID: String
        let targetQualifiedName: String
        let diffPath: String
        let diffLine: Int
    }

    private let directKeys: Set<DirectKey>
    private var bestByKey: [DedupKey: WorkflowImpactHit] = [:]

    init(directHits: [WorkflowImpactHit]) {
        directKeys = Set(directHits.map {
            DirectKey(
                workflowID: $0.workflowID,
                stepID: $0.stepID,
                path: $0.diff.path,
                line: $0.diff.line,
                endLine: $0.diff.endLine
            )
        })
    }

    mutating func consider(
        verified: VerifiedSourceRange,
        target: StaticSymbol,
        chain: [StaticChainLink],
        diff: WorkflowImpactHit.DiffLocation
    ) {
        guard isValidChain(chain) else { return }
        let directKey = DirectKey(
            workflowID: verified.workflowID,
            stepID: verified.stepID,
            path: diff.path,
            line: diff.line,
            endLine: diff.endLine
        )
        if directKeys.contains(directKey) { return }

        let key = DedupKey(
            workflowID: verified.workflowID,
            stepID: verified.stepID,
            targetQualifiedName: target.qualifiedName,
            diffPath: diff.path,
            diffLine: diff.line
        )
        if let existing = bestByKey[key], chain.count >= existing.chain.count { return }
        bestByKey[key] = hit(verified: verified, target: target, chain: chain, diff: diff)
    }

    var sortedHits: [WorkflowImpactHit] {
        bestByKey.values.sorted { lhs, rhs in
            if lhs.workflowTitle != rhs.workflowTitle { return lhs.workflowTitle < rhs.workflowTitle }
            if lhs.stepTitle != rhs.stepTitle { return lhs.stepTitle < rhs.stepTitle }
            if lhs.chain.count != rhs.chain.count { return lhs.chain.count < rhs.chain.count }
            if lhs.diff.path != rhs.diff.path { return lhs.diff.path < rhs.diff.path }
            if lhs.diff.line != rhs.diff.line { return lhs.diff.line < rhs.diff.line }
            if lhs.diff.endLine != rhs.diff.endLine { return lhs.diff.endLine < rhs.diff.endLine }
            if lhs.workflowID != rhs.workflowID { return lhs.workflowID < rhs.workflowID }
            if lhs.stepID != rhs.stepID { return lhs.stepID < rhs.stepID }
            return lhs.id < rhs.id
        }
    }

    private func hit(
        verified: VerifiedSourceRange,
        target: StaticSymbol,
        chain: [StaticChainLink],
        diff: WorkflowImpactHit.DiffLocation
    ) -> WorkflowImpactHit {
        WorkflowImpactHit(
            id: "indirect|\(verified.workflowID)|\(verified.stepID)|\(target.qualifiedName)|\(diff.path)|\(diff.line)|\(diff.endLine)",
            kind: .indirect,
            citation: verified.citation,
            diff: diff,
            trace: WorkflowImpactHit.Trace(chain: chain)
        )
    }

    private func isValidChain(_ chain: [StaticChainLink]) -> Bool {
        guard !chain.isEmpty else { return false }
        return chain.allSatisfy { link in
            !link.fromSymbol.isEmpty
                && !link.fromPath.isEmpty
                && link.fromLine > 0
                && !link.toSymbol.isEmpty
                && !link.toPath.isEmpty
                && link.toLine > 0
                && !link.expression.isEmpty
        }
    }
}
