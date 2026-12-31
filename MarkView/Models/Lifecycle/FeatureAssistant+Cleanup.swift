
/// Shrinking a specification that grew: merging requirements and marking what no longer applies.
extension FeatureAssistant {
    /// Merge overlapping requirements into a small set (spec grew too large). The merged ones stay
    /// as files with status "superseded" and a link to the requirement that replaces them.
    func consolidateRequirements(_ slug: String) async {
        preparing.insert("consolidate:" + slug)
        defer { preparing.remove("consolidate:" + slug) }
        guard let feature = store.feature(slug) else { return }
        let active = feature.activeRequirements
        guard active.count > 3 else { return }
        let prompt = Self.consolidationPrompt(feature, active: active)
        let item = Self.object(["title": Self.string, "statement": Self.string,
                                "req_type": ["type": "string", "enum": FeatureVocabulary.requirementTypes],
                                "acceptance_criteria": Self.strings, "merges": Self.strings])
        let schema = Self.object(["requirements": Self.array(item), "dropped": Self.strings])
        guard let result = await run("consolidate:" + slug, as: .consolidate, for: .feature(slug), prompt: prompt, schema: schema, options: AskOptions(timeout: 1200)),
              let object = result.structured as? [String: Any] else { return }
        applyConsolidation(object, of: active, in: feature)
    }

    private static func consolidationPrompt(_ feature: Feature, active: [FeatureObject]) -> String {
        let target = max(8, min(30, active.count / 5))
        var list = ""
        for r in active {
            let criteria = r.acceptanceCriteria.prefix(6).map { "  - \($0.text)" }.joined(separator: "\n")
            list += "### \(r.id) [\(r.status)] \(r.title)\n\(r.section("Statement").prefix(500))\n\(criteria)\n\n"
        }
        return """
        # Feature: \(feature.title)

        \(feature.overviewBody.prefix(4_000))

        ## Its \(active.count) requirements

        \(list.prefix(180_000))

        Task: the specification has grown far too large and repetitive. Rewrite it as at most \(target) \
        requirements that together keep every real, in-scope need: merge duplicates, refinements and \
        splits of the same need into one requirement with complete acceptance criteria; drop what is an \
        implementation detail or out of the feature's scope. For every new requirement list the ids it \
        replaces (merges). Every old id should appear in exactly one merges list, or in dropped.
        """
    }

    /// Writes the merged requirements and marks the old ones superseded or rejected.
    private func applyConsolidation(_ object: [String: Any], of active: [FeatureObject], in feature: Feature) {
        let slug = feature.slug
        let activeIDs = Set(active.map(\.id))
        var replacedBy: [String: String] = [:]
        var created = 0
        for r in object["requirements"] as? [[String: Any]] ?? [] {
            let merges = (r["merges"] as? [String] ?? []).filter(activeIDs.contains)
            let decisions = Array(Set(merges.flatMap { feature.object($0)?.front.strings("decisions") ?? [] })).sorted()
            guard let new = makeRequirement(r, in: slug, sources: merges, decisions: decisions,
                                            provenance: "Consolidated from \(merges.count) requirements") else { continue }
            created += 1
            for old in merges { replacedBy[old] = new.id }
        }
        let dropped = (object["dropped"] as? [String] ?? []).filter { activeIDs.contains($0) && replacedBy[$0] == nil }
        store.updateMany(Array(replacedBy.keys) + dropped, in: slug) { id, front, _ in
            if let by = replacedBy[id] {
                front.set("status", "superseded")
                front.set("superseded_by", by)
            } else {
                front.set("status", "rejected")
                front.set("rejected_reason", "Dropped in consolidation (detail or out of scope)")
            }
        }
        results.insert(FeatureResult(title: "Requirements consolidated",
                                     text: "\(active.count) → \(created) requirements; \(replacedBy.count) merged, \(dropped.count) dropped. The old files stay (status superseded / rejected) for history.",
                                     pending: false, feature: slug), at: 0)
    }

    /// A decision that no longer applies: why, and the decision that replaces it (may be empty).
    private struct OutdatedDecision {
        let reason: String
        let replacedBy: String
    }

    /// "Find outdated": decisions and open findings written against an older specification (before a
    /// consolidation) that no longer apply are marked — decisions superseded, findings dismissed — so
    /// the cleanup can remove them. Returns (decisions, findings) marked, nil when it failed.
    @discardableResult
    func markOutdated(_ slug: String) async -> (decisions: Int, findings: Int)? {
        let key = "outdated:" + slug
        preparing.insert(key)
        defer { preparing.remove(key) }
        guard let feature = store.feature(slug) else { return nil }
        let decisions = feature.list(.decision).filter { $0.status == "accepted" || $0.status == "proposed" }
        let findings = feature.list(.finding).filter { !$0.isClosed }
        guard !decisions.isEmpty || !findings.isEmpty else { return (0, 0) }
        let prompt = Self.outdatedPrompt(feature, decisions: decisions, findings: findings)
        let decisionItem = Self.object(["id": Self.string, "reason": Self.string, "replaced_by": Self.string])
        let findingItem = Self.object(["id": Self.string, "reason": Self.string])
        let schema = Self.object(["decisions": Self.array(decisionItem), "findings": Self.array(findingItem)])
        guard let object = await structured(key, as: .outdated, for: .feature(slug), prompt: prompt, schema: schema, options: AskOptions(timeout: 1200)) else { return nil }
        let outdatedDecisions = Self.outdatedDecisions(object, among: Set(decisions.map(\.id)))
        let outdatedFindings = Self.outdatedFindings(object, among: Set(findings.map(\.id)))
        markSuperseded(outdatedDecisions, dismissed: outdatedFindings, known: Set(decisions.map(\.id)), in: slug)
        return (outdatedDecisions.count, outdatedFindings.count)
    }

    private static func outdatedPrompt(_ feature: Feature, decisions: [FeatureObject], findings: [FeatureObject]) -> String {
        let requirements = feature.activeRequirements.map { r in
            "### \(r.id) \(r.title)\n\(r.section("Statement").prefix(800))\n"
                + r.acceptanceCriteria.prefix(8).map { "- \($0.text)" }.joined(separator: "\n")
        }.joined(separator: "\n\n")
        let decisionList = decisions.map { "- \($0.id) [\($0.status)] \($0.title): \($0.section("Decision").prefix(300))" }.joined(separator: "\n")
        let findingList = findings.map { "- \($0.id) refs \($0.front.strings("refs").joined(separator: ",")): \($0.title). \($0.section("Finding").prefix(300))" }.joined(separator: "\n")
        return """
        # Feature: \(feature.title)

        \(feature.overviewBody.prefix(3_000))

        ## Current requirements
        \(requirements.prefix(60_000))

        ## Decisions
        \(decisionList.prefix(60_000))

        ## Open review findings
        \(findingList.prefix(40_000))

        Task: the specification was consolidated, so many decisions and findings were written against \
        older requirements. List the decisions that no longer apply to the current specification — \
        replaced by a later decision (give its id in replaced_by), about scope that was removed, or \
        contradicted by the current requirements — and the open findings that no longer apply — already \
        settled by the current requirement text, or about content that is gone. Give a short reason for \
        each. Keep everything that still matters to the current specification; when in doubt, keep it.
        """
    }

    private static func outdatedDecisions(_ object: [String: Any], among ids: Set<String>) -> [String: OutdatedDecision] {
        var outdated: [String: OutdatedDecision] = [:]
        for item in object["decisions"] as? [[String: Any]] ?? [] {
            guard let id = item["id"] as? String, ids.contains(id) else { continue }
            outdated[id] = OutdatedDecision(reason: item["reason"] as? String ?? "", replacedBy: item["replaced_by"] as? String ?? "")
        }
        return outdated
    }

    /// Finding id → why it no longer applies.
    private static func outdatedFindings(_ object: [String: Any], among ids: Set<String>) -> [String: String] {
        var outdated: [String: String] = [:]
        for item in object["findings"] as? [[String: Any]] ?? [] {
            guard let id = item["id"] as? String, ids.contains(id) else { continue }
            outdated[id] = item["reason"] as? String ?? ""
        }
        return outdated
    }

    private func markSuperseded(_ decisions: [String: OutdatedDecision], dismissed findings: [String: String],
                                known: Set<String>, in slug: String) {
        store.updateMany(Array(decisions.keys) + Array(findings.keys), in: slug) { id, front, _ in
            if let entry = decisions[id] {
                front.set("status", "superseded")
                // Only a decision that stays can replace this one.
                if known.contains(entry.replacedBy), decisions[entry.replacedBy] == nil, entry.replacedBy != id {
                    front.set("superseded_by", entry.replacedBy)
                }
                front.set("outdated_reason", entry.reason)
            } else if let reason = findings[id] {
                front.set("status", "dismissed")
                front.set("dismissed_reason", reason)
            }
        }
    }
}
