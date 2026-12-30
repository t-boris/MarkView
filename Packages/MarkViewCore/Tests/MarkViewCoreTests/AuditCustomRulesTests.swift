import XCTest
@testable import MarkViewCore

final class AuditCustomRulesTests: XCTestCase {
    func testPatternRulesFindLinesInTheirFolders() {
        let rules = AuditCustomRules(rules: [
            .init(id: "log", title: "No console", kind: .pattern, statement: #"console\.log\("#, paths: ["src"]),
            .init(id: "off", title: "Off", kind: .pattern, statement: "a", enabled: false),
            .init(id: "bad", title: "Broken", kind: .pattern, statement: "("),
        ])
        let found = rules.matches(in: ["src/a.ts": "const a = 1\n  console.log(a)", "scripts/b.ts": "console.log(1)"])
        XCTAssertEqual(found, [.init(rule: "log", path: "src/a.ts", line: 2, note: "console.log(a)")])
    }

    func testWhatACheckAnswersForChangesWithTheRuleAndNotWithItsNameOrSwitch() {
        let rule = AuditCustomRule(id: "log", title: "No console", kind: .pattern, statement: "console", paths: ["src"])
        var renamed = rule, off = rule, reworded = rule, moved = rule, inWords = rule
        renamed.title = "Console is not a log"
        off.enabled = false
        reworded.statement = "console\\."
        moved.paths = ["src", "scripts"]
        inWords.kind = .words
        XCTAssertEqual(renamed.checkedText, rule.checkedText)
        XCTAssertEqual(off.checkedText, rule.checkedText)
        for changed in [reworded, moved, inWords] { XCTAssertNotEqual(changed.checkedText, rule.checkedText) }
    }

    func testASuggestionChangesWhatItNamesAndNothingElse() {
        var settings = AuditRuleSettings(), custom = AuditCustomRules()
        let add = AuditRuleSuggestion(kind: .missing, title: "Log errors", why: "", action: .addWords, statement: "Errors are logged")
        XCTAssertTrue(add.apply(to: &settings, custom: &custom))
        XCTAssertEqual(custom.rules.map(\.kind), [.words])
        let limit = AuditRuleSuggestion(kind: .noise, title: "", why: "", action: .setLimit, rule: "longFunction", warning: 80, high: 160)
        XCTAssertTrue(limit.apply(to: &settings, custom: &custom))
        XCTAssertEqual(settings.limit(.longFunction)?.warning, 80)
        let unknown = AuditRuleSuggestion(kind: .noise, title: "", why: "", action: .turnOff, rule: "nothing")
        XCTAssertFalse(unknown.apply(to: &settings, custom: &custom))
    }

    func testAnExemptFolderHidesOneRuleOnly() {
        var settings = AuditRuleSettings()
        settings.exempt = ["longFunction": ["src/legacy"]]
        let problem = { (rule: AuditRule, path: String) in
            AuditProblem(rule: rule, at: AuditProblemSite(path: path), found: AuditReading(level: .high, detail: ""))
        }
        XCTAssertFalse(settings.shows(problem(.longFunction, "src/legacy/a.ts")))
        XCTAssertTrue(settings.shows(problem(.longFunction, "src/legacy-new/a.ts")))
        XCTAssertTrue(settings.shows(problem(.largeFile, "src/legacy/a.ts")))
    }
}
