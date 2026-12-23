import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Handoff block, list, start evidence and rule variants.
extension LifecycleContextChecks {
    func handoffBlockNamesTheIssueAndItsSteps() {
        let steps = LifecyclePolicy.nextSteps(.init(kind: .feature, status: "ready", actor: .ai, evidence: .none))
        let block = IssueLifecycleContext.handoffBlock(kind: .feature, issue: "export-pdf", status: "ready", nextSteps: steps)
        let count = lineCount(block)
        check("the handoff block is 6 to 10 lines", count >= 6 && count <= 10)
        check("it names the issue and status", has(block, "feature export-pdf (status: ready)"))
        check("it points at the context tool with the issue", has(block, "markview_issue_context(issue: \"export-pdf\")"))
        check("it names the status tool for a feature", has(block, "markview_set_status"))
        check("it says the handoff is the start evidence", has(block, "This handoff is your start evidence"))
        check("it forbids editing the Markdown status", has(block, "never by editing the Markdown files"))
        check("it says a feature is implemented on landing", has(block, "MarkView records implemented when associated implementation lands on the default branch"))
        check("it still allows asking, and refuses early asks", has(block, "you may ask with markview_set_status") && has(block, "refused with what is missing"))
        check("a feature's block asks for the Feature trailer", has(block, "write \"Feature: export-pdf\" on a line of its own"))
        check("it says acceptance needs evidence and ticked criteria", has(block, "verified / closed after a fix needs your evidence text") && has(block, "every acceptance criterion ticked"))
        check("it says the agent is not the person", has(block, "You are not the person") && has(block, "by_user: true does not change that"))
        check("it lists the next steps without the start condition", has(block, "Next steps open to you from ready: implementing; implemented (needs delivery evidence); archived."))
        check("it leaves out the specification stages", !has(block, "exploring"))

        let bugSteps = LifecyclePolicy.nextSteps(.init(kind: .bug, status: "open", actor: .ai, evidence: .none))
        let bug = IssueLifecycleContext.handoffBlock(kind: .bug, issue: "BUG-012", status: " Open ", nextSteps: bugSteps)
        check("a bug names its own tool and status", has(bug, "bug BUG-012 (status: open)") && has(bug, "markview_set_bug_status") && !has(bug, "(markview_set_status)"))
        check("a bug lists fixing, fixed and closed", has(bug, "fixing; fixed (needs delivery evidence); closed (needs duplicate_of or the validity finding)"))
        check("a bug block is also 6 to 10 lines", lineCount(bug) >= 6 && lineCount(bug) <= 10)
        check("a bug block has no Feature trailer line", !has(bug, "Feature:"))

        let nothing = IssueLifecycleContext.handoffBlock(kind: .feature, issue: "export-pdf", status: "archived", nextSteps: [])
        check("with no steps it says to ask the person", has(nothing, "none; ask the person"))
    }

    func listShowsEveryIssueOnce() {
        check("an empty list says how to proceed", has(IssueLifecycleContext.listText([]), "No issue is in progress and no session is attached.")
              && has(IssueLifecycleContext.listText([]), "markview_attach_issue"))
        let lines = [
            IssueSummaryLine(kind: .bug, issue: "BUG-012", title: "Crash on export", status: "fixing", completionLabel: "not complete",
                             sessions: [attachment("b1", .init(issue: "BUG-012", kind: .bug, seen: 30))]),
            IssueSummaryLine(kind: .feature, issue: "zeta", title: "Zeta", status: "implementing", sessions: []),
            IssueSummaryLine(kind: .feature, issue: "export-pdf", title: "Export to PDF", status: " Implementing ", completionLabel: "overridden",
                             sessions: [attachment("s1", .init(seen: 20)), attachment("s2")]),
        ]
        let text = IssueLifecycleContext.listText(lines)
        let rows = text.components(separatedBy: "\n")
        check("the list has a header, a row per issue and a footer", rows.count == 5 && has(rows[0], "(3):") && has(rows[4], "markview_issue_context"))
        check("features come first, by name, then bugs", has(rows[1], "feature export-pdf") && has(rows[2], "feature zeta") && has(rows[3], "bug BUG-012"))
        check("a row has the status and completion label", has(rows[1], "[implementing]; overridden"))
        check("a row counts attached and seen sessions", has(rows[1], "sessions: 2 attached, 1 seen") && has(rows[3], "sessions: 1 attached, 1 seen"))
        check("a row without a session says none", has(rows[2], "sessions: none"))
        check("the list is deterministic", text == IssueLifecycleContext.listText(lines.reversed()))
    }

    func startEvidenceComesFromSessions() {
        check("no session is no evidence", SessionAttachment.startEvidence([]) == nil)
        if case .handoff(let tool, let when)? = SessionAttachment.startEvidence([attachment("s1", .init(tool: "codex", since: 5, via: .handoff))]) {
            check("a handoff is handoff evidence", tool == "codex" && when == at(5))
        } else { check("a handoff is handoff evidence", false) }
        if case .attached(let session, _)? = SessionAttachment.startEvidence([attachment("s9", .init(since: 9)), attachment("s2", .init(since: 4))]) {
            check("the earliest attachment counts", session == "s2")
        } else { check("an attachment is attached evidence", false) }
    }

    func contextNamesTheRuleVariant() {
        var workflow = ProjectWorkflow.standard
        workflow.variants.append(VariantTemplate.manualWork.variant(kind: .feature, id: "by-hand"))
        let input = IssueContextInput(kind: .feature, issue: "export-pdf", title: "Export to PDF", status: "ready", history: history([]),
                                      delivery: .notCollected, actor: .human, workflow: workflow, variantID: "by-hand")
        let text = IssueLifecycleContext.text(input)
        check("the context names the rule variant and what it requires", text.contains("Rule variant: Manual work, accepted by a person") && text.contains("accepted by: a person"))
        check("a variant that accepts a note says a note starts the work", text.contains("a person writes a note that manual work has started"))
        let standardText = IssueLifecycleContext.text(featureInput(status: "ready", delivery: .notCollected, .init(actor: .human)))
        check("the standard variant does not offer a note", !standardText.contains("a person writes a note"))
        check("the standard variant is named too", standardText.contains("Rule variant: Standard feature"))

        let ai = IssueContextInput(kind: .feature, issue: "export-pdf", title: "Export to PDF", status: "implemented", history: history([]),
                                   delivery: .complete(summary: ["PR #7 merged"]), actor: .ai, workflow: workflow, variantID: "by-hand")
        check("under a person-only variant an AI is told a person must accept", IssueLifecycleContext.text(ai).contains("a person's acceptance"))

        let problem = IssueContextInput(kind: .feature, issue: "export-pdf", title: "Export to PDF", status: "ready", history: history([]),
                                        delivery: .notCollected, actor: .ai, workflowProblem: "The project workflow file cannot be used (the file is not a JSON object).")
        check("a workflow that cannot be read is said to be replaced by the standard rules", IssueLifecycleContext.text(problem).contains("The standard rules apply until it is repaired."))

        check("the guidance is the standard text for the standard workflow", IssueLifecycleContext.guidance(for: .standard) == IssueLifecycleContext.guidance)
        var custom = ProjectWorkflow.standard
        custom.bug.statuses = custom.bug.statuses.map { WorkflowStatus(id: $0.id == "fixing" ? "doing" : $0.id, role: $0.role) }
        check("the guidance names the statuses of a different workflow", IssueLifecycleContext.guidance(for: custom).contains("doing (active)"))

        let note = TransitionRecord(phase: .evidence, command: "e1", kind: .feature, issue: "export-pdf", actor: .human("Boris"), at: Date(), reason: "Started by hand",
                                    humanEvidence: .start)
        let withNote = IssueContextInput(kind: .feature, issue: "export-pdf", title: "Export to PDF", status: "ready", history: history([note]),
                                         delivery: .notCollected, actor: .human, workflow: workflow, variantID: "by-hand")
        check("a pending start note makes the start step need nothing more", !IssueLifecycleContext.text(withNote).contains("ready → implementing (start): needs start evidence"))
    }
}
