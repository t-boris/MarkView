import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension QAReviewChecks {
    func checkParsing() {
        checkGoodAnswers()
        checkDefectsAndUnknownValues()
        checkTextsAndDroppedFindings()
        checkUnreadableAnswers()
    }

    func checkGoodAnswers() {
        let base = input(adminApp)
        let good = QAReview.parse(answer([ReplyItem().json, ReplyItem(title: "Add an Export button", kind: "missingControl", severity: "high", detail: "No way to export.", proposal: "Add a button \"Export\" next to the filter.").json]),
                                  input: base, firstFindingNumber: 5)
        check("parse: a good answer gives its findings in order", good.map(\.title) == ["Table text is small", "Add an Export button"])
        check("parse: ids count up from the first number", good.map(\.id) == ["f5", "f6"])
        check("parse: the step and the application come from the input", good.allSatisfy { $0.node == "n2" && $0.app == "admin" })
        check("parse: kind, severity and texts are taken", good[1].kind == .missingControl && good[1].severity == .high && good[1].detail == "No way to export." && good[1].proposal.contains("Export"))
        check("parse: a finding that is not a defect is not one", good.allSatisfy { !$0.isDefect })
        check("parse: the frame and the time are left to the runner", good.allSatisfy { $0.frame == nil && $0.time == nil })
        check("parse: a screen with no step gives findings with no step", QAReview.parse(answer([ReplyItem().json]), input: input(adminApp, node: nil), firstFindingNumber: 1)[0].node == nil)

        let defect = QAReview.parse(answer([ReplyItem(title: "Save does nothing", kind: "defect", severity: "high", isDefect: false).json]), input: base, firstFindingNumber: 1)
        check("parse: the kind defect is a defect whatever the flag says", defect.count == 1 && defect[0].isDefect && defect[0].kind == .defect)
        let flaggedLayout = QAReview.parse(answer([ReplyItem(title: "Buttons overlap", kind: "layout", isDefect: true).json]), input: base, firstFindingNumber: 1)
        check("parse: a flagged finding of another kind is a defect and keeps its kind", flaggedLayout[0].isDefect && flaggedLayout[0].kind == .layout)
        check("parse: a flag that is not a boolean is not a defect", !QAReview.parse(answer([ReplyItem(isDefect: "true").json]), input: base, firstFindingNumber: 1)[0].isDefect)
    }

    func checkDefectsAndUnknownValues() {
        let base = input(adminApp)
        let odd = QAReview.parse(answer([ReplyItem(kind: "colour", severity: "urgent").json, ReplyItem(kind: "Missing Control", severity: "HIGH").json, ReplyItem(kind: "extra_step", severity: " Low ").json, ReplyItem(kind: 7, severity: NSNull()).json]),
                                 input: base, firstFindingNumber: 1)
        check("parse: an unknown kind becomes other and an unknown severity medium", odd[0].kind == .other && odd[0].severity == .medium)
        check("parse: kinds and severities are read without regard to case, spaces and underscores", odd[1].kind == .missingControl && odd[1].severity == .high && odd[2].kind == .extraStep && odd[2].severity == .low)
        check("parse: a kind or severity of the wrong type is read as the default", odd[3].kind == .other && odd[3].severity == .medium)

        let padded = QAReview.parse(answer([ReplyItem(title: "  Spaced out \n", detail: "\n  Detail  ", proposal: "  Proposal\n").json]), input: base, firstFindingNumber: 1)
        check("parse: texts are trimmed", padded[0].title == "Spaced out" && padded[0].detail == "Detail" && padded[0].proposal == "Proposal")
    }

    func checkTextsAndDroppedFindings() {
        let base = input(adminApp)
        let huge = QAReview.parse(answer([ReplyItem(title: String(repeating: "t", count: 500), detail: String(repeating: "d", count: 2000), proposal: String(repeating: "p", count: 1000)).json]), input: base, firstFindingNumber: 1)
        check("parse: the title is capped at 120, the detail at 600 and the proposal at 400",
              huge[0].title.count == 120 && huge[0].detail.count == 600 && huge[0].proposal.count == 400 && huge[0].title.hasSuffix("…"))
        let exactLimits = QAReview.parse(answer([ReplyItem(title: String(repeating: "t", count: 120), detail: String(repeating: "d", count: 600), proposal: String(repeating: "p", count: 400)).json]), input: base, firstFindingNumber: 1)
        check("parse: texts at the limits are kept whole", exactLimits[0].title == String(repeating: "t", count: 120) && exactLimits[0].proposal.count == 400 && !exactLimits[0].detail.hasSuffix("…"))

        let dropped = QAReview.parse(answer([ReplyItem(title: "").json, ReplyItem(title: "   ").json, ReplyItem(title: "Only a title", detail: "", proposal: " ").json, ReplyItem(title: "Only a detail", detail: "Seen here", proposal: "").json,
                                            ReplyItem(title: "Only a proposal", detail: "", proposal: "Remove the stage").json]), input: base, firstFindingNumber: 1)
        check("parse: a finding with no title, or with neither detail nor proposal, is dropped", dropped.map(\.title) == ["Only a detail", "Only a proposal"])
        check("parse: ids follow the findings that are kept", dropped.map(\.id) == ["f1", "f2"])

        let wrongTypes = QAReview.parse(answer([ReplyItem(title: "x", detail: 5, proposal: ["a"]).json, ReplyItem(title: "Fine", detail: ["not text"]).json, ReplyItem(title: "Kept").json]), input: base, firstFindingNumber: 1)
        check("parse: a detail or a proposal that is not text counts as empty", wrongTypes.map(\.title) == ["Fine", "Kept"] && wrongTypes[0].detail.isEmpty && wrongTypes[0].proposal == "Increase the font to 14 px.")
    }

    func checkUnreadableAnswers() {
        let base = input(adminApp)
        check("parse: nil gives nothing", QAReview.parse(nil, input: base, firstFindingNumber: 1).isEmpty)
        check("parse: text that is not JSON gives nothing", QAReview.parse("not json at all", input: base, firstFindingNumber: 1).isEmpty)
        check("parse: a number gives nothing", QAReview.parse(42, input: base, firstFindingNumber: 1).isEmpty)
        check("parse: a list of numbers gives nothing", QAReview.parse([1, 2, 3], input: base, firstFindingNumber: 1).isEmpty)
        check("parse: an object with no findings gives nothing", QAReview.parse(["other": [Any]()], input: base, firstFindingNumber: 1).isEmpty)
        check("parse: findings that are not a list give nothing", QAReview.parse(["findings": "many"], input: base, firstFindingNumber: 1).isEmpty && QAReview.parse(["findings": ["a": 1]], input: base, firstFindingNumber: 1).isEmpty)
        check("parse: an empty list is a valid answer", QAReview.parse(answer([]), input: base, firstFindingNumber: 1).isEmpty)

        let junk: [Any] = ["text", 3, NSNull(), ReplyItem(title: "Real one").json, ["title": 12, "detail": "x", "proposal": "y"] as [String: Any], ["title": "No other fields"] as [String: Any]]
        let mixed = QAReview.parse(["findings": junk], input: base, firstFindingNumber: 3)
        check("parse: items that are not objects, and fields of the wrong type, are skipped", mixed.map(\.title) == ["Real one"] && mixed[0].id == "f3")

        let asText = QAReview.parse("{\"findings\":[{\"kind\":\"wording\",\"severity\":\"low\",\"title\":\"Unclear label\",\"detail\":\"d\",\"proposal\":\"p\",\"isDefect\":false}]}", input: base, firstFindingNumber: 1)
        check("parse: the JSON text of the answer is read too", asText.count == 1 && asText[0].kind == .wording && asText[0].severity == .low)
        check("parse: a bare list of findings is read too", QAReview.parse([ReplyItem(title: "Bare").json], input: base, firstFindingNumber: 1).map(\.title) == ["Bare"])

        let many = QAReview.parse(answer((1...10).map { ReplyItem(title: "Finding \($0)").json }), input: base, firstFindingNumber: 1)
        check("parse: no more than six findings are kept, the first six", many.count == 6 && many.map(\.title) == (1...6).map { "Finding \($0)" } && many.last?.id == "f6")
        let manyAfterBad = QAReview.parse(answer([ReplyItem(title: "").json, ReplyItem(title: "").json, ReplyItem(title: "").json] + (1...8).map { ReplyItem(title: "Finding \($0)").json }), input: base, firstFindingNumber: 10)
        check("parse: dropped findings do not use up the six", manyAfterBad.count == 6 && manyAfterBad.map(\.id) == (10...15).map { "f\($0)" } && manyAfterBad[0].title == "Finding 1")
    }
}
