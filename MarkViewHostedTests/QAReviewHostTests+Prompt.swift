import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension QAReviewChecks {
    /// The prompt for the administration application with a measured page load, which most prompt checks read.
    var adminPrompt: String {
        QAReview.prompt(input(adminApp, evidence: QAPageEvidence(loadMilliseconds: 840)))
    }

    /// A page whose requests were timed and whose controls without an identifier were counted.
    var measuredFacts: QAPageEvidence {
        // Request timings and identifiers (REQ-007): measured facts, in the prompt of an application judged on speed and ready for automation only
        var facts = QAPageEvidence(loadMilliseconds: 840)
        facts.requestCount = 14
        facts.slowestRequests = [.init(path: "/api/orders", initiator: "fetch", milliseconds: 1240), .init(path: "/static/app.js", initiator: "script", milliseconds: 310)]
        facts.withoutStableId = QAPageEvidence.Tally(count: 3, samples: ["button @8,100", "a @40,100"])
        facts.interactiveControls = 24
        return facts
    }

    func checkPrompts() {
        checkPromptContent()
        checkRepeatAndMidStepPrompts()
        checkEffortPrompts()
        checkRequestedProposals()
        checkPromptLanguage()
        checkProfileAsks()
        checkEvidenceHints()
        checkMeasuredFacts()
        checkMissingFacts()
        checkSneakyRequests()
        checkPageText()
    }

    func checkPromptContent() {
        let prompt = adminPrompt
        check("prompt: the screenshot is attached, not described", prompt.contains("attached screenshot"))
        check("prompt: the requirements of the application are in it", prompt.contains("Every list can be exported to CSV."))
        check("prompt: the preset requirements are used when the person wrote none", QAReview.prompt(input(userApp)).contains("Attractive: a clear visual hierarchy"))
        check("prompt: an application with no requirements at all is judged by a careful first-time user",
              QAReview.prompt(input(customApp)).contains("No requirements were written") && !QAReview.prompt(input(customApp)).contains("judge the screen by it"))
        check("prompt: the step, its detail, the player and the screen",
              prompt.contains("[action] Approve the request") && prompt.contains("Open the request and press Approve") && prompt.contains("Player: Clerk")
                  && prompt.contains("Request 42 at https://admin.example.com/requests/42"))
        check("prompt: the application and how it is judged", prompt.contains("Back office") && prompt.contains("administration"))
        check("prompt: the measured effort of the step, with the unit words",
              prompt.contains("This step: 3 clicks, 1 scroll, 2 fields, 4 page loads, 1 key press in 4.2 s."))
    }

    func checkRepeatAndMidStepPrompts() {
        let prompt = adminPrompt
        var repeated = input(adminApp)
        repeated.alreadyReported = (1...25).map { "Problem \($0)" }
        let repeatedPrompt = QAReview.prompt(repeated)
        check("prompt: what was already reported is listed, the newest twenty, with the instruction not to repeat it", repeatedPrompt.contains("Do not report these again") && repeatedPrompt.contains("- Problem 25") && repeatedPrompt.contains("- Problem 6\n") && !repeatedPrompt.contains("- Problem 5\n"))
        var midStep = input(adminApp)
        midStep.endOfStep = false
        let midPrompt = QAReview.prompt(midStep)
        check("prompt: a screen shown while the step goes on is marked, with the rule that its missing result is no finding",
              midPrompt.contains("Step in progress: [action] Approve the request") && midPrompt.contains("BEFORE its last action") && midPrompt.contains("Never report that an action had no effect") && !midPrompt.contains("Step just performed"))
        check("prompt: the screen a step ended on is marked as the one just performed, with no such rule", prompt.contains("Step just performed: [action] Approve the request") && !prompt.contains("BEFORE its last action"))
        check("prompt: the system prompt says a step in progress has no result on its screen yet", QAReview.systemPrompt().contains("Step in progress") && QAReview.systemPrompt().contains("absence is never a finding"))
    }

    func checkEffortPrompts() {
        let prompt = adminPrompt
        check("prompt: with nothing reported before there is no such list", !prompt.contains("Do not report these again"))
        check("prompt: the system prompt keeps what the test typed from being judged as a defect", QAReview.systemPrompt().contains("entered by the test") && QAReview.systemPrompt().contains("Judge the application, not the test's input"))
        check("prompt: the effort of the branch so far", prompt.contains("The branch so far: 7 clicks, 3 scrolls, 3 fields, 6 page loads, 2 key presses in 38 s."))
        check("prompt: it says the numbers were measured and are not to be recounted", prompt.contains("MEASURED") && prompt.contains("do not recount"))
    }

    func checkRequestedProposals() {
        let prompt = adminPrompt
        check("prompt: it asks for concrete proposals",
              prompt.contains("add a button X here") && prompt.contains("remove this stage") && prompt.contains("increase the font to 14 px") && prompt.contains("align the columns"))
        check("prompt: it asks for layout, typography, colour and contrast, missing and superfluous controls and extra steps",
              prompt.contains("layout, typography, colour and contrast") && prompt.contains("missing here") && prompt.contains("superfluous") && prompt.contains("Extra steps"))
        check("prompt: defects are flagged with isDefect", prompt.contains("Defects") && prompt.contains("isDefect"))
        check("prompt: at most six findings and none is fine", prompt.contains("at most 6 findings") && prompt.contains("none when the screen is fine"))
        check("prompt: the answer is in the language of the step titles, shown by an example", prompt.contains("language the step titles are written in (for example: \"Approve the request\")"))
    }

    func checkPromptLanguage() {
        let russian = QANode(id: "n1", kind: .check, title: "Заявка одобрена", detail: "Статус изменился")
        check("prompt: a scenario in another language shows its own step title as the example", QAReview.prompt(input(userApp, node: russian)).contains("(for example: \"Заявка одобрена\")"))
        var named = input(userApp, node: russian)
        named.language = "Russian"
        check("prompt: a named language is asked for outright, with no example", QAReview.prompt(named).contains("Write the findings in Russian, the language of the scenario, whatever language the application is in.") && !QAReview.prompt(named).contains("(for example:"))
        var namedFree = input(userApp, node: nil)
        namedFree.language = "English"
        check("prompt: a named language also covers a screen with no step", QAReview.prompt(namedFree).contains("Write the findings in English, the language of the scenario"))
        let free = QAReview.prompt(input(userApp, node: nil))
        check("prompt: a screen with no step says so and takes the language of the page text", free.contains("Step just performed: none") && free.contains("language of the page text"))
    }

    func checkProfileAsks() {
        let prompt = adminPrompt
        // Profile-specific asks. The administration application has its own requirement text so that the preset is not what matches.
        check("prompt: speed is asked about for an application judged on it, with the measured times",
              prompt.contains("Speed (this application is judged on how fast it is)") && prompt.contains("this step 4.2 s, the branch so far 38 s, page load 840 ms"))
        check("prompt: automation readiness is asked about for an application that must be ready for it",
              prompt.contains("Automation readiness (this application must be ready for automation)") && prompt.contains("stable identifier"))
        for app in [userApp, customApp] {
            let other = QAReview.prompt(input(app))
            check("prompt: \(app.profile.rawValue) is not asked about speed or automation readiness", !other.contains("Speed (") && !other.contains("Automation readiness") && !other.contains("stable identifier"))
        }
        var untimed = input(adminApp)
        untimed.effort.milliseconds = 0
        untimed.branchEffort.milliseconds = 0
        check("prompt: with no times measured, speed says so instead of inventing numbers", QAReview.prompt(untimed).contains("No times were measured for this screen."))
    }
}
