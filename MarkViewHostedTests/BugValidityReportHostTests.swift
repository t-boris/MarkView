import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private func check(_ name: String, _ condition: Bool, line: UInt = #line) {
    XCTAssertTrue(condition, name, line: line)
}

/// Answers of the assistant checked against an export of main: what is believed and what is downgraded.
@MainActor final class BugValidityAnswers {
    let work: URL
    let tree: URL
    let base: BugValidity.Baseline
    let report = "docs/bugs/BUG-001.md"
    let fm = FileManager.default

    init(work: URL, mainTip: String) {
        self.work = work
        tree = work.appendingPathComponent("tree")
        base = BugValidity.Baseline(ref: "origin/main", commit: mainTip, date: "2026-11-03", subject: "Fix")
        write("func handle() {}\n", to: "Sources/Fixed.swift", in: tree)
        write("func testHandle() {}\n", to: "Tests/FixedTests.swift", in: tree)
        write("# the report\n", to: "docs/bugs/BUG-001.md", in: tree)
        write("secret\n", to: "../outside.txt", in: tree)
    }

        func write(_ text: String, to path: String, in root: URL) {
            let url = root.appendingPathComponent(path)
            try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try! text.write(to: url, atomically: true, encoding: .utf8)
        }

        func fixed(basis: String = "fix-in-code", evidence: [[String: Any]]? = nil, explanation: String = "The empty list is now handled before the loop.",
                   reason: String = "handle() returns early on an empty list.") -> [String: Any] {
            ["outcome": "already-fixed", "reason": reason, "basis": basis, "explanation": explanation,
             "evidence": evidence ?? [["path": "Sources/Fixed.swift", "finding": "handle() checks isEmpty first."]]]
        }
        func verdict(_ object: [String: Any]?) -> BugValidity.Verdict { verdict(object, tree: tree) }
        func verdict(_ object: [String: Any]?, tree: URL?) -> BugValidity.Verdict {
            BugValidity.verdict(from: object, baseline: base, tree: tree, reportPath: report)
        }

    func checkBelievedAnswers() {
        let good = verdict(fixed())
        check("an affirmative, evidenced answer is already-fixed", good.outcome == .alreadyFixed && good.evidence.count == 1 && good.basis == .fixInCode && good.baseline == base)
        check("a test on main is evidence too", verdict(fixed(basis: "covered-by-test", evidence: [["path": "Tests/FixedTests.swift", "finding": "covers the empty list"]])).outcome == .alreadyFixed)
        check("a scenario that can no longer occur is evidence", verdict(fixed(basis: "scenario-removed")).outcome == .alreadyFixed)
    }

    func checkRejectedEvidence() {
        let notReproduced = verdict(fixed(basis: "could-not-reproduce"))
        check("inability to reproduce alone is not evidence (DEC-001)", notReproduced.outcome == .inconclusive && notReproduced.reason.contains("not evidence"))
        check("no basis is not evidence", verdict(fixed(basis: "none")).outcome == .inconclusive)
        check("an unknown basis is not evidence", verdict(fixed(basis: "i-looked")).outcome == .inconclusive)
        check("no evidence, no closure", verdict(fixed(evidence: [])).outcome == .inconclusive)
        check("evidence naming a file that main does not hold is rejected", verdict(fixed(evidence: [["path": "Sources/Imagined.swift", "finding": "x"]])).outcome == .inconclusive)
        check("evidence needs a finding", verdict(fixed(evidence: [["path": "Sources/Fixed.swift", "finding": "  "]])).outcome == .inconclusive)
        check("the report itself is not evidence that it was fixed", verdict(fixed(evidence: [["path": report, "finding": "says it is fixed"]])).outcome == .inconclusive)
        check("evidence cannot leave the export", verdict(fixed(evidence: [["path": "../outside.txt", "finding": "x"]])).outcome == .inconclusive
              && verdict(fixed(evidence: [["path": work.appendingPathComponent("outside.txt").path, "finding": "x"]])).outcome == .inconclusive)
        check("an explanation of why nothing more is needed is required", verdict(fixed(explanation: " ")).outcome == .inconclusive)
        check("one good piece among rejected ones is enough and only it is kept",
              { let v = verdict(fixed(evidence: [["path": "Sources/Imagined.swift", "finding": "x"], ["path": "./Sources/Fixed.swift", "finding": "handles it"]]))
                return v.outcome == .alreadyFixed && v.evidence.map(\.path) == ["Sources/Fixed.swift"] }())
        check("without an export to read nothing can be established", verdict(fixed(), tree: nil).outcome == .inconclusive)
    }

    func checkDowngradedAndUnreadableAnswers() {
        let notReproduced = verdict(fixed(basis: "could-not-reproduce"))
        check("the downgrade keeps the assistant's finding for the reader", notReproduced.reason.contains("handle() returns early"))
        check("a downgrade never carries evidence or an explanation", notReproduced.evidence.isEmpty && notReproduced.explanation.isEmpty && notReproduced.basis == .none)
        check("no answer is inconclusive", verdict(nil).outcome == .inconclusive)
        check("an unreadable outcome is inconclusive", verdict(["outcome": "probably-fine"]).outcome == .inconclusive && verdict([:]).outcome == .inconclusive)
        check("still-present passes through with its finding", verdict(["outcome": "still-present", "reason": "The loop still crashes."]).outcome == .stillPresent
              && verdict(["outcome": "still-present", "reason": "The loop still crashes."]).reason == "The loop still crashes.")
        check("inconclusive passes through with its reason", verdict(["outcome": "inconclusive", "reason": "Needs a running app."]).reason == "Needs a running app.")
        check("an inconclusive answer without a reason still says why", !verdict(["outcome": "inconclusive", "reason": ""]).reason.isEmpty)
        let long = verdict(fixed(explanation: String(repeating: "y", count: 9_000), reason: String(repeating: "x", count: 9_000)))
        check("long fields are cut", long.reason.count < 1_600 && long.explanation.count < 1_600)
    }
}

/// The report on disk after each verdict, and what a later rewrite keeps of it.
@MainActor struct BugValidityRecords {
    let base: BugValidity.Baseline
    let mainTip: String
    let good: BugValidity.Verdict
    let inconclusive: BugValidity.Verdict

        let reportText = """
        ---
        type: bug
        id: BUG-001
        title: List crashes
        status: open
        severity: high
        ready_to_fix: true
        issue: "#41"
        questions:
          - id: BQ-1
            text: Which list?
            status: answered
            answer: The empty one
        ---

        # List crashes

        ## Summary

        The list crashes when empty.

        ## Likely causes

        - no empty check

        ## Discussion

        ### User · 2026-11-02

        Still happens for me.

        ## Original description

        It crashes.
        """
        let today = "2026-11-04"

        func recorded(_ verdict: BugValidity.Verdict, in text: String? = nil) -> (front: FrontMatter, body: String, text: String) {
            var (front, body) = FrontMatter.split(text ?? reportText)
            BugValidity.record(verdict, today: today, front: &front, body: &body)
            return (front, body, front.join(body: body))
        }

    func checkClosure() -> (front: FrontMatter, body: String, text: String) {
        let closed = recorded(good)
        check("an already-fixed verdict does not write the status itself (the lifecycle service closes the report)", closed.front.string("status") == "open")
        check("the closure records the verification baseline (ref, commit, date)", closed.body.contains("`origin/main`") && closed.body.contains(String(mainTip.prefix(10))) && closed.body.contains("2026-11-03"))
        check("the closure records the evidence addressing the scenario", closed.body.contains("`Sources/Fixed.swift` — handle() checks isEmpty first."))
        check("the closure records why no further correction is needed", closed.body.contains("**Why no further correction is needed:** The empty list is now handled before the loop."))
        check("the closure is identified as automatic in the report", closed.body.contains("closed automatically on 2026-11-04"))
        check("the reason is visible in the conversation", closed.body.contains("### Validity check · 2026-11-04") && closed.body.contains("Closed automatically"))
        check("a closed report is not proposed as ready to hand off", closed.front.string("ready_to_fix").isEmpty)
        check("the rest of the report is untouched", closed.body.contains("The list crashes when empty.") && closed.body.contains("Still happens for me.")
              && closed.body.contains("## Original description") && closed.front.string("issue") == "#41" && closed.front.string("severity") == "high"
              && closed.front.string("title") == "List crashes")
        check("the questions are untouched", closed.text.contains("Which list?") && closed.text.contains("The empty one"))
        checkClosedReportLayout(closed)
        return closed
    }

    private func checkClosedReportLayout(_ closed: (front: FrontMatter, body: String, text: String)) {
        check("the section sits before the discussion and the original description",
              { let t = closed.body; return t.range(of: "## Validity check")!.lowerBound < t.range(of: "## Discussion")!.lowerBound
                && t.range(of: "## Discussion")!.lowerBound < t.range(of: "## Original description")!.lowerBound
                && t.range(of: "## Likely causes")!.lowerBound < t.range(of: "## Validity check")!.lowerBound }())
        let reread = FrontMatter.split(closed.text)
        check("the saved report reads back with the section", reread.0.string("status") == "open" && reread.0.isLossless
              && BugReportLayout.sections(reread.1).first { $0.heading == BugValidity.sectionName }?.text.contains("Sources/Fixed.swift") == true)
        check("closing makes no change to the GitHub link, so the manual Sync still finds it", reread.0.string("issue") == "#41")
    }

    func checkOpenOutcomes(after closed: (front: FrontMatter, body: String, text: String)) {
        let stayed = recorded(inconclusive)
        check("an inconclusive verdict leaves the status unchanged", stayed.front.string("status") == "open")
        check("it records the uncertainty and its reason", stayed.body.contains("**Outcome:** Inconclusive") && stayed.body.contains("**Reason:** Needs a running app."))
        check("it adds nothing to the conversation", !stayed.body.contains("### Validity check"))
        check("it does not touch a status that was fixing", recorded(inconclusive, in: reportText.replacingOccurrences(of: "status: open", with: "status: fixing")).front.string("status") == "fixing")
        let present = recorded(BugValidity.Verdict(outcome: .stillPresent, reason: "The loop still crashes.", baseline: base))
        check("still-present keeps the status and records the finding", present.front.string("status") == "open" && present.body.contains("Still present on main"))
        let twice = recorded(good, in: closed.text)
        check("a later check replaces the section instead of adding another", BugReportLayout.sections(twice.body).filter { $0.heading == BugValidity.sectionName }.count == 1)
        let none = recorded(BugValidity.inconclusive("No git.", baseline: nil))
        check("a check without a baseline says so", none.body.contains("no revision of main could be identified"))

        check("a check that found nothing new is not written again", BugValidity.isRecorded(inconclusive, today: "2026-12-01", in: stayed.body))
        check("a check on a newer main is written", !BugValidity.isRecorded(inconclusive, today: today, in: stayed.body.replacingOccurrences(of: String(mainTip.prefix(10)), with: "abcdef0123")))
        check("a changed outcome is written", !BugValidity.isRecorded(BugValidity.Verdict(outcome: .stillPresent, reason: "x", baseline: base), today: today, in: stayed.body))
        check("a closure is always written", !BugValidity.isRecorded(good, today: today, in: closed.body))

        let hostile = BugValidity.Verdict(outcome: .alreadyFixed, reason: "ok\n## Original description\nrewritten", basis: .fixInCode,
                                          evidence: [BugValidity.Evidence(path: "Sources/Fixed.swift", finding: "line\n## Summary\nfake")], explanation: "x\n## Discussion\ny", baseline: base)
        let safe = recorded(hostile)
        check("text from the assistant cannot create report sections", BugReportLayout.sections(safe.body).map(\.heading) == ["", "Summary", "Likely causes", "Validity check", "Discussion", "Original description"])
    }

    // What an analysis rewrite keeps: the evidence survives a later rewrite of the report.
    func checkRewrite(of closed: (front: FrontMatter, body: String, text: String)) {
        let generated: [(heading: String, text: String)] = [("Summary", "New summary."), ("Likely causes", "- new cause")]
        let rewritten = BugReportLayout.rewritten(closed.body, generated: generated, fallbackTitle: "List crashes")
        let rewrittenSections = BugReportLayout.sections(rewritten)
        check("a rewrite keeps the validity record as it was", rewrittenSections.first { $0.heading == BugValidity.sectionName }?.text == BugReportLayout.sections(closed.body).first { $0.heading == BugValidity.sectionName }?.text)
        check("a rewrite replaces the analysis's own sections and keeps the discussion and the original description",
              rewrittenSections.map(\.heading) == ["", "Summary", "Likely causes", "Validity check", "Discussion", "Original description"]
              && rewritten.contains("New summary.") && !rewritten.contains("The list crashes when empty.") && rewritten.contains("Still happens for me.") && rewritten.contains("It crashes."))
        check("a rewrite keeps the report's title", rewritten.hasPrefix("# List crashes"))
        let handwritten = "# Hand written\n\nSomething is wrong.\n\n## My notes\n\nsee screenshot\n\n## Validity check\n\n**Outcome:** Inconclusive\n"
        let adopted = BugReportLayout.rewritten(handwritten, generated: generated, fallbackTitle: "Hand written")
        check("a hand-written report becomes the original description and still keeps the record",
              BugReportLayout.sections(adopted).map(\.heading) == ["", "Summary", "Likely causes", "Validity check", "Original description"] && adopted.contains("see screenshot"))
        check("a report without a heading gets the fallback one", BugReportLayout.rewritten("text only", generated: generated, fallbackTitle: "T").hasPrefix("# T"))
    }

    func checkPrompt(report: String) {
        let prompt = BugValidity.prompt(reportPath: report, report: "It crashes.", baseline: base, hints: ["abc1234 Fix BUG-001"])
        check("the prompt names the baseline commit and says nothing uncommitted is visible", prompt.contains(mainTip.prefix(10)) && prompt.contains("nothing uncommitted") && prompt.contains("any other branch"))
        check("the prompt says not reproducing is not evidence", prompt.contains("NOT \nevidence") || prompt.contains("is NOT"))
        check("the prompt passes the commit hints as leads only", prompt.contains("abc1234 Fix BUG-001") && prompt.contains("never evidence by themselves"))
        check("the schema allows exactly the three outcomes", ((BugValidity.schema["properties"] as? [String: Any])?["outcome"] as? [String: Any])?["enum"] as? [String] == ["still-present", "already-fixed", "inconclusive"])
    }

    func checkNotes() {
        let unsureNote = BugValidity.note(for: inconclusive)
        check("the note for an inconclusive check keeps the uncertainty and its reason", unsureNote.contains("INCONCLUSIVE") && unsureNote.contains("Needs a running app.") && unsureNote.contains("do not present the bug as confirmed"))
        check("the note for a failed closure does not claim a closure", BugValidity.note(for: good, closeError: "disk full").contains("could not be closed")
              && !BugValidity.note(for: good, closeError: "disk full").contains("closed automatically"))
        check("the note for a present bug says so", BugValidity.note(for: BugValidity.Verdict(outcome: .stillPresent, reason: "crash", baseline: base)).contains("still present"))
    }
}
