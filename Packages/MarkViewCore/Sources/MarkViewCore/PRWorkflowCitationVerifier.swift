import Foundation

/// A saved citation placed in the pull request: the hash it was saved with and its paths on both sides.
struct CitedFile {
    let source: ProcessGraph.Source
    let savedHash: String?
    let basePath: String?
    let headPath: String?
}

/// What checking a citation against the revisions established, and where its lines are on each side.
struct CitationVerification {
    let verification: WorkflowImpactHit.SourceVerification
    let isStale: Bool
    let evidenceNote: String?
    let baseRange: ClosedRange<Int>?
    let headRange: ClosedRange<Int>?
    let gapReason: String?
    let staleReason: String?

    /// A verified citation; a stale one gives its note as the reason.
    private static func verified(
        _ verification: WorkflowImpactHit.SourceVerification,
        base: ClosedRange<Int>?,
        head: ClosedRange<Int>?,
        note: String? = nil,
        isStale: Bool = false
    ) -> CitationVerification {
        CitationVerification(
            verification: verification, isStale: isStale, evidenceNote: note,
            baseRange: base, headRange: head, gapReason: nil, staleReason: isStale ? note : nil
        )
    }

    private static func unverified(_ reason: String) -> CitationVerification {
        CitationVerification(
            verification: .unverified, isStale: true, evidenceNote: reason,
            baseRange: nil, headRange: nil, gapReason: reason, staleReason: reason
        )
    }

    /// Checks `cited` against the base, the head and, failing both, the revision it was saved from.
    static func verify(_ cited: CitedFile, in revisions: PRRevisionFiles) -> CitationVerification {
        guard revisions.available else {
            return unverified("PR base and head revisions are unavailable (patch-only diff).")
        }
        let source = cited.source
        guard source.line >= 1, source.endLine >= source.line else {
            return unverified("Saved workflow citation has an invalid line range (\(source.line)-\(source.endLine)).")
        }
        guard let savedHash = cited.savedHash else {
            return unverified("Saved workflow citation has no source hash for verification.")
        }

        let savedRange = source.line...source.endLine
        let base = cited.basePath.flatMap { revisions.base[$0] }
        let head = cited.headPath.flatMap { revisions.head[$0] }
        let baseExact = matchesExactRevision(base, hash: savedHash, range: savedRange)
        let headExact = matchesExactRevision(head, hash: savedHash, range: savedRange)

        switch (baseExact, headExact) {
        case (true, true):
            return verified(.verifiedBoth, base: savedRange, head: savedRange)
        case (true, false):
            return verifiedInBase(savedRange, savedHash: savedHash, base: base, head: head)
        case (false, true):
            return verified(.verifiedHead, base: map(savedRange, from: head, to: base), head: savedRange)
        case (false, false):
            guard let origin = originContent(of: cited, savedRange: savedRange, in: revisions) else {
                return unverified("Saved source file hash does not match PR base or head and original revision is unavailable.")
            }
            return mapped(savedRange, from: origin, base: base, head: head)
        }
    }

    private static func verifiedInBase(
        _ savedRange: ClosedRange<Int>,
        savedHash: String,
        base: RevisionFileContent?,
        head: RevisionFileContent?
    ) -> CitationVerification {
        let note = head == nil
            ? "Verified against PR base; file deleted in PR head."
            : "Verified against PR base; file changed in PR head."
        return verified(
            .verifiedBase, base: savedRange, head: map(savedRange, from: base, to: head),
            note: note, isStale: head == nil || head?.sha256 != savedHash
        )
    }

    /// Neither side matches the saved hash verbatim: move the range from the saved revision when that is reliable.
    private static func mapped(
        _ savedRange: ClosedRange<Int>,
        from origin: RevisionFileContent,
        base: RevisionFileContent?,
        head: RevisionFileContent?
    ) -> CitationVerification {
        let mappedBase = map(savedRange, from: origin, to: base)
        let mappedHead = map(savedRange, from: origin, to: head)

        if let mappedBase {
            let note = "Stale source evidence: reliably mapped from saved revision to PR base across line movement."
            return verified(.mappedBase, base: mappedBase, head: mappedHead, note: note, isStale: true)
        }
        if let mappedHead {
            let note = "Stale source evidence: reliably mapped from saved revision to PR head across line movement."
            return verified(.mappedHead, base: nil, head: mappedHead, note: note, isStale: true)
        }
        return unverified("Saved source range could not be reliably mapped to PR base or head after code changes.")
    }

    private static func map(
        _ range: ClosedRange<Int>,
        from origin: RevisionFileContent?,
        to target: RevisionFileContent?
    ) -> ClosedRange<Int>? {
        guard let origin, let target else { return nil }
        return LineRangeMapper.mapRange(range, from: origin.lines, to: target.lines)?.range
    }

    private static func matchesExactRevision(
        _ content: RevisionFileContent?,
        hash: String,
        range: ClosedRange<Int>
    ) -> Bool {
        guard let content else { return false }
        return content.sha256 == hash
            && range.lowerBound >= 1
            && range.upperBound <= content.lines.count
    }

    private static func originContent(
        of cited: CitedFile,
        savedRange: ClosedRange<Int>,
        in revisions: PRRevisionFiles
    ) -> RevisionFileContent? {
        guard let savedHash = cited.savedHash else { return nil }
        let candidatePaths = [cited.source.path, cited.basePath, cited.headPath].compactMap { $0 }
        for path in candidatePaths {
            if let candidate = revisions.originByPathAndHash[path]?[savedHash],
               matchesExactRevision(candidate, hash: savedHash, range: savedRange) {
                return candidate
            }
        }
        return nil
    }
}
