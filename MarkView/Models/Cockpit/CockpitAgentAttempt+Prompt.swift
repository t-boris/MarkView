import Foundation

/// The assignment typed into the step's terminal.
extension CockpitAgentAttempt {
    func assignmentPrompt(for task: CockpitHostTask, ticket: UUID, readOnly: Bool) throws -> String {
        let data = try JSONEncoder().encode(task)
        let assignment = String(decoding: data, as: UTF8.self)
        let isFinalVerification = task.isFinalStep == true && task.recoveryAttempt == nil
        let readOnlyStepNote = (readOnly && task.recoveryAttempt == nil && !isFinalVerification)
            ? "This step is strictly read-only: perform ONLY read operations (do not edit source files, commit, create scenarios, modify bugs/issues, or deploy). MarkView enforces a read-only tool policy and audits the checkout before and after this step.\n"
            : ""
        let runContextBlock = Self.runContextNote(startedAt: runStartedAt, skippedSteps: ownerSkippedSteps, isFinalStep: isFinalVerification)
        return """
        \(Self.recoveryNote(for: task))This is one step of a user-approved Copilot Cockpit plan. Work only on the assignment below.
        The controls in the assignment bind you. MarkView refuses the MarkView tools they forbid and compares the project before and after your step:
        when fixes are disabled, report findings without changing source files; when deployment is disabled, do not deploy by any route;
        when filing bugs is disabled, describe problems in your report instead. A refused call is not a puzzle to get around: report it as a blocker.
        You cannot start or drive other agents through MarkView during a step.
        \(delegationRule)
        \(managedBrief ?? "")
        \(groupRule)
        \(supervisorRule(for: task, ticket: ticket))
        \(CockpitAgentAttempt.commitRule)
        When building is disabled, do not claim checks against a newly built version were performed. Build and checks are instructions only: MarkView cannot check them.
        If this assignment names qaScenarioID, MarkView will run that exact reviewed QA scenario after your report; do not run it separately.
        A prior result with continuedAfterFailure true is a step that failed and that the run went on past: take its blockers and the bugs it filed (progress.bugs) into account, and record a blocker when your assignment needs what it did not achieve.
        If isFinalStep is true, explicitly evaluate each success criterion against evidence, report unmet criteria as blockers, and report passed only if the criteria are met.
        \(readOnlyStepNote)\(runContextBlock)
        Use the available MarkView project and browser tools as appropriate. Once you have finished this step, call markview_cockpit_complete_step
        with ticket \(ticket.uuidString), passed, detail (evidence and blockers), build (the build identifier or an empty string), neededInput (when passed is false and you need specific input, credentials, or a decision from the person before retrying), and failureCause (when passed is false, choose the typed cause such as lint_failure, test_failure, build_failure, ci_failure, transient_failure, missing_evidence, authentication_required, approval_required, control_blocked, unknown_side_effects, needs_input, agent_unavailable, or other; use authentication_required ONLY for an actual login/MFA/credential/external authorization challenge, needs_input when the person must supply or confirm something, control_blocked when a MarkView tool refused a call because a control of the run is off, and agent_unavailable when you yourself cannot work whatever the assignment: your tools are missing, your quota is used up or your context is full). MarkView acts on the cause you choose and never reads it from the words of detail.
        While working, call markview_cockpit_report_progress with the same ticket to report the pass number, activity, scenario coverage, bugs, confirmed fixes, latest change, blockers, and build log path where known. On the final step include criteriaResults for every stated success criterion, with exact criterion text, met or unmet, and supporting evidence, and list any earlier recorded failures or bugs verified resolved in resolvedFailures.
        Report whether the completion condition was actually met. Your terminal session ends after your report; do not start subsequent steps.
        \(CockpitCuratorNote.block(inputs.liveNotes()).map { "\n" + $0 + "\n" } ?? "")
        Assignment and prior results (JSON):
        \(assignment)
        """
    }

    private static func recoveryNote(for task: CockpitHostTask) -> String {
        guard let attempt = task.recoveryAttempt else { return "" }
        if task.recoveryReadOnly == true {
            return "This is authorized read-only evidence recovery attempt \(attempt) after final verification. Perform ONLY read operations (do not edit source files, commit, create scenarios, file or update bugs, or deploy). Gather fresh evidence for the missing criteria from the workspace, priorResults, git, tests, or CI logs, then call markview_cockpit_complete_step with passed true and the evidence in detail so final verification can recheck.\n"
        }
        return "This is authorized bounded recovery attempt \(attempt) for a failed prerequisite or verification gap. Inspect the prior failure in priorResults, resolve the blocker within the approved controls so verification can re-check, and call markview_cockpit_complete_step with passed true when ready (or passed false with failureCause and neededInput stating the exact input or decision needed from the person if the blocker persists).\n"
    }

    private var delegationRule: String {
        guard let delegation else {
            return "Do not delegate any of this assignment: do not start subagents, agent teams, fleets, workflows or other agents. MarkView checks which processes of this terminal are still running when the step ends."
        }
        return "You may hand independent parts of this assignment to \(delegation). They stay within this assignment, its controls and your permissions. Wait for each to finish, or stop it, before you report, and list every delegated piece in delegates with its outcome: delegated work left outstanding fails the step, and MarkView checks which processes of this terminal are still running when the step ends."
    }

    private var groupRule: String {
        group == nil ? "" : "This step runs at the same time as other steps of the plan, in the same checkout. Do not change source files, do not commit and do not create scenarios: MarkView compares the project before the group and after its last step and fails every step of the group if anything changed. Report what needs changing instead."
    }

    private func supervisorRule(for task: CockpitHostTask, ticket: UUID) -> String {
        guard CockpitControls(storedJSON: task.controls).narrowed(by: inputs.liveCuts()).supervisor else {
            return "There is no supervisor in this run: the person answers. When you need a decision you cannot make from the assignment and the controls, call markview_cockpit_ask with ticket \(ticket.uuidString) and your question, and wait: MarkView shows it to the person, and the call returns with their answer, however long it takes. Do not print a question into the terminal instead. Decide what you can decide yourself, conservatively inside the controls, and say what you decided in your step report."
        }
        return "When you need a decision you cannot make from the assignment and the controls, call markview_cockpit_ask with ticket \(ticket.uuidString) and your question: the supervisor answers at once. Nobody else will be asked and nothing waits for a person, so do not print a question into the terminal and wait for it. If the answer says the matter is outside the plan, do not act on it: record it as a blocker."
    }
}
