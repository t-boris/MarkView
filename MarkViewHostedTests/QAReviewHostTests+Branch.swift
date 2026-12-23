import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension QAReviewChecks {
    func checkBranchSummary() {
        let total = QAEffort(clicks: 7, fills: 2, scrolls: 3, loads: 4, milliseconds: 38000)
        let steps: [(title: String, effort: QAEffort)] = [("Approve the request", QAEffort(clicks: 3, scrolls: 1, milliseconds: 9000)), ("Open the list", QAEffort(clicks: 1)), ("Pay", QAEffort(clicks: 2))]
        check("branch: the total and the costliest steps in one line",
              QAReview.branchSummary(effort: total, costliest: steps)
                  == "7 clicks, 3 scrolls, 2 fields, 4 page loads in 38 s. Costliest: \"Approve the request\" (3 clicks, 1 scroll); \"Pay\" (2 clicks); \"Open the list\" (1 click).")
        check("branch: zero counts are left out", QAReview.branchSummary(effort: QAEffort(clicks: 2, keys: 3), costliest: []) == "2 clicks, 3 key presses.")
        check("branch: singular and plural", QAReview.branchSummary(effort: QAEffort(clicks: 1, fills: 1, scrolls: 1, loads: 1, keys: 1), costliest: []) == "1 click, 1 scroll, 1 field, 1 page load, 1 key press."
              && QAReview.branchSummary(effort: QAEffort(clicks: 2, fills: 2, scrolls: 2, loads: 2, keys: 2), costliest: []) == "2 clicks, 2 scrolls, 2 fields, 2 page loads, 2 key presses.")
        check("branch: a branch with no interactions says so", QAReview.branchSummary(effort: QAEffort(), costliest: []) == "No interactions."
              && QAReview.branchSummary(effort: QAEffort(milliseconds: 12000), costliest: []) == "No interactions in 12 s.")
        check("branch: the time is left out when none was measured", !QAReview.branchSummary(effort: QAEffort(clicks: 2), costliest: []).contains(" in "))
        check("branch: times read as a person says them",
              [850, 1000, 1200, 2000, 9960, 38000, 119_600, 120_000, 125_000].map(QAReview.durationText) == ["850 ms", "1 s", "1.2 s", "2 s", "10 s", "38 s", "2 min", "2 min", "2 min 5 s"])
        check("branch: no time is no text", QAReview.durationText(0) == "" && QAReview.durationText(-5) == "")

        let ranked: [(title: String, effort: QAEffort)] = [("a", QAEffort(clicks: 2, milliseconds: 100)), ("b", QAEffort(clicks: 5)), ("c", QAEffort(clicks: 2, milliseconds: 900)),
                                                           ("d", QAEffort(clicks: 1, scrolls: 1, milliseconds: 100)), ("e", QAEffort(clicks: 2, milliseconds: 100)), ("f", QAEffort(clicks: 9))]
        let line = QAReview.branchSummary(effort: total, costliest: ranked)
        check("branch: the three steps with the most interactions, ties going to the one that took longer, then to the earlier one",
              line.hasSuffix("Costliest: \"f\" (9 clicks); \"b\" (5 clicks); \"c\" (2 clicks).") && !line.contains("\"a\"") && !line.contains("\"e\""))
        let tied = QAReview.branchSummary(effort: total, costliest: [("first", QAEffort(clicks: 2, milliseconds: 100)), ("second", QAEffort(clicks: 2, milliseconds: 100)), ("third", QAEffort(clicks: 2, milliseconds: 100)), ("fourth", QAEffort(clicks: 2, milliseconds: 100))])
        check("branch: equal steps keep the order they came in", tied.hasSuffix("\"first\" (2 clicks); \"second\" (2 clicks); \"third\" (2 clicks).") && !tied.contains("fourth"))
        check("branch: a step that took no interactions is not costly, and nothing costly leaves no sentence",
              QAReview.branchSummary(effort: total, costliest: [("wait", QAEffort(milliseconds: 20000))]) == "7 clicks, 3 scrolls, 2 fields, 4 page loads in 38 s."
                  && !QAReview.branchSummary(effort: total, costliest: [("wait", QAEffort(milliseconds: 20000)), ("go", QAEffort(clicks: 1))]).contains("wait"))
        let quoted = QAReview.branchSummary(effort: total, costliest: [("Press \"Pay\"\nnow " + String(repeating: "x", count: 100), QAEffort(clicks: 1))])
        check("branch: a title cannot break the quotes or the line, and is cut", !quoted.contains("\n") && quoted.contains("\"Press 'Pay' now xxx") && quoted.contains("…\" (1 click)"))
    }
}
