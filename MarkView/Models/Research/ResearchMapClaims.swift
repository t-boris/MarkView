import Foundation

// MARK: - Evidence and its verification
extension ResearchMap {
    /// Evidence as the existing research verifies it: a [Project fact] must cite a repository file that
    /// exists and an [External fact] a URL; otherwise it becomes an [AI inference] with a note.
    static func verified(label: Label, text: String, source: String, pathExists: (String) -> Bool) -> Evidence {
        let text = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        let source = source.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        let checked = ResearchDocument.checkedFinding("[\(label.rawValue)] \(text) \(source)", pathExists: pathExists)
        guard checked.relabelled else { return Evidence(label: label, text: text, source: source) }
        let marker = "*(labelled as inference: "
        let note = checked.text.range(of: marker, options: .backwards).map {
            String(checked.text[$0.upperBound...].dropLast(2))
        } ?? "unverified"
        return Evidence(label: .aiInference, text: "\(text) (labelled as inference: \(note))", source: source)
    }

    /// Content-aware evidence verification (REQ-008): checks cited repository line bounds, cited backticked
    /// symbols against actual file content, and web-search permission/availability.
    static func verifiedContent(_ evidence: Evidence, root: URL?, pathExists: (String) -> Bool, webAllowed: Bool) -> Evidence {
        let base = verified(label: evidence.label, text: evidence.text, source: evidence.source, pathExists: pathExists)
        guard base.label == evidence.label else { return base }
        switch evidence.label {
        case .projectFact:
            guard let root else { return base }
            let locs = ResearchDocument.citedPathLocations("\(base.text) \(base.source)", pathExists: pathExists)
            let inspected = ResearchClaimVerifier.inspectProjectSources(claimText: base.text, locations: locs, root: root)
            if let failure = inspected.deterministicFailure {
                return Evidence(label: .aiInference, text: "\(base.text) (labelled as inference: \(failure))", source: base.source)
            }
            return base
        case .externalFact:
            if !webAllowed {
                return Evidence(label: .aiInference,
                                text: "\(base.text) (labelled as inference: web search was not permitted or available for this run)",
                                source: base.source)
            }
            return base
        case .aiInference, .openAssumption:
            return base
        }
    }

    /// One piece of evidence that waits for a content check, with its place in the map.
    private struct QueuedClaim {
        var nodeID: String
        var index: Int
        var evidence: Evidence

        var checkID: String { "\(nodeID):\(index)" }
    }

    /// What the run could reach, against which the cited sources of a claim are checked.
    private struct ClaimContext {
        var root: URL
        var webAllowed: Bool
        var urlsFetched: [String]
    }

    /// Collects claim-content verification checks for `[Project fact]` and `[External fact]` evidence across map nodes,
    /// sampling round-robin across top-level inquiry branches so every branch gets verified against source excerpts.
    func prepareClaimChecks(
        root: URL,
        pathExists: (String) -> Bool,
        webAllowed: Bool,
        urlsFetched: [String],
        maxChecks: Int = 18
    ) -> [ResearchClaimVerifier.ClaimCheck] {
        let queues = nodesByBranch().map(Self.claimQueue)
        let context = ClaimContext(root: root, webAllowed: webAllowed, urlsFetched: urlsFetched)
        var checks: [ResearchClaimVerifier.ClaimCheck] = []
        for turn in 0..<(queues.map(\.count).max() ?? 0) {
            for queue in queues where turn < queue.count {
                guard checks.count < maxChecks else { return checks }
                checks.append(Self.claimCheck(queue[turn], context: context, pathExists: pathExists))
            }
        }
        return checks
    }

    /// Nodes grouped by their top-level branch (direct child of root) so one deep branch cannot starve sibling
    /// branches; the groups are in the order the map first reaches them.
    private func nodesByBranch() -> [[Node]] {
        let rootID = root?.id ?? "n1"
        var branchOrder: [String] = []
        var byBranch: [String: [Node]] = [:]
        for node in nodes {
            let bucket = branchID(of: node, rootID: rootID)
            if byBranch[bucket] == nil { branchOrder.append(bucket) }
            byBranch[bucket, default: []].append(node)
        }
        return branchOrder.map { byBranch[$0] ?? [] }
    }

    private func branchID(of node: Node, rootID: String) -> String {
        guard node.id != rootID else { return rootID }
        var current = node
        var hops = 0
        while !current.parent.isEmpty, current.parent != rootID, hops < 10, let parent = self.node(current.parent) {
            current = parent
            hops += 1
        }
        return current.id
    }

    /// The factual evidence of one branch: the first finding of every node, then the second, and so on.
    private static func claimQueue(of bucket: [Node]) -> [QueuedClaim] {
        var items: [QueuedClaim] = []
        for index in 0..<(bucket.map(\.evidence.count).max() ?? 0) {
            for node in bucket where index < node.evidence.count {
                let evidence = node.evidence[index]
                if evidence.label == .projectFact || evidence.label == .externalFact {
                    items.append(QueuedClaim(nodeID: node.id, index: index, evidence: evidence))
                }
            }
        }
        return items
    }

    /// The check of one queued claim; the queue holds only project and external facts.
    private static func claimCheck(_ claim: QueuedClaim, context: ClaimContext,
                                   pathExists: (String) -> Bool) -> ResearchClaimVerifier.ClaimCheck {
        let evidence = claim.evidence
        let cited = "\(evidence.text) \(evidence.source)"
        guard evidence.label == .projectFact else {
            return externalClaimCheck(claim, urls: ResearchDocument.citedURLs(cited), context: context)
        }
        let locs = ResearchDocument.citedPathLocations(cited, pathExists: pathExists)
        let inspected = ResearchClaimVerifier.inspectProjectSources(claimText: evidence.text, locations: locs, root: context.root)
        return ResearchClaimVerifier.ClaimCheck(
            id: claim.checkID,
            label: .projectFact,
            claimText: evidence.text,
            sources: locs.map { loc in loc.line.map { line in "\(loc.path):\(line)" } ?? loc.path },
            excerpts: inspected.excerpts,
            deterministicFailure: inspected.deterministicFailure
        )
    }

    private static func externalClaimCheck(_ claim: QueuedClaim, urls: [String],
                                           context: ClaimContext) -> ResearchClaimVerifier.ClaimCheck {
        var excerpts = ""
        var failure: String?
        if context.webAllowed {
            let fetchedMatches = urls.filter { url in context.urlsFetched.contains { $0 == url || url.hasPrefix($0) || $0.hasPrefix(url) } }
            excerpts = fetchedMatches.isEmpty
                ? "Cited URL(s): \(urls.joined(separator: ", ")) (not directly logged as fetched in tool stream)"
                : "Fetched URL(s) confirmed in tool log: \(fetchedMatches.joined(separator: ", "))"
        } else {
            failure = "web search was not permitted or available for this run"
        }
        return ResearchClaimVerifier.ClaimCheck(id: claim.checkID, label: .externalFact, claimText: claim.evidence.text,
                                                sources: urls, excerpts: excerpts, deterministicFailure: failure)
    }

    /// Applies deterministic failures and content-verification verdicts to map node evidence in place.
    mutating func applyClaimVerdicts(checks: [ResearchClaimVerifier.ClaimCheck], verdicts: [ResearchClaimVerifier.Verdict]) {
        let deterministicByID = Dictionary(uniqueKeysWithValues: checks.compactMap { check in
            check.deterministicFailure.map { (check.id, $0) }
        })
        let verdictByID = Dictionary(uniqueKeysWithValues: verdicts.map { ($0.id, $0) })
        for nodeIndex in nodes.indices {
            let nodeID = nodes[nodeIndex].id
            for evIndex in nodes[nodeIndex].evidence.indices {
                let id = "\(nodeID):\(evIndex)"
                let current = nodes[nodeIndex].evidence[evIndex]
                guard current.label == .projectFact || current.label == .externalFact else { continue }
                let reason: String?
                if let failure = deterministicByID[id] {
                    reason = failure
                } else if let verdict = verdictByID[id], verdict.status.lowercased() == "unsupported" {
                    let text = verdict.reason.trimmingCharacters(in: .whitespacesAndNewlines)
                    reason = text.isEmpty ? "not supported by cited source content" : text
                } else {
                    reason = nil
                }
                if let reason, !current.text.contains("(labelled as inference:") {
                    nodes[nodeIndex].evidence[evIndex] = Evidence(
                        label: .aiInference,
                        text: "\(current.text) (labelled as inference: \(reason))",
                        source: current.source
                    )
                }
            }
        }
    }
}
