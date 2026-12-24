import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    func checkToldRun() {
        checkTimeline()
        checkTimelineNarrationAndNames()
        checkObserverEvents()
        checkScreenCapture()
        checkInputAnnotations()
    }

    func checkTimeline() {
        // What is told
        let lines = passingRun.record.timeline
        check("run: the timeline is the story: preparation, actions, what was seen, the result", lines.first?.kind == .preparation && lines.contains { $0.kind == .action && $0.text.contains("Buyer: Doing it") } && lines.last?.kind == .result && lines.last?.text == "Passed: Every step and check held.")
        check("run: every line has its place in time, in order", lines.map(\.id) == Array(1...lines.count) && zip(lines, lines.dropFirst()).allSatisfy { $0.time <= $1.time } && (lines.last?.time ?? 0) > (lines.first?.time ?? 0) && lines.allSatisfy { $0.branch == mainLine })
        check("run: with two players a line says whose turn it is", lines.contains { $0.text.hasPrefix("Buyer: ") } && lines.contains { $0.text.hasPrefix("Seller: ") })
    }

    func checkTimelineNarrationAndNames() {
        check("run: the run record carries the timeline", passingRun.record.timeline == passingRun.recorder.narrations)
        check("run: a step with no narration is told in the action's own words", runScenario(RunOptions(script: ["Add a product to the cart": [move("click", "e5", "")]])).record.timeline.contains { $0.text.contains("click [e5]") })
        check("run: with one player no name is put in front", runScenario(RunOptions(scenario: changed(localShop) { $0.actors = [$0.actors[0]]; $0.nodes[3].actor = "buyer"; $0.nodes[4].actor = "buyer" }, script: ["Add a product to the cart": [move("click", "e5", "Opening")]])).record.timeline.contains { $0.text == "Opening" })
    }

    func checkObserverEvents() {
        let events = passingRun.recorder.events
        check("run: the observer hears the run start, then the branch, then the steps, then the end", {
            guard case .runStarted(let id, let branches)? = events.first, id == "r1", branches == [mainLine] else { return false }
            guard case .runFinished(let record)? = events.last, record == passingRun.record else { return false }
            let names = events.map(Self.stepName).filter { !$0.isEmpty }
            return names.first == "branch" && names.last == "done" && names.filter { $0 == "start" }.count == 5 && names.filter { $0 == "end" }.count == 5
        }())
    }

    func checkScreenCapture() {
        check("run: every turn shows the observer the page and a picture; the first look at a screen is new", passingRun.recorder.screens.count >= 8 && passingRun.recorder.screens.allSatisfy { $0.png == Data([1, 2, 3]) } && passingRun.recorder.screens.first?.isNew == true)
        check("run: pictures can be left out", runScenario(RunOptions(config: { var c = QARunner.Config(); c.captureFrames = false; return c }())).recorder.screens.allSatisfy { $0.png == nil })
    }

    func checkInputAnnotations() {
        let inputEvents = passingRun.recorder.events.compactMap { event -> (String?, QAInputMark, Data?)? in
            if case .input(_, let actor, let mark, let png) = event { return (actor, mark, png) }; return nil
        }
        check("input: every executed action has a pre-input picture and the correct player", !inputEvents.isEmpty && inputEvents.allSatisfy { $0.2 == Data([1,2,3]) && $0.0 != nil })
        check("input: markers carry semantics without typed values", inputEvents.contains { $0.1.kind == .fill && $0.1.label == "Type text" })
        var noInputs = QARunner.Config(); noInputs.captureInputs = false
        check("input: video annotations can be disabled", !runScenario(RunOptions(script: okScript, config: noInputs)).recorder.events.contains { if case .input = $0 { return true }; return false })
    }

    func checkScreenReview() {
        // What the review is given with each new screen
        var dirty = QAPageEvidence()
        dirty.smallText = QAPageEvidence.Tally(count: 2, samples: ["p 9px"])
        let measured = runScenario(RunOptions(script: okScript, prepare: { factory, _ in factory.evidence = dirty }))
        let shownScreens = measured.recorder.shown
        checkScreenEvidence(shownScreens: shownScreens, dirty: dirty)
        checkScreenEffort(shownScreens: shownScreens)
        checkScreenMeasuringSetting(measured: measured, dirty: dirty)
    }

    func checkScreenEvidence(shownScreens: [QAScreenEvent], dirty: QAPageEvidence) {
        check("run: a new screen of a step comes with what was measured in the page", shownScreens.contains { $0.isNew && $0.node != nil && $0.evidence == dirty })
        check("run: a screen that is not new is not measured again", shownScreens.filter { !$0.isNew }.allSatisfy { $0.evidence == nil })
        check("run: preparation screens are not measured", shownScreens.filter { $0.node == nil }.allSatisfy { $0.evidence == nil })
    }

    func checkScreenEffort(shownScreens: [QAScreenEvent]) {
        check("run: each screen is told what its step has cost so far and what the branch has", shownScreens.contains { $0.node == "n2" && $0.stepEffort.clicks == 1 } && shownScreens.contains { $0.node == "n2" && $0.branchEffort.clicks > $0.stepEffort.clicks || $0.node == "n2" && $0.branchEffort.clicks == 1 })
        check("run: the effort of the branch only grows", zip(shownScreens.filter { $0.node != nil }, shownScreens.filter { $0.node != nil }.dropFirst()).allSatisfy { $0.branchEffort.interactions <= $1.branchEffort.interactions })
    }

    func checkScreenMeasuringSetting(measured: RunSetup, dirty: QAPageEvidence) {
        var noMeasuring = QARunner.Config(); noMeasuring.measureScreens = false
        check("run: measuring can be switched off", runScenario(RunOptions(script: okScript, config: noMeasuring, prepare: { factory, _ in factory.evidence = dirty })).factory.drivers.allSatisfy { $0.measured == 0 })
        check("run: and when on, every driver is asked", measured.factory.drivers.contains { $0.measured > 0 })
        check("run: a driver that cannot measure gives no evidence", passingRun.recorder.shown.allSatisfy { $0.evidence == nil })
    }
}
