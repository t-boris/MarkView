import Foundation

extension IssueLifecycleContext {
    // MARK: Guidance

    /// The lifecycle rules for an AI session. Short on purpose: it is part of what every session is told.
    static let guidance = """
    Issue lifecycle: how features and bugs move through their statuses. MarkView checks every change against these rules, \
    records who made it, when, why and on what evidence, and refuses what the evidence does not support.

    Statuses
    - Feature: idea, exploring, draft, review, resolving, ready, implementing, implemented, verified, archived.
    - Bug: open, fixing, fixed, closed.
    - implemented / fixed: the work is delivered. verified / closed after a fix: the delivery was accepted. archived before \
    implemented, or a bug closed without a fix, is a cancellation, not a completion.

    Tools
    - markview_issue_context(issue): where one issue stands (status, outstanding work, the next steps open to you, history, \
    refused requests, sessions). Without issue: the issues in progress. Read it before you change a status and again after a \
    merge, a CI run or a release.
    - markview_attach_issue(issue, session?): declare that this session works on the issue. A session that MarkView did not \
    start counts only after this call.
    - markview_set_status(feature, status, reason?, evidence?) and markview_set_bug_status(id, status, reason?, evidence?, \
    duplicate_of?): request a step. MarkView applies it only when the rules and the evidence allow it and says what is missing \
    when they do not.
    - markview_get_feature / markview_get_bug: the full text, with requirements and acceptance criteria. Tick the criteria you \
    proved with markview_update_object (criteria_done).

    Rules
    1. Only a person in the MarkView window can force a status, and only with a reason. You never can: by_user: true on a tool \
    call does not make a request the person's. Never claim to be the person, to speak for them or to have their approval.
    2. Start: implementing / fixing needs start evidence: MarkView handed the issue to you (Implement with AI, Fix with AI) or \
    you called markview_attach_issue. Working from your own terminal, attach first.
    3. Completion: implemented is recorded when associated implementation lands on the default branch. Fixed also needs the \
    required checks and release. Your request succeeds only when that evidence is \
    complete. Missing, unavailable, stale or ambiguous evidence is never completion: unknown is not done.
    4. Acceptance: verified (feature) or closed after a fix (bug) needs your evidence text, what you verified and how, and for a \
    feature every acceptance criterion of its active requirements ticked. The work must already be implemented / fixed.
    5. Reopening: a person reopens an issue with a reason, or a bug report that is not closed as a duplicate or invalid names the \
    issue in regression_of. A failing check alone reopens nothing. New work that is independent of the finished work is not a \
    reopening: create a new feature or bug and name the finished one in `related`.
    6. A bug is closed without a fix only as a duplicate (duplicate_of) or with the validity check's finding that it is invalid \
    or already fixed.
    7. You may set the specification stages idea, exploring, draft, review and ready; resolving is the person's and MarkView's. \
    A person approves requirements, decisions and answers; you do not.
    8. Never edit a status in the Markdown files. An outside edit is recorded as unverified, never counts as completion and is \
    listed as a discrepancy.
    9. A refused request says what is missing: do that work or tell the person. Do not repeat it in other words or look for \
    another route to the same status.
    10. Report what MarkView accepted and what it refused. Do not call an issue complete before markview_issue_context says so.
    11. A feature that changes the UI needs a working HTML preview before ready and before implementing: an HTML file stored in \
    its folder and linked from its overview (markview_guide topic "feature"). The step is refused with the problem when the link \
    is missing or does not open; a feature that records no UI change needs none.
    """

    /// The guidance for a project: the standard text, and for a project whose statuses differ the statuses of its workflow.
    static func guidance(for workflow: ProjectWorkflow) -> String {
        let standard = ProjectWorkflow.standard
        if workflow.feature.statuses == standard.feature.statuses, workflow.bug.statuses == standard.bug.statuses { return guidance }
        func line(_ kind: IssueKind) -> String {
            workflow.lifecycle(kind).statuses.map { "\($0.id) (\($0.role.title.lowercased()))" }.joined(separator: ", ")
        }
        return guidance + """


        This project's workflow replaces the statuses above (name: \(workflow.name), revision \(workflow.revision)):
        - Feature: \(line(.feature)).
        - Bug: \(line(.bug)).
        - A completed status is delivered work; cancelled work is not a completion. Which transitions exist and what each needs is shown \
        by markview_issue_context for the issue.
        """
    }
}
