import Foundation

/// The breadth-first search from verified step ranges to the changed symbols of one revision (base or head).
struct StaticRevisionSearch {
    /// The most symbols visited for one step range.
    private static let maxVisitedPerStep = 200

    private let index: StaticSymbolIndex
    private let changedSymbols: [String: [WorkflowImpactHit.DiffLocation]]
    private var outgoingCache: [String: [(StaticEdgeCandidate, [StaticSymbol])]] = [:]

    /// Nil when the revision has no changed symbol to reach.
    init?(index: StaticSymbolIndex, otherIndex: StaticSymbolIndex?, parsedDiff: [UnifiedDiffFile], side: StaticDiffSide) {
        let changed = StaticChangedSymbols.map(
            index: index, otherIndex: otherIndex, parsedDiff: parsedDiff, side: side)
        guard !changed.isEmpty else { return nil }
        self.index = index
        self.changedSymbols = changed
    }

    /// One step range's search: what it has reached and what it still has to expand.
    private struct Frontier {
        let verified: VerifiedSourceRange
        let maxDepth: Int
        /// Symbols overlapping the cited step range itself are direct scope, not indirect hops.
        let seedIDs: Set<String>
        var visited = Set<String>()
        var queue: [(symbol: StaticSymbol, chain: [StaticChainLink])] = []

        var isFull: Bool { visited.count >= StaticRevisionSearch.maxVisitedPerStep }

        mutating func claim(_ target: StaticSymbol) -> Bool {
            guard !seedIDs.contains(target.id), !visited.contains(target.id), !isFull else { return false }
            visited.insert(target.id)
            return true
        }
    }

    /// Where a link of a chain starts.
    private struct Origin {
        let symbol: String
        let path: String
        var chain: [StaticChainLink] = []
    }

    mutating func trace(
        _ verified: VerifiedSourceRange,
        from path: String,
        range: ClosedRange<Int>,
        maxDepth: Int,
        into hits: inout StaticIndirectHitCollector
    ) {
        guard let file = StaticFileContext(index: index, path: path) else { return }
        var frontier = Frontier(
            verified: verified,
            maxDepth: maxDepth,
            seedIDs: Set(
                file.symbols
                    .filter { $0.kind != .type && ($0.startLine...$0.endLine).overlaps(range) }
                    .map(\.id)
            )
        )
        seed(&frontier, file: file, range: range, hits: &hits)
        expand(&frontier, hits: &hits)
    }

    /// Seeds the search with depth-1 hops strictly from the step range.
    private func seed(
        _ frontier: inout Frontier,
        file: StaticFileContext,
        range: ClosedRange<Int>,
        hits: inout StaticIndirectHitCollector
    ) {
        let fallbackScope = StaticLocalBindingExtractor.extract(
            strippedLines: file.strippedLines,
            language: file.language,
            scopeRange: range,
            signatureRange: nil,
            containerProperties: [:]
        )
        var scopes: [String: LocalScopeInfo] = [:]
        func scope(of symbol: StaticSymbol?) -> LocalScopeInfo {
            guard let symbol else { return fallbackScope }
            if let cached = scopes[symbol.id] { return cached }
            let info = file.localScope(of: symbol)
            scopes[symbol.id] = info
            return info
        }

        var filter = StaticCandidateFilter(skippedLines: file.imports.importLines)
        // Mask the headers of symbols whose declaration overlaps the range.
        for symbol in file.symbols where (symbol.startLine...symbol.signatureEndLine).overlaps(range) {
            file.maskSignature(of: symbol, into: &filter.maskedSignaturePrefixes) { range.contains($0) }
        }
        // Receivers typed in any scope overlapping the range, so that member references are extracted.
        filter.knownTypedReceivers = Set(fallbackScope.localTypes.keys)
        for symbol in file.symbols where (symbol.startLine...symbol.endLine).overlaps(range) {
            filter.knownTypedReceivers.formUnion(scope(of: symbol).localTypes.keys)
        }

        for candidate in file.candidates(in: range, filter: filter) {
            let enclosing = index.innermostSymbol(in: file.path, atLine: candidate.line)
            let caller = caller(of: enclosing, verified: frontier.verified)
            let targets = file.targets(
                of: candidate, enclosing: enclosing, container: caller.container, scope: scope(of: enclosing))
            let origin = Origin(symbol: caller.name, path: file.path)
            for target in targets {
                follow(candidate, to: target, from: origin, in: &frontier, hits: &hits)
            }
        }
    }

    /// The name a seed link starts from, and the container its candidate is resolved in.
    private func caller(
        of enclosing: StaticSymbol?, verified: VerifiedSourceRange
    ) -> (name: String, container: String?) {
        if let enclosing, enclosing.kind != .type {
            return (enclosing.qualifiedName, enclosing.container)
        }
        if let step = verified.stepSymbol?.trimmingCharacters(in: .whitespacesAndNewlines), !step.isEmpty {
            return (step, enclosing?.qualifiedName)
        }
        if let enclosing {
            return (enclosing.qualifiedName, enclosing.qualifiedName)
        }
        return (verified.stepTitle, nil)
    }

    /// Expands the queue up to the depth limit.
    private mutating func expand(_ frontier: inout Frontier, hits: inout StaticIndirectHitCollector) {
        var next = 0
        while next < frontier.queue.count && !frontier.isFull {
            let current = frontier.queue[next]
            next += 1
            let origin = Origin(symbol: current.symbol.qualifiedName, path: current.symbol.path, chain: current.chain)
            for (candidate, targets) in outgoingEdges(of: current.symbol) {
                for target in targets {
                    follow(candidate, to: target, from: origin, in: &frontier, hits: &hits)
                }
            }
        }
    }

    /// Records the hop to a symbol not reached before, reports the changes it leads to and queues it.
    private func follow(
        _ candidate: StaticEdgeCandidate,
        to target: StaticSymbol,
        from origin: Origin,
        in frontier: inout Frontier,
        hits: inout StaticIndirectHitCollector
    ) {
        guard frontier.claim(target) else { return }
        let link = StaticChainLink(
            from: CodeSymbolLocation(symbol: origin.symbol, path: origin.path, line: candidate.line),
            to: CodeSymbolLocation(symbol: target.qualifiedName, path: target.path, line: target.startLine),
            kind: candidate.kind,
            expression: candidate.expression
        )
        let chain = origin.chain + [link]
        for diff in changedSymbols[target.id] ?? [] {
            hits.consider(verified: frontier.verified, target: target, chain: chain, diff: diff)
        }
        if chain.count < frontier.maxDepth {
            frontier.queue.append((target, chain))
        }
    }

    private mutating func outgoingEdges(of symbol: StaticSymbol) -> [(StaticEdgeCandidate, [StaticSymbol])] {
        if let cached = outgoingCache[symbol.id] {
            return cached
        }
        let edges = StaticFileContext(index: index, path: symbol.path)?.outgoingEdges(of: symbol) ?? []
        outgoingCache[symbol.id] = edges
        return edges
    }
}
