import Foundation

/// Which revision of a pull request diff is being read.
enum StaticDiffSide {
    case base
    case head

    /// The path the diffed file has in this revision, if it exists there.
    func path(of file: UnifiedDiffFile) -> String? {
        switch self {
        case .base: return file.oldPath ?? (file.isAdded ? nil : file.path)
        case .head: return file.newPath ?? (file.isDeleted ? nil : file.path)
        }
    }

    func otherPath(of file: UnifiedDiffFile) -> String? {
        self == .base ? file.newPath : file.oldPath
    }

    /// True when the file exists only in this revision, so all of it is changed.
    func holdsWholeChange(_ file: UnifiedDiffFile) -> Bool {
        self == .base ? file.isDeleted : file.isAdded
    }

    func overlaps(_ block: UnifiedDiffChangeBlock, _ range: ClosedRange<Int>) -> Bool {
        self == .base ? block.overlapsBaseRange(range) : block.overlapsHeadRange(range)
    }

    /// The lines of this revision that the block removes or adds.
    func changedLines(in block: UnifiedDiffChangeBlock) -> ClosedRange<Int>? {
        self == .base ? block.deletedBaseLines : block.addedHeadLines
    }

    func oppositeChangedLines(in block: UnifiedDiffChangeBlock) -> ClosedRange<Int>? {
        self == .base ? block.addedHeadLines : block.deletedBaseLines
    }

    /// True when the point between the block's neighbouring lines lies inside `symbol`.
    func isPoint(of block: UnifiedDiffChangeBlock, inside symbol: StaticSymbol) -> Bool {
        let previous = self == .base ? block.prevOldLine : block.prevNewLine
        let next = self == .base ? block.nextOldLine : block.nextNewLine
        return previous >= symbol.startLine && next <= symbol.endLine
    }
}

/// Maps the changes of a diff to the symbols of one revision: symbol ID -> where it changed.
struct StaticChangedSymbols {
    private let side: StaticDiffSide
    private var locations: [String: [WorkflowImpactHit.DiffLocation]] = [:]

    private init(side: StaticDiffSide) {
        self.side = side
    }

    static func map(
        index: StaticSymbolIndex,
        otherIndex: StaticSymbolIndex?,
        parsedDiff: [UnifiedDiffFile],
        side: StaticDiffSide
    ) -> [String: [WorkflowImpactHit.DiffLocation]] {
        var changed = StaticChangedSymbols(side: side)
        for file in parsedDiff {
            guard let path = side.path(of: file), !path.isEmpty else { continue }
            let symbols = index.symbols(in: path)
            guard !symbols.isEmpty else { continue }
            if side.holdsWholeChange(file) {
                changed.markWholeFile(file, symbols: symbols)
            } else {
                let otherSymbols = side.otherPath(of: file).flatMap { otherIndex?.symbols(in: $0) } ?? []
                changed.markBlocks(of: file, symbols: symbols, otherSymbols: otherSymbols)
            }
        }
        return changed.locations
    }

    private mutating func append(_ location: WorkflowImpactHit.DiffLocation, for symbolID: String) {
        var existing = locations[symbolID] ?? []
        if !existing.contains(location) {
            existing.append(location)
            locations[symbolID] = existing
        }
    }

    /// A file deleted (base) or added (head) as a whole: every symbol in it is changed.
    private mutating func markWholeFile(_ file: UnifiedDiffFile, symbols: [StaticSymbol]) {
        let firstHunkHeader = file.hunks.first?.header
        let isBase = side == .base
        for symbol in symbols {
            let matchingHunk = file.hunks.first { hunk in
                hunk.changeBlocks.contains { side.overlaps($0, symbol.startLine...symbol.endLine) }
            }
            append(WorkflowImpactHit.DiffLocation(
                path: file.path,
                lines: symbol.startLine...symbol.endLine,
                baseLines: isBase ? symbol.startLine...symbol.endLine : nil,
                hunkHeader: matchingHunk?.header ?? firstHunkHeader,
                deleted: isBase
            ), for: symbol.id)
        }
    }

    private mutating func markBlocks(of file: UnifiedDiffFile, symbols: [StaticSymbol], otherSymbols: [StaticSymbol]) {
        let members = symbols.filter { $0.kind != .type }
        let types = symbols.filter { $0.kind == .type }
        let otherMembers = otherSymbols.filter { $0.kind != .type }

        for block in file.hunks.flatMap(\.changeBlocks) {
            let location = diffLocation(of: block, in: file)

            // 1. All overlapping callable and property symbols.
            for symbol in members where side.overlaps(block, symbol.startLine...symbol.endLine) {
                append(location, for: symbol.id)
            }

            // 2. A `.type` container only if the change hits type-level lines strictly outside all
            //    child member symbols (e.g., an enum case or a struct field).
            for type in types where side.overlaps(block, type.startLine...type.endLine) {
                let children = symbols.filter {
                    $0.id != type.id && $0.startLine >= type.startLine && $0.endLine <= type.endLine
                }
                if touchesOwnLines(block, of: type, children: children, otherMembers: otherMembers) {
                    append(location, for: type.id)
                }
            }
        }
    }

    private func diffLocation(
        of block: UnifiedDiffChangeBlock, in file: UnifiedDiffFile
    ) -> WorkflowImpactHit.DiffLocation {
        if file.isDeleted {
            let baseStart = block.deletedBaseLines?.lowerBound ?? 1
            let baseEnd = block.deletedBaseLines?.upperBound ?? baseStart
            return WorkflowImpactHit.DiffLocation(
                path: file.path,
                lines: baseStart...baseEnd,
                baseLines: baseStart...baseEnd,
                hunkHeader: block.hunkHeader,
                deleted: true
            )
        }
        return WorkflowImpactHit.DiffLocation(
            path: file.path,
            lines: block.headAnchorLine...block.headAnchorEndLine,
            baseLines: block.deletedBaseLines,
            hunkHeader: block.hunkHeader,
            deleted: block.addedHeadLines == nil && block.deletedBaseLines != nil
        )
    }

    private func touchesOwnLines(
        _ block: UnifiedDiffChangeBlock,
        of type: StaticSymbol,
        children: [StaticSymbol],
        otherMembers: [StaticSymbol]
    ) -> Bool {
        if let changed = side.changedLines(in: block) {
            let low = max(type.startLine, changed.lowerBound)
            let high = min(type.endLine, changed.upperBound)
            guard low <= high else { return false }
            return (low...high).contains { line in
                !children.contains { $0.startLine <= line && line <= $0.endLine }
            }
        }

        // A pure insertion (base side) or pure deletion (head side).
        // If its point is strictly inside a child symbol, that child owns it.
        if children.contains(where: { side.isPoint(of: block, inside: $0) }) { return false }
        return !isCoveredByWholeCallables(side.oppositeChangedLines(in: block), otherMembers: otherMembers)
    }

    /// Adding or deleting a whole method inside a class does not change the class itself.
    private func isCoveredByWholeCallables(_ lines: ClosedRange<Int>?, otherMembers: [StaticSymbol]) -> Bool {
        guard let lines, !otherMembers.isEmpty else { return false }
        return lines.allSatisfy { line in
            otherMembers.contains {
                ($0.kind == .method || $0.kind == .function) && $0.startLine <= line && line <= $0.endLine
            }
        }
    }
}
