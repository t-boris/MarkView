import Foundation

/// The diff's files by their base and head paths.
struct DiffIndex {
    private var byOldPath: [String: UnifiedDiffFile] = [:]
    private var byNewPath: [String: UnifiedDiffFile] = [:]

    init(files: [UnifiedDiffFile]) {
        for file in files {
            if let oldPath = file.oldPath {
                byOldPath[oldPath] = file
            }
            if let newPath = file.newPath {
                byNewPath[newPath] = file
            }
        }
    }

    /// The changed file a citation of `path` refers to. When a path names one file before the change and
    /// another after it, the saved hash decides which.
    func file(for path: String, savedHash: String?, in revisions: PRRevisionFiles) -> UnifiedDiffFile? {
        let oldMatch = byOldPath[path]
        let newMatch = byNewPath[path]
        if let oldMatch, let newMatch, oldMatch != newMatch, let savedHash {
            if revisions.base[path]?.sha256 == savedHash {
                return oldMatch
            }
            if revisions.head[path]?.sha256 == savedHash {
                return newMatch
            }
        }
        return oldMatch ?? newMatch
    }
}

/// Where a changed file's diff touches a verified citation.
extension UnifiedDiffFile {
    func impactLocations(of verification: CitationVerification) -> [WorkflowImpactHit.DiffLocation] {
        if isDeleted, let baseRange = verification.baseRange {
            return [wholeFileLocation(baseRange, deleted: true)]
        }
        if isAdded, let headRange = verification.headRange {
            return [wholeFileLocation(headRange, deleted: false)]
        }

        switch verification.verification {
        case .verifiedBase, .mappedBase, .verifiedBoth:
            guard let baseRange = verification.baseRange else { return [] }
            return changeBlocks.filter { $0.overlapsBaseRange(baseRange) }.map { block in
                let line = block.addedHeadLines?.lowerBound ?? block.headAnchorLine
                let endLine = block.addedHeadLines?.upperBound ?? block.headAnchorEndLine
                return location(of: block, lines: line...endLine)
            }
        case .verifiedHead, .mappedHead:
            guard let headRange = verification.headRange else { return [] }
            return changeBlocks.filter { $0.overlapsHeadRange(headRange) }.map { block in
                if let added = block.addedHeadLines, added.overlaps(headRange) {
                    return location(of: block, lines: added.clamped(to: headRange))
                }
                return location(of: block, lines: block.headAnchorLine...block.headAnchorEndLine)
            }
        case .unverified:
            return []
        }
    }

    private var changeBlocks: [UnifiedDiffChangeBlock] { hunks.flatMap(\.changeBlocks) }

    /// The location of a cited range in a file the diff adds or deletes as a whole.
    private func wholeFileLocation(_ range: ClosedRange<Int>, deleted: Bool) -> WorkflowImpactHit.DiffLocation {
        WorkflowImpactHit.DiffLocation(
            path: path,
            lines: range,
            baseLines: deleted ? range : nil,
            hunkHeader: hunks.first?.header,
            deleted: deleted
        )
    }

    private func location(of block: UnifiedDiffChangeBlock, lines: ClosedRange<Int>) -> WorkflowImpactHit.DiffLocation {
        WorkflowImpactHit.DiffLocation(
            path: path,
            lines: lines,
            baseLines: block.deletedBaseLines,
            hunkHeader: block.hunkHeader,
            deleted: false
        )
    }
}
