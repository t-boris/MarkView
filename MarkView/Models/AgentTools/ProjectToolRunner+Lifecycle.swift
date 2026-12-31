import Foundation
import MarkViewCore

/// The agent tools that change or explain the status of a feature or a bug (issue-lifecycle-management, REQ-001, REQ-003).
/// They wait for delivery evidence (git and GitHub are read off the main thread), so they are async and are routed here by the
/// control server instead of through the synchronous `ProjectToolRunner.run`. An agent is the `ai` actor: `by_user` never
/// grants an override of the lifecycle rules, and an AI cannot force a status (DEC-011).
@MainActor
enum LifecycleToolRunner {
    static func handles(_ tool: String, _ args: [String: Any]) -> Bool {
        switch tool {
        case "markview_set_bug_status", "markview_issue_context", "markview_attach_issue", "markview_confirm_delivery": return true
        case "markview_set_status": return ((args["id"] as? String) ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        default: return false
        }
    }

    /// `caller`: the processes the call came from, nearest first (the tool's own process, the assistant, its shell); empty for a
    /// call that came through a relay.
    static func run(_ tool: String, _ args: [String: Any], store: FeatureStore, caller: [Int32]) async -> BrowserAgentTools.Reply {
        guard store.root != nil else { return .error("This window has no project folder open.") }
        // The files may have changed since the app last looked (an agent, git, the user's editor).
        store.reloadSync()
        do {
            switch tool {
            case "markview_set_status": return try await setFeatureStatus(store, args)
            case "markview_set_bug_status": return try await setBugStatus(store, args)
            case "markview_issue_context": return try await context(store, args)
            case "markview_attach_issue": return try await attach(store, args, caller: caller)
            case "markview_confirm_delivery": return try await confirmDelivery(store, args)
            default: return .error("Unknown tool \(tool).")
            }
        } catch let invalid as ProjectAgentTools.Invalid {
            return .error(invalid.message)
        } catch {
            return .error(error.localizedDescription)
        }
    }

    // MARK: - The caller

    /// The agent behind a call: its tool name and session label, when it gave them.
    private static func actor(_ args: [String: Any]) -> LifecycleActor {
        let tool = ((args["tool"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let session = ((args["session"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return .ai(tool.isEmpty ? "AI agent" : tool, session: session.isEmpty ? nil : session)
    }

    /// A call from a session is noted, so the context can say whether an attached session was ever seen using the tools.
    private static func note(_ store: FeatureStore, issue: String, _ args: [String: Any]) {
        let session = ((args["session"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !session.isEmpty else { return }
        store.lifecycle.sessions?.noteCall(issue: issue, session: session)
    }

    private static func reply(_ result: ApplyResult, issue: String) -> BrowserAgentTools.Reply {
        switch result {
        case .applied, .unchanged, .duplicate:
            return .init(text: result.explanation)
        case .rejected, .stale, .failed, .unrecorded:
            return .error(result.explanation + " Read markview_issue_context(issue: \"\(issue)\") for what the lifecycle still needs.")
        }
    }

    // MARK: - Status

    private static func setFeatureStatus(_ store: FeatureStore, _ args: [String: Any]) async throws -> BrowserAgentTools.Reply {
        let feature = try ProjectToolRunner.featureNamed(store, args)
        let status = try ProjectAgentTools.text(args, "status", required: true).lowercased()
        let reason = try ProjectAgentTools.text(args, "reason")
        let evidence = try ProjectAgentTools.text(args, "evidence")
        note(store, issue: feature.slug, args)
        let result = await store.lifecycle.request(.feature, feature.slug, to: status, actor: actor(args), with: TransitionRequestOptions(
            reason: reason.isEmpty ? nil : reason, acceptance: evidence.isEmpty ? nil : evidence, surface: false))
        return reply(result, issue: feature.slug)
    }

    private static func setBugStatus(_ store: FeatureStore, _ args: [String: Any]) async throws -> BrowserAgentTools.Reply {
        let id = try ProjectAgentTools.text(args, "id", required: true).uppercased()
        guard let bug = store.bugs.first(where: { $0.key.uppercased() == id }) else {
            throw ProjectAgentTools.Invalid(message: "No bug report \(id).")
        }
        let original = try duplicateOriginal(store, args, of: id)
        let change = try bugStatusChange(store, args, bug: bug, original: original)
        note(store, issue: bug.key, args)
        let result = await store.lifecycle.request(.bug, bug.key, to: change.status, actor: actor(args), with: TransitionRequestOptions(
            reason: change.reason, acceptance: change.evidence, cancellation: change.cancellation, surface: false))
        if result.isApplied, !original.isEmpty {
            store.updateBug(bug.url) { front, _ in front.set("duplicate_of", original) }
        }
        return reply(result, issue: bug.key)
    }

    /// What a status request for a bug carries besides who asks.
    private struct BugStatusChange {
        let status: String
        let reason: String?
        let evidence: String?
        let cancellation: CancellationEvidence?
    }

    /// The bug `duplicate_of` names, checked to be another one of the project; empty when it names none.
    private static func duplicateOriginal(_ store: FeatureStore, _ args: [String: Any], of id: String) throws -> String {
        let original = try ProjectAgentTools.text(args, "duplicate_of").uppercased()
        guard !original.isEmpty else { return original }
        guard original != id else { throw ProjectAgentTools.Invalid(message: "A bug cannot be a duplicate of itself.") }
        guard store.bugs.contains(where: { $0.key.uppercased() == original }) else {
            throw ProjectAgentTools.Invalid(message: "No bug report \(original) to name as the original.")
        }
        return original
    }

    /// The status asked for, or the one that closes a duplicate, with the evidence that goes with it.
    private static func bugStatusChange(_ store: FeatureStore, _ args: [String: Any], bug: BugReport, original: String) throws -> BugStatusChange {
        let current = LifecycleVocabulary.normalize(bug.status)
        let status = try original.isEmpty ? requestedBugStatus(store, args) : duplicateStatus(store, of: bug, from: current)
        let reason = try ProjectAgentTools.text(args, "reason")
        let evidence = try ProjectAgentTools.text(args, "evidence")
        // Evidence on a step that cancels says why the report is invalid.
        let cancels = store.lifecycle.workflow.bug.rules.contains { $0.kind == .cancellation && $0.to == status && $0.from.contains(current) }
        let invalid: CancellationEvidence? = !evidence.isEmpty && cancels ? .invalid(evidence) : nil
        return BugStatusChange(status: status, reason: reason.isEmpty ? nil : reason, evidence: evidence.isEmpty ? nil : evidence,
                               cancellation: original.isEmpty ? invalid : .duplicate(of: original))
    }

    private static func requestedBugStatus(_ store: FeatureStore, _ args: [String: Any]) throws -> String {
        let statuses = store.lifecycle.workflow.bug.statusIDs
        let status = try ProjectAgentTools.choice(args, "status", in: statuses, default: "")
        guard !status.isEmpty else { throw ProjectAgentTools.Invalid(message: "`status` is required: \(statuses.joined(separator: ", ")).") }
        return status
    }

    /// A bug closed as a duplicate takes the step the workflow gives an AI for cancelling work that was not fixed.
    private static func duplicateStatus(_ store: FeatureStore, of bug: BugReport, from current: String) throws -> String {
        let rules = store.lifecycle.workflow.bug.rules
        guard let step = rules.first(where: { $0.kind == .cancellation && $0.from.contains(current) && $0.needs[.ai] != nil }) else {
            throw ProjectAgentTools.Invalid(message: "This project's bug workflow has no step that closes \(bug.key.uppercased()) as a duplicate from \(current).")
        }
        return step.to
    }

    // MARK: - Delivery

    /// An AI confirms the delivery event of the item's process with the evidence of what it verified. The process decides whether an AI
    /// may (feature assistants-confirm-delivery-with-evidence-and-propose-workflow, REQ-001); the item is not moved here: MarkView
    /// completes it when the rest of its delivery evidence is there, and the reply says whether that happened.
    private static func confirmDelivery(_ store: FeatureStore, _ args: [String: Any]) async throws -> BrowserAgentTools.Reply {
        let name = try ProjectAgentTools.text(args, "issue", required: true)
        guard let target = resolve(store, name) else {
            throw ProjectAgentTools.Invalid(message: "No feature or bug \"\(name)\" in this project.")
        }
        let evidence = try ProjectAgentTools.text(args, "evidence")
        note(store, issue: target.issue, args)
        switch store.lifecycle.confirmDelivery(target.kind, target.issue, note: evidence, by: actor(args)) {
        case .refused(let reason):
            return .error(reason)
        case .confirmed(let event):
            let completed = await store.lifecycle.completeFinishedWork(only: [(kind: target.kind, issue: target.issue)])
            let status = store.lifecycle.storedStatus(target.kind, target.issue) ?? "unknown"
            let outcome = completed.isEmpty
                ? "\(target.issue) stays in \(status): the rest of its delivery evidence is not complete yet. Read markview_issue_context(issue: \"\(target.issue)\") for what is missing."
                : "MarkView completed \(target.issue): it is now \(status)."
            return .init(text: "Recorded your confirmation of \u{201C}\(event)\u{201D} for \(target.issue) with your evidence. " + outcome)
        }
    }

    // MARK: - Context and sessions

    /// Feature slug or bug key → what it is; nil when the project has neither.
    private static func resolve(_ store: FeatureStore, _ name: String) -> (kind: IssueKind, issue: String)? {
        if ProjectAgentTools.isPlainName(name), store.feature(name) != nil { return (.feature, name) }
        if let bug = store.bugs.first(where: { $0.key.uppercased() == name.uppercased() }) { return (.bug, bug.key) }
        return nil
    }

    private static func context(_ store: FeatureStore, _ args: [String: Any]) async throws -> BrowserAgentTools.Reply {
        let name = try ProjectAgentTools.text(args, "issue")
        if name.isEmpty {
            return .init(text: ProjectToolRunner.clip(store.lifecycle.listText()))
        }
        guard let target = resolve(store, name) else {
            throw ProjectAgentTools.Invalid(message: "No feature or bug \"\(name)\" in this project.")
        }
        note(store, issue: target.issue, args)
        guard let text = await store.lifecycle.contextText(target.kind, target.issue, actor: .ai) else {
            return .error("The lifecycle of \(target.issue) could not be read.")
        }
        return .init(text: ProjectToolRunner.clip(text))
    }

    /// The usage ledger files the caller's own session under the issue from now on: the session of the terminal MarkView opened
    /// that the call came from, else the session of the assistant among the caller's processes (one started outside MarkView).
    /// Work on a bug is fixing; what a session does for a feature is what its turns show.
    private static func fileUsage(of caller: [Int32], under target: (kind: IssueKind, issue: String), in store: FeatureStore) async {
        guard !caller.isEmpty, let root = store.root else { return }
        let task: UsageTask = target.kind == .bug ? .bug(target.issue) : .feature(target.issue)
        let work: UsageWork? = target.kind == .bug ? .fixing : nil
        if let terminal = TerminalSessionUsage.shared.terminal(among: caller) {
            TerminalSessionUsage.shared.handed(terminal, task: task, work: work)
        } else {
            await TerminalSessionUsage.shared.attached(caller, project: AssistantUsage.project(root), task: task, work: work)
        }
    }

    private static func attach(_ store: FeatureStore, _ args: [String: Any], caller: [Int32]) async throws -> BrowserAgentTools.Reply {
        let name = try ProjectAgentTools.text(args, "issue", required: true)
        guard let target = resolve(store, name) else {
            throw ProjectAgentTools.Invalid(message: "No feature or bug \"\(name)\" in this project.")
        }
        guard let sessions = store.lifecycle.sessions else { return .error("This window has no project folder open.") }
        var session = try ProjectAgentTools.text(args, "session")
        let generated = session.isEmpty
        if generated { session = "agent-" + UUID().uuidString.prefix(8).lowercased() }
        let tool = try ProjectAgentTools.text(args, "tool")
        do {
            _ = try sessions.attach(issue: target.issue, kind: target.kind, session: session, tool: tool, via: .attached)
        } catch {
            return .error("The session could not be attached: \(error.localizedDescription)")
        }
        sessions.noteCall(issue: target.issue, session: session)
        await fileUsage(of: caller, under: target, in: store)
        let status = store.lifecycle.storedStatus(target.kind, target.issue) ?? "unknown"
        let start = target.kind == .feature ? "markview_set_status(feature, \"implementing\")" : "markview_set_bug_status(id, \"fixing\")"
        return .init(text: "Attached session \(session) to \(target.issue) (status \(status))."
            + (generated ? " Pass session: \"\(session)\" in later calls so MarkView can see this session working on it." : "")
            + " This is the start evidence: work begins with \(start). Completion is recorded from merge, checks and release evidence; "
            + "markview_issue_context shows what is still missing.")
    }
}
