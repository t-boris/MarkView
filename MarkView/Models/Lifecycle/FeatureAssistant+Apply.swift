#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Writing what was settled into the requirements and the overview.
extension FeatureAssistant {
    // MARK: - Apply settlements

    /// Write what was settled and not yet applied (`Feature.settlementsToApply`: decisions, and
    /// findings resolved by their text alone) into the requirements it changes, so the
    /// specification states what was decided (BUG-023). Without this, a resolved finding leaves
    /// the requirement text as it was, and the next review reports the requirement contradicting
    /// the resolution — every resolution produced the next finding.
    /// Two steps: one call maps each settlement to the requirements it changes, then each of those
    /// requirements is rewritten on its own (one requirement with its settlements in one call misses
    /// less than the whole specification at once). The settlements are marked `applied` once every
    /// rewrite is written; a failed call leaves them pending for the next resolution or review.
    /// One apply at a time per feature: a caller waits for a running one and then applies what is
    /// still pending, so a review never reads requirements half-way through being rewritten (BUG-024:
    /// a review started during the apply of a resolution reported the old text).
    @discardableResult
    func applyDecisions(_ slug: String) async -> ApplyOutcome {
        while let running = applying[slug] { _ = await running.value }
        let task = Task {
            let outcome = await self.applyPending(slug)
            self.applying[slug] = nil
            return outcome
        }
        applying[slug] = task
        return await task.value
    }

    /// One document an apply rewrites, with the settlements to write into it.
    private enum Rewrite: Sendable {
        case requirement(FeatureObject, settlements: [String])
        case overview(settlements: [String])
    }

    /// What was written (nil when nothing was) and whether the call succeeded.
    private typealias RewriteOutcome = (written: String?, ok: Bool)

    private func applyPending(_ slug: String) async -> ApplyOutcome {
        let key = "apply:" + slug
        guard let feature = store.feature(slug) else { return ApplyOutcome() }
        let decisions = feature.settlementsToApply
        guard !decisions.isEmpty else { return ApplyOutcome() }
        preparing.insert(key)
        defer { preparing.remove(key) }
        let requirements = feature.activeRequirements
        guard let routed = await decisionTargets(feature, decisions: decisions, requirements: requirements) else { return ApplyOutcome(failed: true) }
        var rewrites = requirements.compactMap { requirement in
            routed.targets[requirement.id].map { Rewrite.requirement(requirement, settlements: $0) }
        }
        if let ids = routed.targets[Self.overviewTarget] { rewrites.append(.overview(settlements: ids)) }
        guard let outcomes = await rewriteAll(rewrites, with: decisions, in: feature), outcomes.allSatisfy(\.ok) else {
            return ApplyOutcome(failed: true)
        }
        let rewritten = outcomes.compactMap(\.written)
        markApplied(decisions, in: slug)
        if !rewritten.isEmpty {
            store.appendDiscussion(slug, speaker: "AI updated the requirements",
                                   text: "\(decisions.map(\.id).joined(separator: ", ")) written into "
                                       + rewritten.sorted().joined(separator: ", ") + ".")
            // A change of what the user sees is recorded and drawn into the preview before any hand-off (DEC-001, DEC-003).
            if routed.changesUI { await previewAfterSpecificationChange(slug) }
        }
        return ApplyOutcome(written: rewritten, previewHandled: routed.changesUI && !rewritten.isEmpty)
    }

    /// Every rewrite is one assistant process, a few at a time. None reads another's answer (each prompt has the overview and its
    /// requirement as they were before this apply) and each writes its own file, so the overview's rewrite runs among the
    /// requirements' ones. Nil when the rewrites were cancelled.
    private func rewriteAll(_ rewrites: [Rewrite], with decisions: [FeatureObject], in feature: Feature) async -> [RewriteOutcome]? {
        do {
            return try await SideBySide.map(rewrites, limit: 4, work: { @MainActor [weak self] rewrite -> RewriteOutcome in
                guard let self else { throw CancellationError() }
                return await self.apply(rewrite, with: decisions, in: feature)
            })
        } catch {
            AppLog.store.notice("Writing settlements into a specification was cancelled; they stay pending")
            return nil
        }
    }

    private func apply(_ rewrite: Rewrite, with decisions: [FeatureObject], in feature: Feature) async -> RewriteOutcome {
        switch rewrite {
        case .requirement(let requirement, let ids):
            let ok = await rewriteRequirement(requirement, with: decisions.filter { ids.contains($0.id) }, in: feature)
            return (ok ? requirement.id : nil, ok)
        case .overview(let ids):
            guard let edits = await rewriteOverview(feature, with: decisions.filter { ids.contains($0.id) }) else { return (nil, false) }
            return (edits > 0 ? "the overview" : nil, true)
        }
    }

    private func markApplied(_ decisions: [FeatureObject], in slug: String) {
        store.updateMany(decisions.map(\.id), in: slug) { _, front, _ in front.set("applied", FeatureStore.today) }
    }

    /// Which requirements each pending settlement changes (requirement id → settlement ids), and whether what was settled
    /// changes the UI the specification describes. Nil when the call failed.
    private func decisionTargets(_ feature: Feature, decisions: [FeatureObject],
                                 requirements: [FeatureObject]) async -> (targets: [String: [String]], changesUI: Bool)? {
        let requirementList = requirements.map { r in
            "### \(r.id) \(r.title)\n\(r.section("Statement").prefix(1_500))\n"
                + r.acceptanceCriteria.map { "- \($0.text)" }.joined(separator: "\n")
        }.joined(separator: "\n\n")
        let prompt = """
        # Feature: \(feature.title)

        ## \(Self.overviewTarget) (the feature overview)
        \(feature.overviewBody.prefix(12_000))

        ## Requirements
        \(requirementList.prefix(90_000))

        ## Settled after the requirements were written
        \(Self.settlementList(decisions).prefix(50_000))

        Task: for every settlement (decision or finding resolution), list the requirements whose statement \
        or acceptance criteria it changes, extends, narrows or contradicts — wherever the requirement text \
        does not already say what the settlement says — and \(Self.overviewTarget) when the overview states \
        something it changes (e.g. lists as open what is now decided). Be thorough: one may touch several; \
        one about an implementation detail no requirement states touches none. `id`: the settlement's id. \
        `changes_ui`: true when any settlement changes what a user would see compared with the specification above (a screen, \
        component, text, layout or visible state), false when they change only behaviour with no visible effect.
        """
        let item = Self.object(["id": Self.string, "requirements": Self.strings])
        guard let object = await structured("apply:" + feature.slug, as: .applyChanges, for: .feature(feature.slug), prompt: prompt,
                                            schema: Self.object(["changes": Self.array(item), "changes_ui": ["type": "boolean"]]),
                                            options: AskOptions(timeout: 600)) else { return nil }
        let requirementIDs = Set(requirements.map(\.id) + [Self.overviewTarget])
        let decisionIDs = Set(decisions.map(\.id))
        var targets: [String: [String]] = [:]
        for entry in object["changes"] as? [[String: Any]] ?? [] {
            guard let decision = entry["id"] as? String, decisionIDs.contains(decision) else { continue }
            for id in (entry["requirements"] as? [String] ?? []) where requirementIDs.contains(id) {
                targets[id, default: []].append(decision)
            }
        }
        return (targets, object["changes_ui"] as? Bool ?? false)
    }

    /// Rewrite one requirement so it states what `decisions` (decisions and finding resolutions)
    /// settled. False when the call failed.
    private func rewriteRequirement(_ requirement: FeatureObject, with decisions: [FeatureObject], in feature: Feature) async -> Bool {
        let prompt = """
        # Feature: \(feature.title)

        \(feature.overviewBody.prefix(3_000))

        ## Requirement \(requirement.id): \(requirement.title)

        \(requirement.body.prefix(12_000))

        ## Settled — write into it (oldest first)
        \(Self.settlementList(decisions).prefix(40_000))

        Task: rewrite \(requirement.id) so that its statement and acceptance criteria state everything settled \
        above for it — every rule, number, limit, owner and exception — and nothing in it contradicts it any \
        more. What was settled overrides the current requirement text, and a later settlement overrides an \
        earlier one where they disagree. Keep everything else in the requirement as \
        it is, in its language. Acceptance criteria: complete, testable, one per line.
        """
        let schema = Self.object(["statement": Self.string, "acceptance_criteria": Self.strings])
        guard let object = await structured("apply:" + requirement.id, as: .applyChanges, for: .feature(feature.slug), prompt: prompt, schema: schema,
                                            options: AskOptions(effort: "medium", timeout: 600)),
              let statement = object["statement"] as? String,
              !statement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let criteria = object["acceptance_criteria"] as? [String] ?? []
        // Links to decisions that no longer exist (deleted by hand) are dropped on the way.
        let known = Set(store.feature(feature.slug)?.list(.decision).map(\.id) ?? [])
        store.update(requirement.id, in: feature.slug) { front, body in
            // A criterion already checked off stays checked when its text is kept.
            let done = Set(FeatureObject.acceptanceCriteria(in: body).filter(\.done).map { $0.text.lowercased() })
            body = FeatureObject.replacingSection("Statement", in: body, with: statement)
            if !criteria.isEmpty {
                let lines = criteria.map { "- [\(done.contains($0.lowercased()) ? "x" : " ")] \($0)" }
                body = FeatureObject.replacingSection("Acceptance Criteria", in: body, with: lines.joined(separator: "\n"))
            }
            let ids = decisions.filter { $0.kind == .decision }.map(\.id)
            front.set("decisions", list: Array(Set(front.strings("decisions") + ids)).filter(known.contains).sorted())
        }
        return true
    }

    /// The routing id that stands for the feature overview.
    private static let overviewTarget = "OVERVIEW"

    /// Bring the overview in line with what was settled, by exact passage edits so the author's
    /// text stays as it is everywhere else. Returns the number of edits made; nil when the call failed.
    private func rewriteOverview(_ feature: Feature, with settlements: [FeatureObject]) async -> Int? {
        let prompt = """
        # Feature overview: \(feature.title)

        \(feature.overviewBody.prefix(30_000))

        ## Settled — the overview must not contradict it (oldest first)
        \(Self.settlementList(settlements).prefix(30_000))

        Task: the overview is the author's brief. Change only the passages that contradict what was \
        settled or present as open what is now decided; leave everything else exactly as it is, in its \
        language. Return edits: `find` is a passage copied verbatim from the overview (unique, long enough \
        to occur once), `replace` its new text. No edits when nothing contradicts.
        """
        let edit = Self.object(["find": Self.string, "replace": Self.string])
        guard let object = await structured("apply:overview:" + feature.slug, as: .applyChanges, for: .feature(feature.slug), prompt: prompt,
                                            schema: Self.object(["edits": Self.array(edit)]),
                                            options: AskOptions(effort: "medium", timeout: 600))
        else { return nil }
        let edits = (object["edits"] as? [[String: Any]] ?? []).compactMap { e -> (find: String, replace: String)? in
            guard let find = e["find"] as? String, let replace = e["replace"] as? String else { return nil }
            return (find, replace)
        }
        guard !edits.isEmpty else { return 0 }
        var applied = 0
        store.updateFeature(feature.slug) { _, body in
            let result = FeatureObject.applyingEdits(edits, to: body)
            body = result.text
            applied = result.applied
        }
        return applied
    }

    /// Settlements as the apply prompts list them, oldest first (by creation date, then id).
    private static func settlementList(_ items: [FeatureObject]) -> String {
        items.sorted { ($0.front.string("created"), $0.id) < ($1.front.string("created"), $1.id) }.map { item in
            if item.kind == .finding {
                return "### \(item.id) resolution of finding: \(item.title)\n\(item.section("Resolution").prefix(1_500))"
            }
            return "### \(item.id) [\(item.status)] \(item.title)\n"
                + "Decision: \(item.section("Decision").prefix(1_500))\nConsequences: \(item.section("Consequences").prefix(800))"
        }.joined(separator: "\n\n")
    }
}
