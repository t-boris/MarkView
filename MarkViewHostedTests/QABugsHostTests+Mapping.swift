import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension QABugChecks {
    func checkMapping() {
        let list = drafts()
        checkWhichChecksBecomeBugs(list: list)
        guard let main = candidate(list, branch: mainBranch), let declined = candidate(list, branch: declinedBranch),
              let slow = candidate(list, branch: slowBranch), let defect = candidate(list, finding: "f1"), let stale = candidate(list, finding: "f4") else {
            check("the bugs of the three checks and of the two defects exist", false)
            return
        }
        let bugs = MappedBugs(list: list, main: main, declined: declined, slow: slow, defect: defect, stale: stale)
        checkTitles(list: list, main: main, declined: declined, slow: slow)
        checkSeverities(bugs)
        checkFailedCheckBody(main: main)
        checkFailedStepAndFindings(main: main)
        checkFailedFindingsAndPictures(main: main)
        checkBlockedAndInterruptedBodies(main: main, declined: declined, slow: slow)
        checkDefectBodies(defect: defect, stale: stale)
        checkKeys(list: list, main: main, declined: declined, defect: defect)
        checkOddResults()
        checkFrames()
        checkTextHelpers()
    }

    func checkWhichChecksBecomeBugs(list: [QABugCandidate]) {
        check("one bug for each failed, blocked and interrupted check and each defect finding", list.count == 5)
        check("the checks come first in the order they were selected, then the defects",
              list.map(\.branch) == [mainBranch, declinedBranch, slowBranch, nil, nil] && list.map(\.findingID) == [nil, nil, nil, "f1", "f4"])
        check("a passed check has no bug", drafts(run([result(mainBranch, QACheckVerdict(outcome: .passed, reason: "ok"))]), findings: []).isEmpty)
        check("an uncovered check has no bug", drafts(run([result(mainBranch, QACheckVerdict(outcome: .uncovered, reason: "no fault seen"))]), findings: []).isEmpty)
        check("a branch with no result yet has no bug", drafts(run([]), findings: []).isEmpty)
        check("passed and uncovered next to a failure give only the failure",
              drafts(run([failedMain, result(declinedBranch, QACheckVerdict(outcome: .passed, reason: "ok")),
                          result(slowBranch, QACheckVerdict(outcome: .uncovered, reason: "x"))]), findings: []).map(\.branch) == [mainBranch])
        check("suggestions do not become bugs", candidate(list, finding: "f2") == nil && candidate(list, finding: "f3") == nil)
        check("every outcome that creates a bug has a title prefix and every candidate's outcome creates one",
              QAOutcome.allCases.allSatisfy { $0.createsBug == ($0.bugTitlePrefix != nil) } && list.compactMap(\.outcome).allSatisfy(\.createsBug))
    }

    func checkTitles(list: [QABugCandidate], main: QABugCandidate, declined: QABugCandidate, slow: QABugCandidate) {
        // Titles
        check("the title of a failed check carries the outcome, the branch and the reason",
              main.title == "QA failed: Main line — The confirmation is not shown after payment")
        check("the title of a blocked check carries the outcome and the branch", declined.title.hasPrefix("QA blocked: Card is declined — The application did not start"))
        check("the title of an interrupted check carries the outcome and the branch", slow.title.hasPrefix("QA interrupted: Payment is slow — Stopped from the run window"))
        check("the titles use QAOutcome.bugTitlePrefix",
              main.title.hasPrefix(QAOutcome.failed.bugTitlePrefix! + ": ") && declined.title.hasPrefix(QAOutcome.blocked.bugTitlePrefix! + ": ")
                  && slow.title.hasPrefix(QAOutcome.interrupted.bugTitlePrefix! + ": "))
        check("a defect finding's title starts with QA defect and has the finding's title",
              candidate(list, finding: "f1")?.title == "QA defect: Confirm button does nothing")
    }

    func checkSeverities(_ bugs: MappedBugs) {
        let (list, main, declined, slow) = (bugs.list, bugs.main, bugs.declined, bugs.slow)
        let (defect, stale) = (bugs.defect, bugs.stale)
        // Severities
        check("a failed check is high, a blocked one medium, an interrupted one low", main.severity == "high" && declined.severity == "medium" && slow.severity == "low")
        check("a defect finding keeps its own severity", defect.severity == "high" && stale.severity == "low")
        check("every severity is one of the project's bug severities", list.allSatisfy { FeatureVocabulary.severities.contains($0.severity) })
        let medium = drafts(findings: [finding("m", .init(node: "n2"), .init(kind: .defect, severity: .medium), "Medium defect", .init(isDefect: true))])
        check("a medium defect finding is medium", candidate(medium, finding: "m")?.severity == "medium")
    }

    func checkFailedCheckBody(main: QABugCandidate) {
        // Body of the failed check
        let body = main.body
        check("the body starts with the title as a heading", body.hasPrefix("# \(main.title)\n\n"))
        check("the body names the scenario", body.contains("Checkout with a card") && body.contains("`checkout`"))
        check("the body names the target and its kind", body.contains("the target Local (local)"))
        check("the body gives the addresses of the applications the branch uses, without credentials, query or fragment",
              body.contains("`http://localhost:3000/`") && body.contains("`https://admin.example.com/panel`")
                  && !body.contains("SECRET") && !body.contains("user:pw") && !body.contains("#frag"))
        check("the steps are listed in the order of the branch",
              inOrder(body, ["1. Action: Add a product to the cart", "2. Action: Pay with a valid card", "3. Check: Confirmation is shown",
                             "4. Action: Open the order list", "5. Check: The order is listed"]))
        check("a step names its actor and, with several applications, its application", body.contains("Open the orders page (Seller, Admin)"))
    }

    func checkFailedStepAndFindings(main: QABugCandidate) {
        let body = main.body
        let stepLines = lines(body)
        check("the step the verdict is about is marked and no other",
              stepLines.first { $0.contains("Confirmation is shown") && $0.hasPrefix("3.") }?.contains("failed here") == true
                  && stepLines.filter { $0.contains("failed here") }.count == 1)
        check("the body says what was expected at the failing check", body.contains("## Expected\n\nThe order confirmation is shown"))
        check("the body gives the verdict's reason and the step it concerns",
              body.contains("The check did not hold at the step \"Confirmation is shown\" (`n3`).") && body.contains("Reason: The confirmation is not shown after payment"))
        check("the body names the run and its times", body.contains("`20261109-101500-ab12`") && body.contains(QABugDrafts.iso(started)))
        check("the body names the video as a local file", body.contains("`.dde/qa/runs/20261109-101500-ab12/run.mp4`") && body.contains("not committed"))
        check("the body says when it was reported", body.contains("Reported: \(QABugDrafts.iso(now))"))
    }

    func checkFailedFindingsAndPictures(main: QABugCandidate) {
        let body = main.body
        check("the body lists the findings of the branch with their proposals",
              body.contains("**Confirm button does nothing** — defect, high, reported as a bug, step \"Confirmation is shown\"")
                  && body.contains("Proposal: Proposal for Confirm button does nothing") && body.contains("**Card field is cramped** — layout, medium, suggestion")
                  && body.contains("Proposal: Proposal for Card field is cramped") && body.contains("at 12.5 s of the video"))
        check("a finding of another branch is not listed", !body.contains("Decline wording is vague") && !body.contains("Orders list shows stale counts"))
        check("the picture sections are left to the filer", !body.contains("## Pictures") && !body.contains("!["))
        check("the pictures are the frames of the branch's findings, inside the run folder",
              main.pictures.map(\.file.path) == ["/tmp/qa-runs/20261109-101500-ab12/frames/0003.png", "/tmp/qa-runs/20261109-101500-ab12/frames/0002.png"])
        check("the picture label is the finding's title", main.pictures.first?.label == "Confirm button does nothing")
    }

    func checkBlockedAndInterruptedBodies(main: QABugCandidate, declined: QABugCandidate, slow: QABugCandidate) {
        // Body of the blocked and interrupted checks
        check("a blocked check says why it could not go on", declined.body.contains("The check could not go on at the step \"Card is declined\" (`a1`) because the application could not be launched."))
        check("a blocked check lists only its own steps in order",
              inOrder(declined.body, ["1. Action: Add a product", "2. Alternative: Card is declined", "3. Check: Decline message"]) && !declined.body.contains("Pay with a valid card"))
        check("a blocked check lists the findings of its branch", declined.body.contains("Decline wording is vague") && declined.body.contains("Proposal: Proposal for Decline wording is vague"))
        check("a blocked check has the block reason in its list", declined.body.contains("- Block reason: the application could not be launched"))
        check("an interrupted check says how it was stopped", slow.body.contains("The check was stopped (stopped by the user).") && slow.body.contains("- Interruption: stopped by the user"))
        check("the expectation of a blocked or interrupted check is that it reaches a verdict", slow.body.contains("reaches a verdict"))
        check("each outcome says so in its summary",
              main.body.contains("\" of the scenario \"Checkout with a card\" failed.") && declined.body.contains("was blocked.") && slow.body.contains("was interrupted."))
    }

    func checkDefectBodies(defect: QABugCandidate, stale: QABugCandidate) {
        // Body of the defect findings
        check("a defect's steps stop at its step", inOrder(defect.body, ["1. Action", "2. Action", "3. Check: Confirmation is shown"]) && !defect.body.contains("Open the order list"))
        check("a defect's step is marked", defect.body.contains("the finding is about this step"))
        check("a defect has what is wrong and the proposed change", defect.body.contains("## Actual\n\nDetail of Confirm button does nothing")
              && defect.body.contains("## Proposed change\n\nProposal for Confirm button does nothing"))
        check("a defect names its step, kind, run and video time",
              defect.body.contains("- Step: \"Confirmation is shown\" (`n3`)") && defect.body.contains("- Kind: defect") && defect.body.contains("`20261109-101500-ab12`")
                  && defect.body.contains("- At 12.5 s of the video"))
        check("a defect has the frame of its screen", defect.pictures.map(\.file.lastPathComponent) == ["0003.png"])
        check("a defect without a step has no steps and no picture outside the run folder", !stale.body.contains("Steps to reproduce") && stale.pictures.isEmpty)
        check("a defect names the application its screen belongs to", stale.body.contains("Admin at `https://admin.example.com/panel`"))
    }

    func checkKeys(list: [QABugCandidate], main: QABugCandidate, declined: QABugCandidate, defect: QABugCandidate) {
        // Keys
        check("the key of a check is the run and the branch", main.key == "20261109-101500-ab12:\(mainBranch)" && declined.key == "20261109-101500-ab12:\(declinedBranch)")
        check("the key of a finding is the run, finding and its id", defect.key == "20261109-101500-ab12:finding:f1")
        check("the keys are unique", Set(list.map(\.key)).count == list.count)
        check("the keys are the same when the candidates are made again", drafts().map(\.key) == list.map(\.key))
        check("the keys differ between runs", Set(drafts(run(id: "other", [failedMain, blockedDeclined, interruptedSlow])).map(\.key)).isDisjoint(with: Set(list.map(\.key))))
        check("the key does not depend on the findings or the video", drafts(findings: [], video: nil, folder: nil).prefix(3).map(\.key) == list.prefix(3).map(\.key))
        check("the key of a check cannot equal the key of a finding",
              QABugDrafts.key(run: "r", branch: "finding") != QABugDrafts.key(run: "r", finding: "x") && !QAScenario.isValidID("finding:x"))
        check("white space in a finding's id does not reach the key", QABugDrafts.key(run: "r", finding: "a b\tc") == "r:finding:a_b_c")
        check("a finding listed twice is one bug", drafts(findings: [confirmDefect, confirmDefect]).filter { $0.findingID == "f1" }.count == 1)
        check("a branch selected twice is one bug", drafts(run(selected: [mainBranch, mainBranch], [failedMain]), findings: []).count == 1)
    }

    func checkOddResults() {
        // Titles and text of odd results
        let messy = result(mainBranch, QACheckVerdict(outcome: .failed, reason: "Line one\nline two\t" + String(repeating: "word ", count: 80) + "\n## Fake heading\n- bullet", node: "n3"))
        let messyBug = drafts(run([messy]), findings: [])[0]
        check("a title is one line and not long", !messyBug.title.contains("\n") && messyBug.title.count <= 200 && messyBug.title.hasSuffix("…"))
        check("a title is cut between words", !messyBug.title.dropLast().hasSuffix("wor"))
        check("a reason cannot start a heading or a list in the body", !lines(messyBug.body).contains { $0.hasPrefix("## Fake") || $0.hasPrefix("- bullet") })
        let silent = drafts(run([result(mainBranch, QACheckVerdict(outcome: .blocked, reason: "", blockReason: .loginFailed))]), findings: [])[0]
        check("a title without a reason says the block reason", silent.title == "QA blocked: Main line — a login failed")
        let gone = drafts(run(selected: ["zz>yy"], [result("zz>yy", QACheckVerdict(outcome: .failed, reason: "x", node: "yy"))]), findings: [])[0]
        check("a branch the scenario no longer has is reported by its id", gone.title.hasPrefix("QA failed: zz>yy —") && gone.body.contains("no longer in the scenario"))
        check("a body without a video does not mention one", drafts(video: nil).first?.body.contains("Video") == false)
        check("no run folder means no pictures", drafts(folder: nil).allSatisfy { $0.pictures.isEmpty })
        let crowded = (1...10).map { finding("c\($0)", .init(node: "n3"), .init(kind: .layout, severity: .low), "Crowded \($0)", .init(isDefect: false, frame: "frames/\($0).png")) }
        let crowdedBug = drafts(run([failedMain]), findings: crowded)[0]
        check("a bug carries at most \(QABugDrafts.maxPictures) pictures", crowdedBug.pictures.count == QABugDrafts.maxPictures)
        let many = (1...30).map { finding("m\($0)", .init(node: "n3"), .init(kind: .layout, severity: .low), "Many \($0)", .init(isDefect: false)) }
        let manyBody = drafts(run([failedMain]), findings: many).first?.body ?? ""
        check("a check bug lists at most \(QABugDrafts.maxListedFindings) findings and counts the rest",
              manyBody.contains("**Many 20**") && !manyBody.contains("**Many 21**") && manyBody.contains("and 10 more"))
    }

    func checkFrames() {
        // Frames
        let folder = URL(fileURLWithPath: "/tmp/run", isDirectory: true)
        check("a frame inside the run folder resolves", QABugDrafts.frameURL("frames/a.png", in: folder)?.path == "/tmp/run/frames/a.png")
        check("a frame that leaves the run folder is refused", QABugDrafts.frameURL("../x.png", in: folder) == nil && QABugDrafts.frameURL("a/../../x.png", in: folder) == nil)
        check("an absolute frame is refused", QABugDrafts.frameURL("/etc/passwd", in: folder) == nil && QABugDrafts.frameURL("~/x.png", in: folder) == nil)
        check("an empty frame or none is refused", QABugDrafts.frameURL("", in: folder) == nil && QABugDrafts.frameURL(nil, in: folder) == nil && QABugDrafts.frameURL("a.png", in: nil) == nil)
        check("a frame that is the folder itself or has an empty part is refused", QABugDrafts.frameURL(".", in: folder) == nil && QABugDrafts.frameURL("a//b.png", in: folder) == nil)
    }

    func checkTextHelpers() {
        // Text helpers
        check("line puts text on one line", QABugDrafts.line(" a \n b\t\tc ", 50) == "a b c")
        check("line cuts with an ellipsis", QABugDrafts.line("abcdefghij", 5) == "abcd…")
        check("code uses a fence its own back ticks cannot end", QABugDrafts.code("a`b") == "`` a`b ``" && QABugDrafts.code("ab") == "`ab`")
    }
}
