import Foundation
import Network
import WebKit
import XCTest
@testable import MarkView

// MARK: - Hosted regression export tests

final class QARegressionExportHostTests: XCTestCase {
    /// What a ready draft carries besides its target, recorded steps and expectation.
    struct DraftExtras {
        var setup = QAExternalSetup()
        var linkedBugID: String?
        var linkedBugPath: String?
    }

    // MARK: - Fixture helpers

    func uniqueTestId(_ id: String) -> QALocatorSpec {
        QALocatorSpec(
            strategy: .testId,
            value: id,
            attribute: "data-testid",
            matchCount: 1,
            ambiguityResolved: true
        )
    }

    func makeFinding(
        id: String = "f-1",
        title: String = "Action label is wrong",
        time: Double? = 3.0
    ) -> QAFinding {
        QAFinding(
            id: id,
            node: "n2",
            branch: "n1>n2",
            app: "web",
            kind: .defect,
            severity: .high,
            title: title,
            detail: "Observed unexpected state after completing the flow.",
            proposal: "Render the expected label.",
            isDefect: true,
            time: time
        )
    }

    func makeWebScenario(
        targetURL: String,
        targetKind: QATargetKind = .local,
        baseline: QACondition? = nil,
        now: Date = Date(timeIntervalSince1970: 1_790_000_000)
    ) -> QAScenario {
        QAScenario(
            id: "draft-editor",
            title: "Save draft flow",
            goal: "User saves a draft and sees confirmation",
            appKind: .web,
            apps: [QAApp(id: "web", name: "Web App")],
            targets: [
                QATarget(
                    id: "target",
                    kind: targetKind,
                    name: targetKind == .production ? "Production" : "Local",
                    locations: ["web": QALocation(url: targetURL)]
                )
            ],
            actors: [QAActor(id: "user", name: "User", app: "web")],
            baseline: baseline,
            nodes: [
                QANode(id: "n1", kind: .action, title: "Apply draft", actor: "user", changesData: .no),
                QANode(id: "n2", kind: .check, title: "Expected label appears", actor: "user", changesData: .no)
            ],
            edges: [QAEdge(from: "n1", to: "n2")],
            start: "n1",
            selected: ["n1>n2"],
            created: now,
            updated: now
        )
    }

    func temporaryProjectRoot(_ prefix: String) throws -> URL {
        let projectRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)
        return projectRoot
    }
}
