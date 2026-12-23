import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

struct QASeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}

extension QARetentionChecks {
    /// The requirements a rule under test did not meet.
    struct RuleAnswers {
        var failed: [String] = []
        mutating func expect(_ name: String, _ condition: Bool) { if !condition { failed.append(name) } }
    }

    /// Every requirement of the rule as one question per line. Returns the names of the lines that failed, so that the real rule must answer
    /// all of them and each wrong rule below must fail at least one.
    func ruleFailures(_ rule: Rule) -> [String] {
        var answers = RuleAnswers()
        let eight = (1...8).map { entry($0) }
        askAboutLimit(rule, eight: eight, answers: &answers)
        askAboutNamedRuns(rule, eight: eight, answers: &answers)
        askAboutRunInProgress(rule, eight: eight, answers: &answers)
        askAboutEqualTimes(rule, eight: eight, answers: &answers)
        askAboutPlaces(rule, eight: eight, answers: &answers)
        return answers.failed
    }

    func askAboutLimit(_ rule: Rule, eight: [QARunRetention.Entry], answers: inout RuleAnswers) {
        answers.expect("keeps the newest 5 and deletes the rest, oldest first", rule(eight, [], nil, 5) == names([1, 2, 3]))
        answers.expect("the order of the input does not matter", rule(eight.reversed(), [], nil, 5) == names([1, 2, 3]))
        answers.expect("fewer runs than the limit: nothing goes", rule(Array(eight.prefix(3)), [], nil, 5).isEmpty)
        answers.expect("exactly the limit: nothing goes", rule(Array(eight.prefix(5)), [], nil, 5).isEmpty)
        answers.expect("no runs: nothing goes", rule([], [], nil, 5).isEmpty)
        answers.expect("one more than the limit: only the oldest goes", rule(Array(eight.prefix(6)), [], nil, 5) == names([1]))
    }

    func askAboutNamedRuns(_ rule: Rule, eight: [QARunRetention.Entry], answers: inout RuleAnswers) {
        answers.expect("a run a bug names stays, however old", rule(eight, [runName(1)], nil, 5) == names([2, 3]))
        answers.expect("two named runs stay", rule(eight, [runName(1), runName(3)], nil, 5) == names([2]))
        answers.expect("a named run among the newest takes no extra place", rule(eight, [runName(7)], nil, 5) == names([1, 2, 3]))
        answers.expect("every run named: nothing goes", rule(eight, Set(eight.map(\.id)), nil, 5).isEmpty)
        answers.expect("a name that is no run changes nothing", rule(eight, ["20250101-000000-zzzz"], nil, 5) == names([1, 2, 3]))
    }

    func askAboutRunInProgress(_ rule: Rule, eight: [QARunRetention.Entry], answers: inout RuleAnswers) {
        answers.expect("the run in progress on the list is never deleted", rule(eight, [], runName(1), 5) == names([2, 3]))
        answers.expect("a run in progress with no record yet holds one of the places", rule(Array(eight.prefix(5)), [], "20261110-109900-new1", 5) == names([1]))
        answers.expect("a run in progress with no record yet, among many older ones", rule(eight, [], "20261110-109900-new1", 5) == names([1, 2, 3, 4]))
        answers.expect("a run in progress that is on the list holds no further place", rule(eight, [], runName(8), 5) == names([1, 2, 3]))
        answers.expect("a run in progress is never deleted even at no places", rule(eight, [], runName(1), 0).contains(runName(1)) == false)

        answers.expect("a run that has not ended is never deleted", rule([entry(1, finished: false)] + (2...8).map { entry($0) }, [], nil, 5) == names([2, 3]))
        answers.expect("a run that has not ended is counted by its time", rule((1...7).map { entry($0, finished: $0 != 7) }, [], nil, 5) == names([1, 2]))
    }

    func askAboutEqualTimes(_ rule: Rule, eight: [QARunRetention.Entry], answers: inout RuleAnswers) {
        let tied = "bcdefgh".map { QARunRetention.Entry(id: "20261110-100000-a\($0)1", startedAt: base, isFinished: true) }
        answers.expect("equal start times: the higher ids are the newer", rule(tied, [], nil, 5) == ["20261110-100000-ab1", "20261110-100000-ac1"])
        answers.expect("equal start times: the answer does not depend on the order",
               (0..<12).allSatisfy { seed in
                   var generator = QASeededGenerator(seed: UInt64(seed + 1))
                   return rule(tied.shuffled(using: &generator), [], nil, 5) == ["20261110-100000-ab1", "20261110-100000-ac1"]
               })
        answers.expect("a run listed twice is answered once", rule(eight + [eight[0]], [], nil, 5) == names([1, 2, 3]))
    }

    func askAboutPlaces(_ rule: Rule, eight: [QARunRetention.Entry], answers: inout RuleAnswers) {
        answers.expect("no places: everything that is not protected goes", rule(eight, [runName(2)], nil, 0) == names([1, 3, 4, 5, 6, 7, 8]))
        answers.expect("negative places count as none", rule(eight, [], nil, -3) == eight.map(\.id))
        answers.expect("more places than runs: nothing goes", rule(eight, [], nil, 100).isEmpty)
        answers.expect("the limit is the count given", rule(eight, [], nil, 2) == names([1, 2, 3, 4, 5, 6]))
    }

    /// Wrong rules: the requirements above must tell each of them from the real one.
    var mutants: [(name: String, rule: Rule)] {
        let realRule = self.realRule
        return [
            ("ignores the bug reports", { runs, _, running, keep in realRule(runs, [], running, keep) }),
            ("keeps one run too few", { runs, named, running, keep in realRule(runs, named, running, keep - 1) }),
            ("keeps one run too many", { runs, named, running, keep in realRule(runs, named, running, keep + 1) }),
            ("deletes the run in progress", { runs, named, _, keep in realRule(runs, named, nil, keep) }),
            ("keeps the oldest runs instead of the newest", { runs, named, running, keep in
                realRule(runs.map { QARunRetention.Entry(id: $0.id, startedAt: Date(timeIntervalSince1970: -$0.startedAt.timeIntervalSince1970), isFinished: $0.isFinished) }, named, running, keep)
            }),
            ("deletes a run that has not ended", { runs, named, running, keep in realRule(runs.map { QARunRetention.Entry(id: $0.id, startedAt: $0.startedAt, isFinished: true) }, named, running, keep) }),
            ("deletes the newest first", { runs, named, running, keep in realRule(runs, named, running, keep).reversed() }),
            ("orders by time only, so equal times fall to the input order", { runs, named, running, keep in
                let newestFirst = runs.sorted { $0.startedAt > $1.startedAt }
                var doomed: [String] = []
                for (position, run) in newestFirst.enumerated() where position >= max(keep, 0) {
                    if run.id == running || !run.isFinished || named.contains(run.id) { continue }
                    doomed.append(run.id)
                }
                return doomed.reversed()
            }),
        ]
    }

    func ruleChecks() {
        check("the default is the newest 5 (Q-010)", QARunRetention.defaultKeepNewest == 5)
        let failed = ruleFailures(realRule)
        check("rule: every requirement holds" + (failed.isEmpty ? "" : " (failed: \(failed.joined(separator: "; ")))"), failed.isEmpty)

        let defaulted = QARunRetention.runsToDelete((1...8).map { entry($0) }, referencedByBugs: [])
        check("rule: the limit and the run in progress have defaults (5 kept, none running)", defaulted == names([1, 2, 3]))
        for mutant in mutants {
            check("rule: a wrong rule is told apart (\(mutant.name))", !ruleFailures(mutant.rule).isEmpty)
        }
    }

    func keyChecks() {
        let run = "20261110-101500-ab12"
        let branch = "n1>n2>n3>n4>n5"
        check("key: a check's key (as QABugDrafts makes it) names its run", QARunRetention.runID(inBugKey: QABugDrafts.key(run: run, branch: branch)) == run)
        check("key: a finding's key (as QABugDrafts makes it) names its run", QARunRetention.runID(inBugKey: QABugDrafts.key(run: run, finding: "f3")) == run)
        check("key: a branch id with spaces and underscores still names its run", QARunRetention.runID(inBugKey: QABugDrafts.key(run: run, branch: "n1 > n_2")) == run)
        check("key: white space around the key is ignored", QARunRetention.runID(inBugKey: "  \(run):finding:f1\n") == run)
        check("key: a run id is kept as it is, dashes included", QARunRetention.runID(inBugKey: "a-b-9:x") == "a-b-9")

        let malformed = ["", "   ", "garbage", ":x", "\(run):", "\(run): ", "Run-1:x", "a b:c", "../x:y", "a/b:c", "a\\b:c", "ünï:x", "a\u{0}b:c", "a.b:c", "a_b:c"]
        for key in malformed {
            check("key: \"\(key.replacingOccurrences(of: "\u{0}", with: "\\0"))\" names no run", QARunRetention.runID(inBugKey: key) == nil)
        }
        let all = QARunRetention.runIDs(inBugKeys: ["\(run):n1", "\(run):finding:f1", "other-run:n1", "garbage", "", "\(run):n2"])
        check("key: the runs of a list of keys, once each, malformed keys left out", all == [run, "other-run"])
        check("key: no keys name no runs", QARunRetention.runIDs(inBugKeys: []).isEmpty)
    }
}
