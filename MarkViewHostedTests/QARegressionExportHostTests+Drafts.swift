import Foundation
import Network
import WebKit
import XCTest
@testable import MarkView

extension QARegressionExportHostTests {
    func makeReadyDraft(
        targetURL: String,
        targetKind: QATargetKind = .local,
        steps: [QARecordedStep]? = nil,
        expectation: QARegressionExpectation = .none,
        extras: DraftExtras = DraftExtras()
    ) -> QARegressionDraft {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let finding = makeFinding()
        let scenario = makeWebScenario(targetURL: targetURL, targetKind: targetKind, now: now)
        let defaultSteps = steps ?? [
            QARecordedStep(
                id: "step-open",
                time: 0.5,
                branch: "n1>n2",
                node: "n1",
                actor: "user",
                app: "web",
                kind: .navigate,
                description: "Open page",
                pageURL: targetURL,
                value: targetURL,
                changesData: .no,
                source: .recorded
            )
        ]
        let run = QARunRecord(
            id: "run-01",
            scenarioID: scenario.id,
            targetID: "target",
            targetKind: targetKind,
            selected: ["n1>n2"],
            startedAt: now,
            finishedAt: now,
            findings: [finding],
            recordedSteps: defaultSteps
        )
        var draft = QARegressionDraft.make(
            finding: finding,
            run: run,
            scenario: scenario,
            linkedBugID: extras.linkedBugID,
            linkedBugPath: extras.linkedBugPath
        )
        draft.setup = extras.setup
        draft.expectation = expectation
        return draft
    }
}
