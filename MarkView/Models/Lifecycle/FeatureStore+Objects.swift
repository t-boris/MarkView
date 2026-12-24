import Foundation
import MarkViewCore

/// Creating, changing and removing the objects of a feature, and the steps that change many of them.
/// What a new object file of a feature says.
struct FeatureObjectDraft {
    var title: String
    var fields: [(String, YAMLValue)] = []
    var body: String
    var provenance: String
}

/// The links other documents hold to objects that are being removed: they move to what replaced them, or go.
private struct DoomedLinks {
    static let listKeys = ["depends_on", "decisions", "sources", "blocking", "produces", "requirements", "questions",
                           "refs", "related", "supersedes"]
    static let scalarKeys = ["resolved_by", "superseded_by"]

    var ids: Set<String>
    /// old id → replacement, nil = removed
    var replacement: [String: String?]

    /// `owner`: the object holding the links; a merged requirement's sources would otherwise point at itself.
    func rewrite(_ links: [String], owner: String? = nil) -> [String] {
        var out: [String] = []
        for id in links {
            let mapped: String?
            if let entry = replacement[id] { mapped = entry } else { mapped = id }
            if let mapped, mapped != owner, !out.contains(mapped) { out.append(mapped) }
        }
        return out
    }

    func touches(_ object: FeatureObject) -> Bool {
        Self.listKeys.contains { !Set(object.front.strings($0)).isDisjoint(with: ids) }
            || Self.scalarKeys.contains { ids.contains(object.front.string($0)) }
    }

    func relink(_ front: inout FrontMatter, of owner: String) {
        for key in Self.listKeys where front[key] != nil {
            let old = front.strings(key)
            let new = rewrite(old, owner: owner)
            if new != old { front.set(key, list: new) }
        }
        for key in Self.scalarKeys where ids.contains(front.string(key)) {
            let mapped = replacement[front.string(key)] ?? nil
            front.set(key, mapped == owner ? nil : mapped)
        }
    }
}

extension FeatureStore {
    /// Create an object file; returns it.
    @discardableResult
    func create(_ kind: FeatureObjectKind, in slug: String, _ draft: FeatureObjectDraft) -> FeatureObject? {
        guard let feature = feature(slug) else { return nil }
        var id = feature.nextID(kind)
        let dir = feature.folder.appendingPathComponent(kind.folder)
        // Never over an existing file (another window, git, a copy made meanwhile).
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent(id + ".md").path) {
            let number = (Int(id.split(separator: "-").last ?? "") ?? 0) + 1
            id = String(format: "%@-%03d", kind.prefix, number)
        }
        var front = FrontMatter()
        front.set("type", kind.rawValue)
        front.set("id", id)
        front.set("feature", slug)
        front.set("title", draft.title)
        for (key, value) in draft.fields { front[key] = value }
        if front["status"] == nil {
            let initial: [FeatureObjectKind: String] = [.requirement: "draft", .question: "open", .decision: "proposed", .finding: "open"]
            if let status = initial[kind] { front.set("status", status) }
        }
        if [.question, .decision].contains(kind), front["owner"] == nil { front.set("owner", defaultOwner) }
        front.set("created", Self.today)
        front.set("provenance", draft.provenance)
        front.stampSchema()
        let url = dir.appendingPathComponent(id + ".md")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            // `create` fails instead of replacing a file that appeared meanwhile.
            try AtomicFile.create(front.join(body: draft.body), to: url)
        } catch {
            lastError = "Could not write \(id): \(error.localizedDescription)"
            return nil
        }
        reloadSync(slug)
        return self.feature(slug)?.object(id)
    }

    /// Change an object: read from disk now (the user may just have edited it), change,
    /// write. Front matter the app cannot rewrite without losing something is left alone.
    func update(_ id: String, in slug: String, _ change: (inout FrontMatter, inout String) -> Void) {
        guard let cached = feature(slug)?.object(id),
              var object = FeatureObject.load(kind: cached.kind, url: cached.url) else { return }
        guard object.front.isLossless else {
            lastError = "\(id) has YAML the app cannot rewrite safely (comments or unusual structure) — change it in the editor."
            return
        }
        change(&object.front, &object.body)
        object.front.set("updated", Self.today)
        do { try object.front.writeFile(body: object.body, to: object.url) } catch {
            lastError = "Could not save \(id): \(error.localizedDescription)"
        }
        reloadSync(slug)
    }

    /// Move feature objects to the Trash. Links to them elsewhere (requirements, decisions,
    /// questions, findings, the plan) move to what replaced them (superseded_by, followed through
    /// chains) or are removed. Returns how many files went.
    @discardableResult
    func cleanUp(_ slug: String, ids: Set<String>) -> Int {
        guard let feature = feature(slug) else { return 0 }
        let doomed = feature.allObjects.filter { ids.contains($0.id) }
        guard !doomed.isEmpty else { return 0 }
        let doomedIDs = Set(doomed.map(\.id))
        let links = DoomedLinks(ids: doomedIDs, replacement: Self.replacements(for: doomed, doomedIDs: doomedIDs, in: feature))
        let survivors = feature.allObjects.filter { !doomedIDs.contains($0.id) }
        updateMany(survivors.filter(links.touches).map(\.id), in: slug) { id, front, _ in links.relink(&front, of: id) }
        relinkPlan(slug, links)
        var removed = 0
        for object in doomed {
            if (try? FileManager.default.trashItem(at: object.url, resultingItemURL: nil)) != nil { removed += 1 }
        }
        reloadSync(slug)
        return removed
    }

    /// What each removed object is replaced by (`superseded_by`, followed through chains of removed ones); nil: nothing.
    private static func replacements(for doomed: [FeatureObject], doomedIDs: Set<String>, in feature: Feature) -> [String: String?] {
        var replacement: [String: String?] = [:]
        for object in doomed {
            var target = object.front.string("superseded_by")
            var seen: Set<String> = [object.id]
            while let next = feature.object(target), doomedIDs.contains(next.id), !seen.contains(next.id) {
                seen.insert(next.id)
                target = next.front.string("superseded_by")
            }
            replacement[object.id] = feature.object(target) != nil && !doomedIDs.contains(target) ? target : nil
        }
        return replacement
    }

    /// The plan's issues (savePlan regenerates the plan body, so only when a link changed).
    private func relinkPlan(_ slug: String, _ links: DoomedLinks) {
        guard let current = feature(slug),
              current.planIssues.contains(where: { !Set($0.requirements + $0.decisions).isDisjoint(with: links.ids) }) else { return }
        let issues = current.planIssues.map { issue -> PlannedIssue in
            var issue = issue
            issue.requirements = links.rewrite(issue.requirements)
            issue.decisions = links.rewrite(issue.decisions)
            return issue
        }
        let title = current.planFront.string("title").isEmpty ? current.title : current.planFront.string("title")
        savePlan(slug, title: title, issues: issues, epic: current.epic)
    }

    /// Move a feature's whole folder to the Trash (not offered once implementation started).
    @discardableResult
    func deleteFeature(_ slug: String) -> Bool {
        guard let feature = feature(slug), !hasImplementationStarted(feature) else { return false }
        do {
            try FileManager.default.trashItem(at: feature.folder, resultingItemURL: nil)
        } catch {
            lastError = "Could not delete the feature: \(error.localizedDescription)"
            return false
        }
        if activeSlug == slug { activeSlug = features.first { $0.slug != slug }?.slug }
        reloadSync()
        return true
    }

    /// Delete objects the user chose (navigator, object panel). Links to them are rewritten or
    /// dropped (`cleanUp`). Requirements still in force and decisions accepted or proposed that go
    /// are recorded in the overview (`removed_since_explore`), so the Feature panel can offer to
    /// explore again what they settled. Returns how many files went to the Trash.
    @discardableResult
    func deleteObjects(_ slug: String, ids: Set<String>) -> Int {
        guard let feature = feature(slug) else { return 0 }
        let removed = ids.compactMap { feature.object($0) }.filter(Self.settlesSomething)
            .sorted { $0.id < $1.id }.map { "\($0.id) \($0.title)" }
        let count = cleanUp(slug, ids: ids)
        if count > 0, !removed.isEmpty {
            updateFeature(slug) { front, _ in
                front.set("removed_since_explore", list: front.strings("removed_since_explore") + removed)
            }
        }
        return count
    }

    /// A requirement in force or a decision accepted or proposed: removing it leaves something unsettled.
    static func settlesSomething(_ object: FeatureObject) -> Bool {
        switch object.kind {
        case .requirement: return !["rejected", "superseded"].contains(object.status)
        case .decision: return ["accepted", "proposed"].contains(object.status)
        default: return false
        }
    }

    /// Start a feature over from its idea: everything produced from it (requirements, questions,
    /// decisions, findings, research, the plan, the discussion) goes to the Trash; the overview (the
    /// idea) and the attached sources stay; status back to idea, understanding unknown.
    @discardableResult
    func restartFeature(_ slug: String) -> Bool {
        guard let feature = feature(slug), feature.isStructured, !hasImplementationStarted(feature) else { return false }
        // Asked first: the files go to the Trash before the status moves, so a refused move must not leave a half-restart.
        guard lifecycle.canMove(.feature, slug, to: "idea", actor: .human(lifecycleActor)) else {
            lastError = "\(slug) is \(feature.status) and cannot go back to idea from there. Reopen it first."
            return false
        }
        let fm = FileManager.default
        let produced = FeatureObjectKind.allCases.filter { $0 != .source }.map { feature.folder.appendingPathComponent($0.folder) }
            + [feature.planURL.deletingLastPathComponent(), feature.discussionURL]
        for url in produced where fm.fileExists(atPath: url.path) {
            do { try fm.trashItem(at: url, resultingItemURL: nil) } catch {
                lastError = "Could not restart the feature: \(error.localizedDescription)"
                reloadSync(slug)
                return false
            }
        }
        updateFeature(slug) { front, _ in
            for key in ["understanding", "understanding_notes", "questions_left"] { front[key] = nil }
            front.set("restarted", Self.today)
        }
        let moved = moveFeature(slug, to: "idea", by: .human(lifecycleActor))
        reloadSync(slug)
        return moved.reachedStatus
    }

    /// Change many objects with one reload at the end (consolidation touches hundreds).
    func updateMany(_ ids: [String], in slug: String, _ change: (String, inout FrontMatter, inout String) -> Void) {
        guard let feature = feature(slug) else { return }
        for id in ids {
            guard let cached = feature.object(id), var object = FeatureObject.load(kind: cached.kind, url: cached.url),
                  object.front.isLossless else { continue }
            change(id, &object.front, &object.body)
            object.front.set("updated", Self.today)
            do { try object.front.writeFile(body: object.body, to: object.url) } catch {
                lastError = "Could not save \(id): \(error.localizedDescription)"
            }
        }
        reloadSync(slug)
    }

    /// Approve every draft and in-review requirement.
    func approveRequirements(_ slug: String) {
        guard let feature = feature(slug) else { return }
        let pending = feature.activeRequirements.filter { ["draft", "review"].contains($0.status) }.map(\.id)
        guard !pending.isEmpty else { return }
        updateMany(pending, in: slug) { _, front, _ in front.set("status", "approved") }
    }

    /// Leaving Explore: the requirements say what the user answered or let the AI decide, so they
    /// are approved, and the feature moves on to review.
    func finishExplore(_ slug: String) {
        approveRequirements(slug)
        if let feature = feature(slug), !isPastExplore(feature) {
            moveFeature(slug, to: "review", by: .human(lifecycleActor))
        }
    }

    func setStatus(_ id: String, in slug: String, to status: String) {
        update(id, in: slug) { front, _ in front.set("status", status) }
    }

    /// Reject a decision. One already written into requirements (`applied`) leaves them stating a
    /// choice nobody stands behind any more, so a finding asks how they should read instead.
    func rejectDecision(_ id: String, in slug: String) {
        guard let feature = feature(slug), let decision = feature.object(id) else { return }
        setStatus(id, in: slug, to: "rejected")
        let carriers = feature.activeRequirements.filter { $0.front.strings("decisions").contains(id) }.map(\.id)
        guard !decision.front.string("applied").isEmpty, !carriers.isEmpty else { return }
        create(.finding, in: slug, FeatureObjectDraft(
            title: "\(carriers.joined(separator: ", ")) still state rejected \(id)",
            fields: [("category", .string("contradiction")), ("severity", .string("high")),
                     ("perspectives", .list([.string("Product")])),
                     ("refs", .list(carriers.map { .string($0) })), ("quote", .string("")), ("interpretations", .list([]))],
            body: "## Finding\n\n\(id) (\(decision.title)) was rejected, but it was already written into "
                + "\(carriers.joined(separator: ", ")). Decide how they should read instead.\n\n> \(decision.section("Decision"))\n",
            provenance: "Rejected \(id)"))
    }
}
