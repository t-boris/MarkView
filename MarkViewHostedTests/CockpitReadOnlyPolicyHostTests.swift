import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testFinalVerificationReadOnlyPolicyAndAudit() {
        let open = fullyOpenControls
        let readOnlyPolicy = CockpitStepPolicy(controls: open, readOnly: true)
        XCTAssertTrue(readOnlyPolicy.readOnly)
        XCTAssertFalse(readOnlyPolicy.fileBugs)
        XCTAssertFalse(readOnlyPolicy.fixBugs)
        XCTAssertNil(readOnlyPolicy.deploymentTarget)

        assertReadOnlyToolDecisions(readOnlyPolicy)
        assertCutsKeepReadOnly(readOnlyPolicy)
        assertForbiddenChangesAudit(controls: open)
        assertFinalStepRunRules()
    }

    private var fullyOpenControls: CockpitControls {
        var open = CockpitControls()
        open.fileBugs = true
        open.fixBugs = true
        open.createScenarios = true
        open.deployment = "Production"
        return open
    }

    private func refusalMessage(_ policy: CockpitStepPolicy, _ tool: String, _ arguments: [String: Any] = [:]) -> String? {
        if case .refuse(let message) = cockpitDecision(policy, tool, arguments) { return message }
        return nil
    }

    private func assertReadOnlyToolDecisions(_ readOnlyPolicy: CockpitStepPolicy) {
        // Read-only final verification allows .report, .read, and read-only browser tools.
        let allowedTools: [(String, [String: Any])] = [
            ("markview_cockpit_report_progress", [:]),
            ("markview_cockpit_complete_step", [:]),
            ("markview_cockpit_ask", [:]),
            ("markview_cockpit_findings", [:]),
            ("markview_list_bugs", [:]),
            ("markview_get_feature", ["feature": "demo"]),
            ("markview_deployments_status", ["environment": "prod"]),
            ("browser_tabs", [:]),
            ("browser_snapshot", [:]),
            ("browser_screenshot", [:]),
            ("browser_console", [:]),
            ("browser_wait_for", [:])
        ]
        for (tool, args) in allowedTools {
            XCTAssertTrue(cockpitAllows(readOnlyPolicy, tool, args), "Read-only policy should allow \(tool)")
        }

        // Read-only final verification refuses ALL write/mutating tools even with fully open controls.
        let refusedTools: [(String, [String: Any])] = [
            ("markview_create_bug", ["title": "Bug"]),
            ("markview_set_bug_status", ["status": "fixing"]),
            ("markview_set_bug_status", ["status": "open"]),
            ("markview_set_bug_status", ["status": "closed"]),
            ("markview_add_requirement", ["feature": "demo"]),
            ("markview_update_feature", ["feature": "demo"]),
            ("markview_deployments_run", ["environment": "prod", "command": "uptime"]),
            ("markview_deployments_propose", ["environment": "prod"]),
            ("markview_confirm_delivery", ["issue": "demo"]),
            ("markview_agent_start", [:]),
            ("browser_click", ["ref": "e1"]),
            ("browser_type", ["ref": "e1", "text": "hello"]),
            ("browser_navigate", ["url": "https://example.invalid"]),
            ("browser_evaluate", ["script": "1 + 1"])
        ]
        for (tool, args) in refusedTools {
            let reason = refusalMessage(readOnlyPolicy, tool, args)
            XCTAssertNotNil(reason, "Read-only policy must refuse \(tool)")
            XCTAssertTrue(reason?.lowercased().contains("read-only") == true, "Refusal for \(tool) should explain read-only enforcement: \(reason ?? "")")
        }
    }

    private func assertCutsKeepReadOnly(_ readOnlyPolicy: CockpitStepPolicy) {
        // readOnly == true is preserved across narrowed(by:) with both empty and active live cuts.
        var allCuts = CockpitLiveSwitches()
        allCuts.fileBugsCut = true
        allCuts.fixBugsCut = true
        allCuts.deploymentCut = true
        allCuts.supervisorCut = true
        let narrowedEmpty = readOnlyPolicy.narrowed(by: CockpitLiveSwitches())
        let narrowedWithCuts = readOnlyPolicy.narrowed(by: allCuts)
        XCTAssertTrue(narrowedEmpty.readOnly)
        XCTAssertEqual(narrowedEmpty, readOnlyPolicy)
        XCTAssertTrue(narrowedWithCuts.readOnly)
        XCTAssertEqual(narrowedWithCuts, readOnlyPolicy)
        XCTAssertFalse(cockpitAllows(narrowedWithCuts, "markview_create_bug"))
        XCTAssertFalse(cockpitAllows(narrowedWithCuts, "browser_click"))
        XCTAssertTrue(cockpitAllows(narrowedWithCuts, "markview_list_bugs"))
        XCTAssertTrue(cockpitAllows(narrowedWithCuts, "browser_snapshot"))
    }

    private func assertForbiddenChangesAudit(controls open: CockpitControls) {
        // Audit with changes: .forbidden rejects source edits, commits, and scenario creation even when fixBugs & createScenarios are true.
        typealias Snap = CockpitStepAudit.Snapshot
        let before = Snap(isGitRepository: true, head: "aaaaaaa1", files: [:], scenarios: ["existing"])
        XCTAssertTrue(CockpitStepAudit.violations(before: before, after: before, controls: open, changes: .forbidden).isEmpty)

        let sourceEdit = CockpitStepAudit.violations(
            before: before,
            after: Snap(isGitRepository: true, head: "aaaaaaa1", files: ["Sources/Feature.swift": "h1"], scenarios: ["existing"]),
            controls: open,
            changes: .forbidden
        )
        XCTAssertEqual(sourceEdit.count, 1)
        XCTAssertTrue(sourceEdit[0].contains("Sources/Feature.swift"))

        let commitMade = CockpitStepAudit.violations(
            before: before,
            after: Snap(isGitRepository: true, head: "bbbbbbb2", files: [:], scenarios: ["existing"]),
            controls: open,
            changes: .forbidden
        )
        XCTAssertEqual(commitMade.count, 1)
        XCTAssertTrue(commitMade[0].contains("commit"))

        let scenarioCreated = CockpitStepAudit.violations(
            before: before,
            after: Snap(isGitRepository: true, head: "aaaaaaa1", files: [:], scenarios: ["existing", "added-scenario"]),
            controls: open,
            changes: .forbidden
        )
        XCTAssertEqual(scenarioCreated.count, 1)
        XCTAssertTrue(scenarioCreated[0].contains("scenario"))
        XCTAssertTrue(scenarioCreated[0].contains("added-scenario"))

        let allThreeViolations = CockpitStepAudit.violations(
            before: before,
            after: Snap(isGitRepository: true, head: "bbbbbbb2", files: ["Sources/Feature.swift": "h1"], scenarios: ["existing", "added-scenario"]),
            controls: open,
            changes: .forbidden
        )
        XCTAssertEqual(allThreeViolations.count, 3)
    }

    @MainActor private func assertFinalStepRunRules() {
        // Managed run change rules keep read-only final recovery forbidden while CI repair recovery is allowed.
        XCTAssertEqual(CockpitManagedRun.changeRule(for: .final, recoveryAttempt: nil), .forbidden)
        XCTAssertEqual(CockpitManagedRun.changeRule(for: .final, recoveryAttempt: 1, readOnlyRecovery: true), .forbidden)
        XCTAssertEqual(CockpitManagedRun.changeRule(for: .checks, recoveryAttempt: 1, readOnlyRecovery: false), .allowed)
        XCTAssertEqual(CockpitManagedRun.changeRule(for: .checks, recoveryAttempt: nil), .forbidden)

        // Final step context note explicitly instructs the agent that final verification is strictly read-only.
        let finalContext = CockpitAgentAttempt.runContextNote(startedAt: nil, skippedSteps: [], isFinalStep: true)
        XCTAssertTrue(finalContext.contains("Final verification is strictly read-only"))
        XCTAssertTrue(finalContext.contains("perform ONLY read operations"))
        XCTAssertTrue(finalContext.contains("read-only tool policy"))
        XCTAssertEqual(CockpitAgentAttempt.runContextNote(startedAt: nil, skippedSteps: [], isFinalStep: false), "")
    }
}
