import Foundation

// MARK: What the run records while it goes: the timeline, the levers, the conversation and the owner's decisions
extension CockpitRun {
    mutating func setPauseHandoff(_ handoff: CockpitPauseHandoff?) {
        pauseHandoff = handoff
    }

    mutating func setPendingWriteApproval(_ request: CockpitPendingWriteApproval?, now: Date = Date()) {
        pendingWriteApproval = request
    }

    mutating func decidePendingWriteApproval(approved: Bool, now: Date = Date()) {
        guard var pending = pendingWriteApproval else { return }
        pending.approved = approved
        pending.approvedAt = now
        pendingWriteApproval = pending
        let message = approved
            ? "Owner approved new write action: \(CockpitText.firstLine(pending.proposedAction))"
            : "Owner declined proposed write action: \(CockpitText.firstLine(pending.proposedAction))"
        log(.managed, step: currentIndex, message, at: now)
    }

    mutating func addExchange(_ exchange: CockpitSupervisorExchange) {
        exchanges = CockpitSupervisor.appending(exchange, to: exchanges ?? [])
        count(\.supervisorQuestions, of: UUID(uuidString: exchange.stepID))
        let outcome = exchange.failed ? "no answer" : (exchange.outOfScope ? "outside the plan: " : "") + exchange.answer
        log(.question, stepID: exchange.stepID, "Asked: \(exchange.question) — \(outcome)", at: exchange.asked, signal: true)
    }

    /// The person switched levers on the run screen. Each lever that changed goes on the timeline; nothing here widens the controls
    /// (`CockpitLiveSwitches` can only say "off").
    mutating func setSwitches(_ cuts: CockpitLiveSwitches, now: Date = Date()) {
        let before = switches ?? CockpitLiveSwitches()
        guard before != cuts else { return }
        switches = cuts.isEmpty ? nil : cuts
        for change in CockpitLiveSwitches.changes(from: before, to: cuts) {
            log(.switched, step: currentIndex, change.off ? "\(change.name) was switched off by you." : "\(change.name) was switched back on.", at: now)
        }
    }

    /// The person told the supervisor something, or responded directly to a failed step.
    /// The person's conversation with the supervisor changed: a message, an answer, a decision on a proposal, the decisions given to an
    /// attempt. It is not an event of the timeline; the conversation shows on the run's card.
    mutating func changeConversation(_ change: (inout CockpitConversation) -> Void) {
        let before = conversation ?? CockpitConversation()
        var next = before
        change(&next)
        // A decision the supervisor took in the owner's place is on the run's timeline too (REQ-001).
        let known = Set(before.messages.map(\.id))
        for message in next.messages where message.decidedForOwner == true && !known.contains(message.id) {
            let what = message.proposal?.summary ?? next.decided.first { !before.decided.contains($0) } ?? next.decided.last ?? ""
            log(.note, stepID: message.stepID?.uuidString, "The supervisor decided in your place" + (what.isEmpty ? "." : ": " + what), at: message.at)
        }
        conversation = next
    }

    mutating func addNote(_ note: CockpitCuratorNote) {
        guard !note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard !(notes ?? []).contains(where: { $0.id == note.id }) else { return }
        notes = CockpitCuratorNote.appending(note, to: notes ?? [])
        let prefix = note.kind == .stepResponse ? "Response for failed step: " : "Note to the supervisor: "
        log(.note, step: currentIndex, prefix + CockpitSupervisor.clip(note.text, to: 120), at: note.at)
    }

    /// The gate refused a tool call of the step's agent. A refusal is also a sign that the agent is working. `stepID` names the step
    /// whose agent it was, which matters while a group runs; nil is the current step.
    mutating func noteRefusal(_ text: String, stepID: UUID? = nil, now: Date = Date()) {
        guard status == .running else { return }
        if let stepID, let index = currentMembers.first(where: { steps[$0].stepID == stepID }) {
            log(.refusal, step: index, text, at: now, signal: true)
            count(\.refusals, of: stepID)
        } else {
            log(.refusal, step: currentIndex, text, at: now, signal: true)
            count(\.refusals, of: nil)
        }
    }

    /// The coordinator paused or resumed the run (the person's Pause, a limit). The run's own status follows only at a step's end,
    /// so this is what puts the pause on the timeline.
    /// Cockpit asked the agent of a step in its terminal for a report (DEC-041).
    mutating func noteReminder(minutes: Int, stepID: UUID? = nil, now: Date = Date()) {
        guard status == .running else { return }
        let index = stepID.flatMap { id in currentMembers.first { steps[$0].stepID == id } } ?? currentIndex
        log(.note, step: index, "No call to MarkView from the step's agent for \(minutes) minutes: Cockpit asked it in its terminal to report or to complete the step.", at: now)
    }

    mutating func notePauseState(paused: Bool, reason: String, now: Date = Date()) {
        // A failed step already paused the run and said why; only a pause the person or a limit caused is news.
        if paused && status == .paused { return }
        if paused {
            log(.paused, step: currentIndex, reason.isEmpty ? "The run was paused." : reason, at: now)
            return
        }
        // Retrying a failed prerequisite begins it again now, not when its result arrives; in a group, every member that failed.
        let failed = currentMembers.filter { steps[$0].status == .failed }
        if !failed.isEmpty {
            for index in failed {
                steps[index].startedAt = now; steps[index].endedAt = nil
                log(.resumed, step: index, failed.count > 1 ? "Retrying the step with the other failed members of its group." : "Retrying the step.", at: now, signal: true)
            }
        } else {
            log(.resumed, step: currentIndex, "The run was resumed.", at: now, signal: true)
        }
    }

    /// A limit stopped the running step.
    mutating func noteLimit(_ text: String, now: Date = Date()) {
        log(.limit, step: currentIndex, text, at: now)
    }

    /// The run showed a sign of life that is not worth an event of its own (the agent called a MarkView tool).
    mutating func noteSignal(at now: Date = Date()) {
        if lastSignal.map({ now > $0 }) ?? true { lastSignal = now }
    }

    mutating func addUsage(seconds: Double, fixCycles: Int) {
        activeSeconds = (activeSeconds ?? 0) + max(0, seconds)
        fixCyclesUsed = (fixCyclesUsed ?? 0) + max(0, fixCycles)
    }

    mutating func recordProgress(_ progress: CockpitProgress, stepID: UUID, now: Date = Date()) -> Bool {
        guard status == .running, currentIndex != nil,
              let index = currentMembers.first(where: { steps[$0].stepID == stepID }), steps[index].status == .running else { return false }
        let before = steps[index].progress
        steps[index].progress = progress
        noteSignal(of: stepID.uuidString, at: now)
        if before?.activity != progress.activity || before?.passNumber != progress.passNumber {
            log(.report, step: index, "Pass \(progress.passNumber): \(progress.activity)", at: now, signal: true)
            count(\.progressReports, of: stepID)
        }
        for bug in progress.bugs where !(before?.bugs.contains(bug) ?? false) { log(.bug, step: index, "Filed \(bug)", at: now, signal: true) }
        for fix in progress.fixes where !(before?.fixes.contains(fix) ?? false) { log(.fix, step: index, "Confirmed fix \(fix)", at: now, signal: true) }
        for blocker in progress.blockers where !(before?.blockers.contains(blocker) ?? false) { log(.report, step: index, "Blocker: \(blocker)", at: now, signal: true) }
        return true
    }

    /// A managed run (`plan.feature`) changes its own state: a decision, a finding, an external completion, a process. The timeline
    /// gets `event` when there is one.
    mutating func updateManaged(_ change: (inout CockpitManagedState) -> Void, event: String? = nil, now: Date = Date()) {
        guard plan.feature != nil else { return }
        var state = managed ?? CockpitManagedState()
        change(&state)
        managed = state
        if let event, !event.isEmpty { log(.managed, step: currentIndex, event, at: now) }
    }
}
