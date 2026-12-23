import Foundation

/// A step whose terminal was told to stop: what is left to check before its reply goes back to the run.
@MainActor
struct CockpitEndedStep {
    let reaping: Task<Void, Never>?
    let exited: CockpitExitSignal?
    /// The processes seen while the step ran.
    let seen: [CockpitProcessRecord]
    let allowDelegation: Bool
    let group: CockpitGroupAudit.Member?
    /// The picture before the step and what it is held to; nil when the reply carries no result to audit.
    let audit: (before: CockpitStepAudit.Snapshot, controls: CockpitControls, changes: CockpitStepAudit.ChangeRule)?
    let auditRoot: URL
    let hadSideEffects: Bool
    let events: CockpitAttemptEvents

    /// `reply` with what the comparison of the project and the check for processes left running found.
    func settle(_ reply: CockpitHostReply) async -> CockpitHostReply {
        await reaping?.value
        await exited?.wait()
        let survivors = await remainingProcesses()
        var finalized = reply
        // The "after" picture is taken only now, so the agent cannot still be changing files; a group's only when every member has ended.
        let after = await pictureAfter()
        if let after { compare(after, into: &finalized) }
        events.onStepEnded?(after, hadSideEffects)
        // What the step started and the end of its group did not stop: a delegate that may still write to the checkout (REQ-003).
        events.onSurvivors(survivors)
        if !survivors.isEmpty, finalized.error.isEmpty {
            finalized.result.passed = false
            finalized.result.appendDetail("Processes this step started are still running after it ended, so its work is not accounted for:\n"
                + survivors.map { "- \($0.command) (process \($0.pid))" }.joined(separator: "\n"))
        }
        return finalized
    }

    private func remainingProcesses() async -> [CockpitProcessRecord] {
        let seen = seen
        // When delegation is off, cleanly reap any lingering shell/polling children (e.g. `sleep` or `gh pr checks`)
        // left behind after complete_step before auditing survivors, so harmless poll shells never fail a passing step.
        let survivors = await Task.detached { CockpitDelegateWatch.alive(seen) }.value
        guard !survivors.isEmpty, !allowDelegation else { return survivors }
        return await CockpitDelegateWatch.stop(survivors, grace: 1)
    }

    private func pictureAfter() async -> CockpitStepAudit.Snapshot? {
        guard audit != nil else {
            group?.abandon()
            return nil
        }
        if let group { return await group.after() }
        return await CockpitAgentAttempt.snapshot(of: auditRoot)
    }

    private func compare(_ after: CockpitStepAudit.Snapshot, into reply: inout CockpitHostReply) {
        guard let audit else { return }
        let found = CockpitStepAudit.violations(before: audit.before, after: after, controls: audit.controls, changes: audit.changes)
        let notes = CockpitStepAudit.limits(of: after, controls: audit.controls, changes: audit.changes)
        if !found.isEmpty {
            reply.result.passed = false
            let compared = group == nil ? "the step" : "the steps that ran at the same time"
            let list = found.map { "- \($0)" }.joined(separator: "\n")
            reply.result.appendDetail("Cockpit control violation, found by comparing the project before and after \(compared):\n\(list)")
        }
        if !notes.isEmpty { reply.result.appendDetail(notes.joined(separator: "\n")) }
    }
}

extension CockpitHostResult {
    /// Adds `text` to the detail as a paragraph of its own.
    mutating func appendDetail(_ text: String) {
        detail += (detail.isEmpty ? "" : "\n\n") + text
    }
}
