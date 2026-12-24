import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private func check(_ name: String, _ condition: Bool, line: UInt = #line) {
    XCTAssertTrue(condition, name, line: line)
}

/// The gate before an analysis and the one way into it.
@MainActor struct BugValidityGateChecks {
    let good: BugValidity.Verdict
    let inconclusive: BugValidity.Verdict
    let present: BugValidity.Verdict

    private final class Trace { var events: [String] = []; var notes: [String] = [] }

    private func gate(_ trace: Trace, verdict: BugValidity.Verdict?, saveError: String? = nil) -> BugValidity.Gate {
            BugValidity.Gate(verify: { trace.events.append("verify"); return verdict },
                             save: { v in trace.events.append("save:\(v.outcome.rawValue)"); return saveError })
    }

    // The gate may be entered from a background task and verification may suspend.
    // Every callback that touches app state must still run on the main actor.
    func checkCallbacksStayOnMainActor() async {
        let present1 = present
        let actorCheck = await Task.detached {
            let gate = await BugValidity.Gate(verify: {
                await Task.yield()
                precondition(Thread.isMainThread)
                return present1
            }, save: { _ in
                precondition(Thread.isMainThread)
                return nil
            })
            await BugValidity.Entry.investigate(gate: gate, analyze: { _ in
                precondition(Thread.isMainThread)
            })
            return true
        }.value
        check("entry callbacks stay on the main actor after suspension", actorCheck)
    }

    func checkInvestigate() async {
        // Investigate.
        let present1 = present
        var t = Trace()
        await BugValidity.Entry.investigate(gate: gate(t, verdict: present1)) { p in t.events.append("analyze"); t.notes.append(p.note) }
        check("investigate: the check comes first, then the analysis", t.events == ["verify", "save:still-present", "analyze"])
        check("investigate: the analysis is told the outcome", t.notes.first?.contains("still present") == true)

        t = Trace()
        await BugValidity.Entry.investigate(gate: gate(t, verdict: inconclusive)) { p in t.events.append("analyze"); t.notes.append(p.note) }
        check("inconclusive: the status is kept, the analysis continues and is told the uncertainty", t.events == ["verify", "save:inconclusive", "analyze"] && t.notes.first?.contains("INCONCLUSIVE") == true)

        t = Trace()
        await BugValidity.Entry.investigate(gate: gate(t, verdict: good)) { _ in t.events.append("analyze") }
        check("already fixed and saved: the investigation stops, nothing is analysed", t.events == ["verify", "save:already-fixed"])

        t = Trace()
        await BugValidity.Entry.investigate(gate: gate(t, verdict: good, saveError: "disk full")) { p in t.events.append("analyze"); t.notes.append(p.note) }
        check("already fixed but the save failed: no stop, the analysis is told the closure failed", t.events == ["verify", "save:already-fixed", "analyze"] && t.notes.first?.contains("disk full") == true)

        t = Trace()
        await BugValidity.Entry.investigate(gate: gate(t, verdict: nil)) { _ in t.events.append("analyze") }
        check("a stopped check runs nothing else", t.events == ["verify"])
    }
}

private func count(_ needle: String, in text: String) -> Int { text.components(separatedBy: needle).count - 1 }

/// The one entry point through the gate, as the app's sources wire it.
private func checkBugValidityWiring() {
    let repositoryRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    func source(_ path: String) -> String { (try? String(contentsOf: repositoryRoot.appendingPathComponent(path), encoding: .utf8)) ?? "" }
    // The sources are split by concern; every check reads all the parts of what it is about.
    func sources(_ folder: String, _ isPart: (String) -> Bool = { _ in true }) -> String {
        ((try? FileManager.default.contentsOfDirectory(atPath: repositoryRoot.appendingPathComponent(folder).path)) ?? []).sorted()
            .filter { $0.hasSuffix(".swift") && isPart($0) }
            .map { source(folder + "/" + $0) }.joined(separator: "\n")
    }
    // The whole folder: a second way into the gate or the analysis anywhere in the lifecycle models fails the counts.
    let intake = sources("MarkView/Models/Lifecycle")
    let panel = sources("MarkView/Views/Lifecycle") { $0.hasPrefix("FeaturePanel") }
    let validity = sources("MarkView/Models/Lifecycle") { $0.hasPrefix("BugValidity") || $0.hasPrefix("FeatureBugValidity") || $0 == "BugReportLayout.swift" }
    check("the sources are readable", !intake.isEmpty && !panel.isEmpty && !validity.isEmpty)
    checkInvestigateIsTheOneEntry(intake: intake, panel: panel)
    checkVerificationStaysReadOnly(validity: validity, source: source)
}

private func checkInvestigateIsTheOneEntry(intake: String, panel: String) {
    check("Investigate is the one entry point through the gate", count("validityGate(for: url)", in: intake) == 1
          && intake.contains("BugValidity.Entry.investigate"))
    check("the analysis is reached only through Investigate", count("analyzeBug(url, validity:", in: intake) == 1 && !panel.contains("analyzeBug("))
    check("selecting a bug starts no analysis: the only call from the panel is the Investigate button", count("investigateBug(", in: panel) == 1 && panel.contains("SmallButton(title: \"Investigate\""))
}

private func checkVerificationStaysReadOnly(validity: String, source: (String) -> String) {
    check("automatic closure never touches GitHub", !validity.contains("createIssue") && !validity.contains("commentOnIssue") && !validity.contains("closeIssue")
          && !validity.contains("updateIssue") && !validity.contains("gitHubClient(") && !validity.contains("IssueSync"))
    check("the verification reads the export, not the project", source("MarkView/Models/Lifecycle/FeatureBugValidity.swift").contains("readable: export.tree"))
    let completion = source("MarkView/Models/AI/CLICompletion.swift") + source("MarkView/Models/AI/KeptSessions.swift")
    check("the assistant stays read-only (no write tools were added)", !completion.contains("\"Write\"") && !completion.contains("\"Edit\""))
}

extension EditorHostTests {
    @MainActor func testBugValidityAndRecordedDecisions() async throws {
        // MARK: - Git fixtures

        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("bug-validity-tests-" + UUID().uuidString)
        try! fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let repositories = BugValidityRepositories(work: work)
        let (project, mainTip) = repositories.makeProjectWithRemote()
        let identified = await repositories.checkBaseline(project: project, mainTip: mainTip)
        let baseline = try XCTUnwrap(identified, "main is identified")
        await repositories.checkExport(of: baseline, project: project)
        await repositories.checkCommitHints(on: baseline, project: project)
        await repositories.checkRepositoriesWithoutRemote()
        await repositories.checkProjectBelowRepositoryRoot()
        await repositories.checkFailedExport(project: project)

        // MARK: - The answer is checked before it is believed (REQ-002, REQ-004, REQ-005, DEC-001)

        let answers = BugValidityAnswers(work: work, mainTip: mainTip)
        answers.checkBelievedAnswers()
        answers.checkRejectedEvidence()
        answers.checkDowngradedAndUnreadableAnswers()

        // MARK: - The report: closure, evidence, retention (REQ-002, REQ-005, DEC-003)

        let records = BugValidityRecords(base: answers.base, mainTip: mainTip, good: answers.verdict(answers.fixed()),
                                         inconclusive: BugValidity.inconclusive("Needs a running app.", baseline: answers.base))
        let closed = records.checkClosure()
        records.checkOpenOutcomes(after: closed)
        records.checkRewrite(of: closed)

        // MARK: - The prompt and the note

        records.checkPrompt(report: answers.report)
        records.checkNotes()

        // MARK: - The gate and the way in (REQ-001, REQ-003, REQ-004, DEC-004; a discussion turn does not check, BUG-141)

        let gates = BugValidityGateChecks(good: records.good, inconclusive: records.inconclusive,
                                          present: BugValidity.Verdict(outcome: .stillPresent, reason: "crash", baseline: answers.base))
        await gates.checkCallbacksStayOnMainActor()
        await gates.checkInvestigate()

        // MARK: - The wiring in the sources

        checkBugValidityWiring()
    }
}
