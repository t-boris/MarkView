import Foundation

// What an AI session is told about the issue lifecycle (issue-lifecycle-management, plan I-5, REQ-003): the rules, the
// context of one linked issue (status, outstanding work, what the next transition still needs), the block appended to the
// prompts that hand an issue to an agent. The links between sessions and issues are in SessionLinks.swift. Foundation only (with
// IssueLifecycle.swift and IssueTransitionLog.swift), so tools/tests/issue-lifecycle-tests.sh compiles it on its own.
//
// Everything here reads. Text is deterministic: the same input gives the same text, with fixed UTC timestamps and the statuses
// in vocabulary order.

// MARK: - The context of an issue

/// Everything `IssueLifecycleContext.text` reads about one issue. The caller gathers it (status store, transition history,
/// delivery verdict, session links); this module only words it.
struct IssueContextInput: Sendable {
    var kind: IssueKind
    /// Feature slug or bug key.
    var issue: String
    var title: String
    var status: String
    var history: IssueHistory
    var delivery: DeliveryVerdict
    /// "verified completion", "not complete", "overridden", … as the completion evaluation words it.
    var completionLabel: String = ""
    /// Differences between the stored status, the history and the observed work that are not resolved.
    var discrepancies: [String] = []
    var attached: [SessionAttachment] = []
    /// Whom the context is for. An AI is never shown the override.
    var actor: LifecycleActorKind = .ai
    /// Features: every acceptance criterion of the active requirements is ticked; nil: not known.
    var criteriaTicked: Bool?
    var githubLinks: [String] = []
    /// The project's workflow and the rule variant assigned to the item (nil: the default of its type), feature-3.
    var workflow: ProjectWorkflow = .standard
    var variantID: String?
    /// Why the workflow could not be read, when it could not: the project then runs on the standard rules (DEC-026).
    var workflowProblem: String?
    /// Features: what the HTML preview looks like now; nil: not looked at (a bug).
    var preview: PreviewEvidence?
}

/// One line of the list markview_issue_context gives without an issue.
struct IssueSummaryLine: Equatable, Sendable {
    var kind: IssueKind
    var issue: String
    var title: String
    var status: String
    var completionLabel: String = ""
    var sessions: [SessionAttachment] = []
}

enum IssueLifecycleContext {
    // MARK: Context of one issue

    static func text(_ input: IssueContextInput) -> String {
        let kind = input.kind
        let status = LifecycleVocabulary.normalize(input.status)
        let known = LifecycleVocabulary.isKnown(kind, status, in: input.workflow)
        let sessions = input.attached.filter { $0.issue.lowercased() == input.issue.lowercased() && $0.kind == kind }
        var out: [String] = []

        out.append("\(kind.rawValue.capitalized) \(input.issue): \(oneLine(input.title, limit: 100))")
        out.append("Status: \(status.isEmpty ? "(none)" : status)")
        let label = oneLine(input.completionLabel, limit: 60)
        if !label.isEmpty { out.append("Completion: \(label)") }
        out.append(roleLine(input.actor))
        if let variant = input.workflow.resolvedVariant(kind, assigned: input.variantID) {
            out.append("Rule variant: \(oneLine(variant.name, limit: 60)) (\(oneLine(variant.description, limit: 240)))")
        }
        if let problem = input.workflowProblem {
            out.append("Workflow: \(oneLine(problem, limit: 200)) The standard rules apply until it is repaired.")
        }

        if known {
            out.append("")
            out += outstanding(input, status: status)
            out.append("")
            out += nextStepLines(input, status: status, sessions: sessions)
        } else {
            out.append("")
            out.append("Status \"\(oneLine(input.status, limit: 40))\" is not a \(kind.rawValue) status (unknown state). It never counts as completion, and only a person can move the issue in the MarkView window.")
        }

        out.append("")
        out += historyLines(input.history)
        out.append("")
        out += blockedLines(input.history)
        out.append("")
        out += discrepancyLines(input)
        out.append("")
        out += sessionLines(sessions, issue: input.issue)
        out.append("")
        out.append(input.githubLinks.isEmpty
                   ? "GitHub: no linked issue."
                   : "GitHub: \(input.githubLinks.map { oneLine($0, limit: 80) }.joined(separator: ", "))")
        return out.joined(separator: "\n")
    }

    private static func roleLine(_ actor: LifecycleActorKind) -> String {
        switch actor {
        case .ai:
            return "Role: AI session. You follow the lifecycle rules; any change beyond them is the person's to make in the MarkView window."
        case .system:
            return "Role: MarkView (automatic workflow). It follows the lifecycle rules."
        case .human:
            return "Role: person. You can also override a rule in the Lifecycle section by writing a reason; the history records what was bypassed."
        }
    }

    // MARK: Outstanding work

    private static func outstanding(_ input: IssueContextInput, status: String) -> [String] {
        let kind = input.kind
        guard LifecycleVocabulary.isActiveStatus(kind, status, in: input.workflow) || LifecycleVocabulary.isCompletedStatus(kind, status, in: input.workflow) else {
            return ["Outstanding work: delivery is not tracked at status \(status); it is checked while work is under way and after completion."]
        }
        var lines: [String] = []
        switch input.delivery {
        case .complete: lines.append("Outstanding work: no delivery evidence is missing.")
        case .incomplete: lines.append("Outstanding work: delivery evidence is incomplete.")
        case .unknown: lines.append("Outstanding work: delivery evidence is unknown (unknown is never completion).")
        }
        lines += bullets(input.delivery.lines, limit: 8)
        if kind == .feature, input.workflow.role(kind, status) == .active || input.workflow.role(kind, status) == .completed {
            lines.append("Acceptance criteria: \(criteriaWord(input.criteriaTicked)).")
        }
        return lines
    }

    private static func criteriaWord(_ ticked: Bool?) -> String {
        switch ticked {
        case true?: return "all ticked"
        case false?: return "not all ticked"
        case nil: return "not checked"
        }
    }

    // MARK: Next steps

    private static func nextStepLines(_ input: IssueContextInput, status: String, sessions: [SessionAttachment]) -> [String] {
        let steps = orderedSteps(input, status: status, sessions: sessions)
        var lines = [nextStepsHeading(input)]
        let specification = steps.filter { $0.kind == .spec && $0.needs != nil && $0.unmet.isEmpty }.map(\.to)
        if !specification.isEmpty {
            lines.append("- Within the specification: \(specification.joined(separator: ", ")) (no evidence needed).")
        }
        // A specification step asks for something only where a UI feature goes to Ready without a working preview.
        for step in steps where step.kind != .spec || !step.unmet.isEmpty {
            if let line = stepLine(step, status: status, input: input) { lines.append(line) }
        }
        if lines.count == 1 {
            lines.append(input.actor == .human ? "- none by the rules from \(status)." : "- none from \(status); ask the person.")
        }
        if input.actor != .human { lines.append("Anything else is the person's to change in the MarkView window.") }
        return lines
    }

    /// The steps the workflow has from `status` for the asking actor, judged on the evidence at hand, in vocabulary order.
    private static func orderedSteps(_ input: IssueContextInput, status: String, sessions: [SessionAttachment]) -> [LifecyclePolicy.NextStep] {
        var start = SessionAttachment.startEvidence(sessions)
        if start == nil, let note = input.history.pendingStartNote {
            start = .note(text: note.reason ?? "", by: note.actor.name, at: note.at)
        }
        let evidence = LifecycleEvidence(start: start, delivery: input.delivery, preview: input.preview)
        let order = LifecycleVocabulary.statuses(input.kind, in: input.workflow)
        return LifecyclePolicy.nextSteps(LifecyclePolicy.StepQuery(kind: input.kind, status: status, actor: input.actor, evidence: evidence,
                                                                   workflow: input.workflow, variantID: input.variantID))
            .sorted { (order.firstIndex(of: $0.to) ?? order.count, $0.kind.rawValue) < (order.firstIndex(of: $1.to) ?? order.count, $1.kind.rawValue) }
    }

    private static func nextStepsHeading(_ input: IssueContextInput) -> String {
        switch input.actor {
        case .ai:
            let tool = input.kind == .feature ? "markview_set_status" : "markview_set_bug_status"
            return "Next steps open to you (request one with \(tool); MarkView checks the evidence itself):"
        case .system: return "Next steps open to MarkView:"
        case .human: return "Next steps (steps outside the rules are possible as an override, with a reason):"
        }
    }

    private static func stepLine(_ step: LifecyclePolicy.NextStep, status: String, input: IssueContextInput) -> String? {
        let head = "- \(status) → \(step.to) (\(kindWord(step, from: status, kind: input.kind, workflow: input.workflow)))"
        guard step.needs != nil else {
            return input.actor == .human ? "\(head): only as an override; write a reason." : nil
        }
        if step.unmet.isEmpty { return "\(head): nothing missing." }
        let words = step.unmet.map { unmetWords($0, input) }.joined(separator: "; ")
        return "\(head): needs \(words)."
    }

    private static func kindWord(_ step: LifecyclePolicy.NextStep, from status: String, kind: IssueKind, workflow: ProjectWorkflow) -> String {
        switch step.kind {
        case .spec: return "specification"
        case .start: return "start"
        case .completion: return "completion"
        case .acceptance: return "acceptance"
        case .reopen: return "reopen"
        case .rollback: return "step back"
        case .unlisted: return "outside the table"
        case .replacement: return "replacement of a removed status"
        case .archive, .cancellation: return endingWord(from: status, kind: kind, workflow: workflow)
        }
    }

    private static func endingWord(from status: String, kind: IssueKind, workflow: ProjectWorkflow) -> String {
        if kind == .bug { return "closed without a fix, not a completion" }
        return LifecycleVocabulary.isCompletedStatus(.feature, status, in: workflow) ? "archive, keeps the completion" : "cancellation, not a completion"
    }

    private static func unmetWords(_ condition: LifecycleCondition, _ input: IssueContextInput) -> String {
        switch condition {
        case .startEvidence: return startWords(input)
        case .deliveryEvidence: return "delivery evidence (\(input.delivery.label); see Outstanding work)"
        case .acceptanceEvidence: return acceptanceWords(input)
        case .regressionEvidence: return "regression evidence (a bug report whose regression_of names \(input.issue))"
        case .cancellationEvidence: return "cancellation evidence (duplicate_of, or the validity check's finding)"
        case .reason: return "a reason (written by the person)"
        case .listedTransition: return "a listed transition"
        case .humanAcceptance: return "a person's acceptance (this rule variant lets only a person accept; ask the person)"
        case .htmlPreview: return previewWords(input.preview)
        }
    }

    private static func startWords(_ input: IssueContextInput) -> String {
        let acceptsNote = input.workflow.resolvedVariant(input.kind, assigned: input.variantID)?.start == .agentOrNote
        return "start evidence (no handoff and no attached session yet: call markview_attach_issue"
            + (acceptsNote ? ", or a person writes a note that manual work has started" : "") + ")"
    }

    private static func acceptanceWords(_ input: IssueContextInput) -> String {
        input.kind == .feature
            ? "acceptance evidence (your verification text, and every acceptance criterion ticked: \(criteriaWord(input.criteriaTicked)))"
            : "acceptance evidence (your verification text)"
    }

    private static func previewWords(_ preview: PreviewEvidence?) -> String {
        if let problem = preview?.problem { return "a working HTML preview (\(problem))" }
        return "a working HTML preview linked from the overview"
    }

    // MARK: History, blocked requests, discrepancies, sessions

    private static let historyLimit = 5
    /// A refusal counts as recent while it is among this many latest records.
    private static let recentRecords = 12
    private static let blockedLimit = 3

    private static func historyLines(_ history: IssueHistory) -> [String] {
        let entries = history.records.filter { $0.setsStatus || $0.phase == .confirmed }
        guard !entries.isEmpty else { return ["History: none recorded."] }
        let shown = entries.suffix(historyLimit).reversed()
        let range = entries.count > historyLimit ? "; \(historyLimit) of \(entries.count)" : ""
        return ["History (newest first\(range)):"] + shown.map(historyLine)
    }

    private static func historyLine(_ record: TransitionRecord) -> String {
        let from = record.from.isEmpty ? "(none)" : record.from
        var line = "- \(stamp(record.at)) \(from) → \(record.to) by \(who(record.actor))"
        let flags = historyFlags(record)
        if !flags.isEmpty { line += " [\(flags.joined(separator: "; "))]" }
        if let reason = record.reason, !reason.isEmpty { line += " — reason: \(oneLine(reason, limit: 120))" }
        return line
    }

    private static func historyFlags(_ record: TransitionRecord) -> [String] {
        var flags: [String] = []
        if record.override {
            let bypassed = record.bypassed.map(\.rawValue).joined(separator: ", ")
            flags.append(bypassed.isEmpty ? "OVERRIDE" : "OVERRIDE, bypassed: \(bypassed)")
        }
        if let phase = phaseFlag(record) { flags.append(phase) }
        if let transition = record.transitionKind, record.phase == .applied || record.phase == .recovered { flags.append(transition.rawValue) }
        return flags
    }

    private static func phaseFlag(_ record: TransitionRecord) -> String? {
        switch record.phase {
        case .external: return record.verified == false ? "changed outside MarkView, unverified" : "changed outside MarkView"
        case .baseline: return "first seen"
        case .recovered: return "finished after an interruption"
        case .confirmed: return "confirmed by evidence"
        default: return nil
        }
    }

    private static func blockedLines(_ history: IssueHistory) -> [String] {
        let recent = history.records.suffix(recentRecords).filter { $0.phase == .rejected }
        guard !recent.isEmpty else { return ["Blocked requests: none recently."] }
        var lines = ["Blocked requests (nothing was changed):"]
        for record in recent.suffix(blockedLimit).reversed() {
            var line = "- \(stamp(record.at)) \(who(record.actor)) asked \(record.from) → \(record.to): \(oneLine(record.message ?? "refused", limit: 160))"
            if !record.missing.isEmpty { line += " (missing: \(record.missing.map(\.rawValue).joined(separator: ", ")))" }
            lines.append(line)
        }
        return lines
    }

    private static func discrepancyLines(_ input: IssueContextInput) -> [String] {
        var items = input.discrepancies.map { oneLine($0, limit: 200) }.filter { !$0.isEmpty }
        for external in input.history.unresolvedExternal {
            items.append("The status was changed outside MarkView (\(external.from) → \(external.to), \(stamp(external.at))) and is unverified.")
        }
        for pending in input.history.pending {
            items.append("An operation \(pending.from) → \(pending.to) began \(stamp(pending.at)) and is not closed; it is finished at the next start.")
        }
        guard !items.isEmpty else { return ["Discrepancies: none."] }
        return ["Discrepancies (not resolved):"] + items.map { "- \($0)" }
    }

    private static func sessionLines(_ sessions: [SessionAttachment], issue: String) -> [String] {
        guard !sessions.isEmpty else {
            return ["Sessions: none attached. A session takes part in this issue only after markview_attach_issue(issue: \"\(issue)\") or a MarkView handoff."]
        }
        let ordered = sessions.sorted { ($0.since, $0.session) < ($1.since, $1.session) }
        var lines = ["Sessions (registered is not participating: a session counts as observed only after MarkView saw it call a lifecycle tool):"]
        for session in ordered {
            let how = session.via == .handoff ? "handed off" : "attached"
            let seen = session.lastSeen.map { "seen \(stamp($0))" } ?? "registered but not seen"
            lines.append("- \(oneLine(session.session, limit: 60)) [\(oneLine(session.tool, limit: 40))], \(how) \(stamp(session.since)): \(seen)")
        }
        return lines
    }

    // MARK: Words

    private static func who(_ actor: LifecycleActor) -> String {
        switch actor.kind {
        case .human: return "person \(actor.name)"
        case .ai: return actor.session.map { "AI \(actor.name) (\($0))" } ?? "AI \(actor.name)"
        case .system: return actor.name
        }
    }

    private static func bullets(_ lines: [String], limit: Int) -> [String] {
        let cleaned = lines.map { oneLine($0, limit: 200) }.filter { !$0.isEmpty }
        var out = cleaned.prefix(limit).map { "- \($0)" }
        if cleaned.count > limit { out.append("- … and \(cleaned.count - limit) more") }
        return out
    }

    /// One line: whitespace and newlines collapsed, cut at `limit` characters.
    static func oneLine(_ text: String, limit: Int) -> String {
        let collapsed = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard collapsed.count > limit else { return collapsed }
        return String(collapsed.prefix(limit - 1)) + "…"
    }

    /// "2026-11-05 14:03 UTC": fixed zone and format, so the same input always reads the same.
    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm 'UTC'"
        return formatter.string(from: date)
    }
}
