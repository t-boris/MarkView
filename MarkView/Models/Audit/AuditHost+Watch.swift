import AppKit
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The problems the tab shows, the rules the person set, the watch and the plan (Project Audit REQ-011, REQ-012, REQ-015).
extension AuditHost {
    // MARK: Problems

    /// The text of a file as the last check read it, or as it is on disk now.
    func source(of path: String) -> String? {
        guard let root else { return nil }
        if let text = checkedText(of: path) { return text }
        if case .success(let text) = AuditSource.text(of: path, canonicalRoot: ProjectPaths.canonical(root)) { return text }
        return nil
    }

    /// The component a problem belongs to, by name.
    func component(of problem: AuditProblem) -> String {
        problem.path.isEmpty ? "Project" : components.name(of: components.component(of: problem.path))
    }

    // MARK: Rules (REQ-011)

    /// Turns a rule on or off for this project. Nothing is measured again: the problems of a rule that is off are hidden.
    func set(_ rule: AuditRule, on: Bool) {
        update { $0.set(rule, on: on) }
    }

    /// Changes a rule's limits and applies them to the files of the last check.
    func set(_ rule: AuditRule, warning: Int, high: Int) {
        let before = settings.limits
        update { $0.set(rule, warning: warning, high: high) }
        if settings.limits != before { applyRulesAgain() }
    }

    /// Ignore: the chosen problems are not shown or counted again.
    func ignore(_ keys: Set<String>) {
        guard !keys.isEmpty else { return }
        update { $0.ignored = Array(Set($0.ignored).union(keys)).sorted() }
    }

    /// Ignore a folder (or a file): nothing in it is reported.
    func ignore(path: String) {
        let path = path.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !path.isEmpty else { return }
        update { $0.ignoredPaths = Array(Set($0.ignoredPaths).union([path])).sorted() }
    }

    /// Shows everything that was ignored again.
    func restoreIgnored() {
        update {
            $0.ignored = []
            $0.ignoredPaths = []
        }
    }

    private func update(_ change: (inout AuditRuleSettings) -> Void) {
        guard let root else { return }
        var changed = settings
        change(&changed)
        guard changed != settings else { return }
        applySettings(changed)
        save(changed, with: Self.ruleSettingsStore, to: Self.settingsFile(root), what: "The rule settings")
    }

    // MARK: Watch (REQ-012)

    /// Watch continuously: the files that change are checked with the measured rules. Turning it on looks at the project
    /// once, so that the next look measures only what changed.
    func setWatching(_ on: Bool) {
        guard let root, on != watching else { return }
        setWatchingState(on)
        save(WatchChoice(on: on), with: Self.watchChoiceStore, to: Self.watchFile(root), what: "The watch")
        guard on else {
            stopMonitor()
            return
        }
        startMonitor(root: root)
        if run == nil { start() } else { scheduleCheck(after: 0) }
    }

    /// Looks at the files a moment after the last change: several saves in a row are one check.
    func scheduleCheck(after seconds: Double = 1.5) {
        guard watching, let root else { return }
        watch { [weak self] in
            if seconds > 0 { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
            guard !Task.isCancelled else { return }
            await self?.checkChanges(root: root)
        }
    }

    private func checkChanges(root: URL) async {
        // A full check or a pass owns the run while it lasts; the files are looked at again when it ends.
        guard watching, !isBusy, mode == .project, let current = run, self.root?.standardizedFileURL == root.standardizedFileURL else { return }
        let settings = self.settings
        let files = await AuditSource.readFiles(root: root)
        guard !Task.isCancelled else { return }
        var state = checkState
        let changed = await AuditCheck.update(&state, texts: files.texts, configurations: files.configurations, settings: settings, root: root)
        guard !Task.isCancelled, watching, !isBusy, self.root?.standardizedFileURL == root.standardizedFileURL else { return }
        // The patterns of the project are looked for in changed code as the built-in rules are. Its rules in words wait for a
        // full check: an assistant call after every save would never end.
        readOwnRules()
        lookForPatterns(again: !changed.isEmpty, in: files.texts)
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        guard !changed.isEmpty || layersFileChanged else {
            keep(state, checkedAt: now)
            return
        }
        let updated = await applied(state, to: current, root: root, settings: settings)
        guard !Task.isCancelled, watching, !isBusy, self.root?.standardizedFileURL == root.standardizedFileURL, run == current else { return }
        keep(state, checkedAt: now)
        guard updated != current else { return }
        note(from: current, to: updated, at: now)
        replaceRun(updated, root: root)
    }

    /// Adds what differs between two checks to the feed and saves it. Two checks with different limits are not compared:
    /// what differs there is the limit, not the code.
    func note(from before: AuditRun?, to after: AuditRun, at date: Date) {
        guard let root, let before, let old = before.problems, before.limits == after.limits else { return }
        let change = AuditProblemChange.between(settings.shown(old), settings.shown(after.problems ?? []))
        guard !change.isEmpty else { return }
        var updated = feed
        updated.add(change, at: date)
        setFeed(updated)
        save(updated, with: Self.feedLogStore, to: Self.feedFile(root), what: "The feed")
    }

    // MARK: Marks in the editor (REQ-014)

    /// The open problems of one file for the code viewer, as a JSON object text: `{"places": [...]}`. The levels are the
    /// viewer's own names for its colours.
    func editorMarksJSON(for path: String) -> String {
        struct Place: Encodable {
            let start: Int, end: Int
            let title: String, why: String, kind: String, level: String
        }
        struct Marks: Encodable { let places: [Place] }
        let places = problems.filter { $0.path == path && $0.line > 0 }.sorted { ($0.line, $0.key) < ($1.line, $1.key) }.map {
            Place(start: $0.line, end: $0.line, title: $0.title, why: $0.rule.why, kind: $0.group.title, level: $0.level == .high ? "critical" : "high")
        }
        guard let data = try? JSONEncoder().encode(Marks(places: places)), let text = String(data: data, encoding: .utf8) else { return "{\"places\":[]}" }
        return text
    }

    // MARK: Plan (REQ-015)

    /// The component of a file, for splitting a kind with many places into one batch a component.
    private var componentOf: AuditPlan.ComponentOf {
        let index = components
        return { path in index.component(of: path).map { (id: $0, name: index.name(of: $0)) } }
    }

    /// Add to plan: the problems join the batch of their kind. Nothing is sent to an assistant.
    func addToPlan(_ keys: Set<String>) {
        let chosen = problems.filter { keys.contains($0.key) }
        guard !chosen.isEmpty else { return }
        var changed = plan
        changed.add(chosen, component: componentOf)
        setPlan(changed, notice: nil)
    }

    /// A plan saved with one step a file becomes batches by kind; nothing of it is lost.
    func regroupPlan() {
        guard plan.needsBatches else { return }
        var changed = plan
        changed.regroup(component: componentOf)
        setPlan(changed, notice: "The plan was regrouped: one batch a kind of problem instead of one step a file.")
    }

    func removeFromPlan(_ ids: Set<String>) {
        var changed = plan
        changed.remove(ids)
        setPlan(changed, notice: nil)
    }

    /// The batches of the rules the project checks. A batch of a rule that is turned off is kept, and not shown or
    /// counted until the rule is on again (REQ-011).
    var planSteps: [AuditPlanStep] {
        plan.steps.filter { $0.rule.flatMap(AuditRule.init(rawValue:)).map(settings.isOn) ?? true }
    }

    /// Takes the batches a check no longer finds anything of out of the plan.
    func removeFinishedFromPlan() {
        removeFromPlan(Set(planSteps.filter { open($0) == 0 }.map(\.id)))
    }

    /// How many problems of a step the last check still finds.
    func open(_ step: AuditPlanStep) -> Int { plan.open(step, in: openKeys) }

    /// The plan as text for whoever carries it out.
    var planText: String {
        plan.text(project: root?.lastPathComponent ?? "the project", open: openKeys)
    }

    /// Copy plan: the open batches go to the clipboard, to give to an assistant or to Cockpit as a goal.
    func copyPlan() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(planText, forType: .string)
        setPlan(plan, notice: "The plan is on the clipboard.")
    }

    /// Fix: the open batches (all, or the chosen ones) are handed to an assistant terminal of the window as one request,
    /// a batch verified once. Nothing is sent while that assistant is working. The next check ticks off what it fixed.
    func fixPlan(_ ids: Set<String>? = nil) {
        let chosen = plan.steps.filter { ids?.contains($0.id) != false && open($0) > 0 }
        guard !chosen.isEmpty else { return setPlan(plan, notice: "Nothing of this is still open.") }
        guard !assistants.assistantIsBusy else { return setPlan(plan, notice: "The assistant is still working. Nothing was sent.") }
        let text = plan.text(project: root?.lastPathComponent ?? "the project", open: openKeys, only: Set(chosen.map(\.id)))
        guard let terminal = assistants.sendToAssistant(text, submit: true, work: chosen.count > 1 ? .items : .parts) else {
            return setPlan(plan, notice: "No assistant terminal could take the request. Nothing was sent.")
        }
        var changed = plan
        let sent = Set(chosen.map(\.id))
        for index in changed.steps.indices where sent.contains(changed.steps[index].id) { changed.steps[index].sent = terminal.profile.title }
        let places = chosen.reduce(0) { $0 + open($1) }
        setPlan(changed, notice: "\(chosen.count == 1 ? "1 batch" : "\(chosen.count) batches") (\(places.formatted()) places) sent to \(terminal.profile.title). "
                + "Check everything now, or leave Watch on, to see what is fixed.")
    }

    /// Fix as features: every open batch without a record becomes one feature of the project, with its open places.
    func savePlanAsFeatures() {
        var changed = plan
        var saved = 0
        for index in changed.steps.indices where changed.steps[index].record == nil && open(changed.steps[index]) > 0 {
            let step = changed.steps[index]
            let places = zip(step.problemKeys, step.lines).filter { openKeys.contains($0.0) }.map { "- \($0.1)" }
            let why = step.rule.flatMap(AuditRule.init(rawValue:)).map { "\n\nWhy: \($0.why)" } ?? ""
            let idea = "From the Project Audit: one batch, fixed together and verified once." + why + "\n\n" + places.joined(separator: "\n")
                + "\n\nDone when a check of the Audit no longer finds these problems.\n"
            guard let record = recordFeature(title: step.title, idea: idea) else {
                setPlan(changed, notice: "\(step.title) was not saved as a feature.")
                return
            }
            changed.steps[index].record = record
            saved += 1
        }
        setPlan(changed, notice: saved == 0 ? "Every open batch already has a feature." : "\(saved) \(saved == 1 ? "batch was" : "batches were") saved as features.")
    }

    /// Opens the feature a step was saved as.
    func openRecord(of step: AuditPlanStep) {
        guard let root, let record = step.record else { return }
        openFile(root.appendingPathComponent(record))
    }
}
