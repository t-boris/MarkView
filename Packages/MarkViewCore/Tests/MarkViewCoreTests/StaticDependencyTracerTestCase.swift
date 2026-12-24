import XCTest
@testable import MarkViewCore

/// The files of one scenario at the base and at the head revision, by path.
struct TraceSources {
    let base: [String: String]
    let head: [String: String]

    init(base: [String: String], head: [String: String]) {
        self.base = base
        self.head = head
    }

    /// The head revision is the base one with `changes` applied on top.
    init(base: [String: String], changes: [String: String]) {
        self.init(base: base, head: base.merging(changes) { _, changed in changed })
    }
}

/// Builders the tracer test classes share. It declares no tests of its own.
class StaticDependencyTracerTestCase: XCTestCase {

    func trace(
        _ sources: TraceSources,
        diff: [UnifiedDiffFile],
        from verified: VerifiedSourceRange,
        directHits: [WorkflowImpactHit] = []
    ) -> [WorkflowImpactHit] {
        StaticDependencyTracer.traceIndirectHits(
            verifiedRanges: [verified],
            parsedDiff: diff,
            revisions: PRRevisionFiles(base: revision(sources.base), head: revision(sources.head)),
            directHits: directHits
        )
    }

    private func revision(_ files: [String: String]) -> [String: RevisionFileContent] {
        Dictionary(uniqueKeysWithValues: files.map { ($0.key, RevisionFileContent(path: $0.key, text: $0.value)) })
    }

    /// A verified range of the checkout workflow's submit step, at the same place in both revisions.
    func makeVerifiedRange(
        stepSymbol: String? = "CheckoutFlow.submit",
        path: String,
        range: ClosedRange<Int>,
        verification: WorkflowImpactHit.SourceVerification = .verifiedBoth
    ) -> VerifiedSourceRange {
        VerifiedSourceRange(
            citation: WorkflowCitation(
                step: WorkflowStepRef(
                    workflow: WorkflowRef(id: "wf-checkout", title: "Checkout Flow"),
                    id: "step-submit", title: "Submit Order", symbol: stepSymbol
                ),
                source: ProcessGraph.Source(path: path, line: range.lowerBound, endLine: range.upperBound),
                assessment: CitationAssessment(verification: verification, isStale: false)
            ),
            base: RevisionSpan(path: path, range: range),
            head: RevisionSpan(path: path, range: range)
        )
    }

    /// A file in which one line was replaced; `nextLine` is the first unchanged line after it.
    func makeModifiedDiffFile(
        path: String,
        line: Int,
        nextLine: Int? = nil,
        hunkHeader: String = "@@ -1,10 +1,10 @@"
    ) -> UnifiedDiffFile {
        let block = replacement(of: line, nextLine: nextLine ?? line + 1, hunkHeader: hunkHeader)
        let hunk = UnifiedDiffHunk(
            old: .init(start: line, count: 1),
            new: .init(start: line, count: 1),
            header: hunkHeader,
            lines: [],
            changeBlocks: [block]
        )
        return modifiedFile(path: path, hunk: hunk)
    }

    /// A file of `fileLineCount` lines, shown as one hunk, in which each of `changedLines` was replaced.
    func makeModifiedDiffFile(path: String, changedLines: [Int], fileLineCount: Int) -> UnifiedDiffFile {
        let header = "@@ -1,\(fileLineCount) +1,\(fileLineCount) @@"
        let hunk = UnifiedDiffHunk(
            old: .init(start: 1, count: fileLineCount),
            new: .init(start: 1, count: fileLineCount),
            header: header,
            lines: [],
            changeBlocks: changedLines.map { replacement(of: $0, nextLine: $0 + 1, hunkHeader: header) }
        )
        return modifiedFile(path: path, hunk: hunk)
    }

    /// A file of `lineCount` lines that the head revision removed.
    func makeDeletedDiffFile(path: String, lineCount: Int) -> UnifiedDiffFile {
        let header = "@@ -1,\(lineCount) +0,0 @@"
        let block = UnifiedDiffChangeBlock(
            changed: .init(deletedBase: 1...lineCount, addedHead: nil),
            base: .init(previous: 0, next: Int.max),
            head: .init(previous: 0, next: Int.max),
            hunkHeader: header
        )
        let hunk = UnifiedDiffHunk(
            old: .init(start: 1, count: lineCount),
            new: .init(start: 0, count: 0),
            header: header,
            lines: [],
            changeBlocks: [block]
        )
        return UnifiedDiffFile(
            oldPath: path,
            newPath: nil,
            change: .init(isDeleted: true),
            hunks: [hunk]
        )
    }

    private func replacement(of line: Int, nextLine: Int, hunkHeader: String) -> UnifiedDiffChangeBlock {
        UnifiedDiffChangeBlock(
            changed: .init(deletedBase: line...line, addedHead: line...line),
            base: .init(previous: line - 1, next: nextLine),
            head: .init(previous: line - 1, next: nextLine),
            hunkHeader: hunkHeader
        )
    }

    private func modifiedFile(path: String, hunk: UnifiedDiffHunk) -> UnifiedDiffFile {
        UnifiedDiffFile(
            oldPath: path,
            newPath: path,
            change: .init(),
            hunks: [hunk]
        )
    }
}
