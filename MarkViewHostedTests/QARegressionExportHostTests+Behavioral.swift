import Foundation
import Network
import WebKit
import XCTest
@testable import MarkView

// MARK: - 6. Real WebKit behavioral replay (buggy vs fixed), edit invalidation, and export bundle

extension QARegressionExportHostTests {
    /// What every replay of the draft editor shares.
    private struct DraftEditorReplay {
        let projectRoot: URL
        let baseURL: URL
        let options: QARegressionReplayOptions
        let secretValue: String
        let engine = QARegressionReplayEngine()
    }

    @MainActor
    func testRealWebKitPreExportReplayBehavioralBuggyVsFixedAndEditInvalidation() async throws {
        let server = RegressionFixtureServer()
        server.register("/buggy", html: editorHTML(labelAfterApply: "Bad label"))
        server.register("/fixed", html: editorHTML(labelAfterApply: "Save draft"))
        let baseURL = try await server.start()
        defer { server.stop() }

        let projectRoot = try temporaryProjectRoot("markview-qa-behavioral-replay")
        defer { try? FileManager.default.removeItem(at: projectRoot) }

        let secretValue = "ghp_SecretTokenValue1234567890abcd"
        let replay = DraftEditorReplay(
            projectRoot: projectRoot,
            baseURL: baseURL,
            options: QARegressionReplayOptions(projectRoot: projectRoot, environment: ["QA_API_TOKEN": secretValue]),
            secretValue: secretValue
        )

        guard await checkFixedPageStaysUnexported(replay) else { return }
        guard await checkBrokenStepStaysUnexported(replay) else { return }
        guard let buggyDraft = try await verifiedBuggyDraft(replay) else { return }
        checkEditsInvalidateVerification(buggyDraft)
        try checkExportedBundle(of: buggyDraft, in: replay)
    }

    private func editorHTML(labelAfterApply: String) -> String {
        """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8">
          <title>Draft Editor</title>
          <style>
            body { margin: 16px; font: 16px/1.4 -apple-system, sans-serif; }
            button, input { display: inline-block; margin: 6px; padding: 6px 10px; }
          </style>
        </head>
        <body>
          <input data-testid="token-input" type="password" name="api_token">
          <button data-testid="apply-btn" type="button">Apply</button>
          <div data-testid="status-label">Pending</div>
          <script>
            document.querySelector('[data-testid="apply-btn"]').addEventListener('click', function () {
              var tok = document.querySelector('[data-testid="token-input"]').value;
              document.querySelector('[data-testid="status-label"]').textContent = tok ? '\(labelAfterApply)' : 'Missing token';
            });
          </script>
        </body>
        </html>
        """
    }

    private var seededSetup: QAExternalSetup {
        QAExternalSetup(
            required: true,
            reason: "Prepare deterministic test state",
            command: "printf 'seeded' > setup-marker.txt",
            workingDirectory: ".",
            changesProductionData: false,
            productionChangeSummary: "",
            maintainer: QAExternalSetup.defaultMaintainer
        )
    }

    private var savedLabel: QABehavioralAssertion {
        QABehavioralAssertion(
            kind: .hasText,
            locator: uniqueTestId("status-label"),
            expectedValue: "Save draft"
        )
    }

    private func editorSteps(url: String, includeBrokenStep: Bool = false) -> [QARecordedStep] {
        var list = openAndTokenSteps(url)
        if includeBrokenStep {
            list.append(missingControlStep(url))
        }
        list.append(applyStep(url))
        return list
    }

    private func openAndTokenSteps(_ url: String) -> [QARecordedStep] {
        [
            QARecordedStep(
                id: "step-open",
                time: 0.5,
                branch: "n1>n2",
                node: "n1",
                actor: "user",
                app: "web",
                kind: .navigate,
                description: "Open draft editor",
                pageURL: url,
                value: url,
                source: .recorded
            ),
            QARecordedStep(
                id: "step-token",
                time: 1.0,
                branch: "n1>n2",
                node: "n1",
                actor: "user",
                app: "web",
                kind: .fill,
                description: "Enter API token",
                pageURL: url,
                locator: uniqueTestId("token-input"),
                value: "",
                valueKind: .envVar,
                envVarName: "QA_API_TOKEN",
                secretRedacted: true,
                source: .recorded
            )
        ]
    }

    private func missingControlStep(_ url: String) -> QARecordedStep {
        return QARecordedStep(
            id: "step-missing",
            time: 1.5,
            branch: "n1>n2",
            node: "n1",
            actor: "user",
            app: "web",
            kind: .click,
            description: "Click missing control",
            pageURL: url,
            locator: uniqueTestId("nonexistent-control"),
            source: .recorded
        )
    }

    private func applyStep(_ url: String) -> QARecordedStep {
        return QARecordedStep(
            id: "step-apply",
            time: 2.0,
            branch: "n1>n2",
            node: "n1",
            actor: "user",
            app: "web",
            kind: .click,
            description: "Click Apply",
            pageURL: url,
            locator: uniqueTestId("apply-btn"),
            source: .recorded
        )
    }

    private func editorDraft(url: String, includeBrokenStep: Bool = false, extras: DraftExtras) -> QARegressionDraft {
        makeReadyDraft(
            targetURL: url,
            steps: editorSteps(url: url, includeBrokenStep: includeBrokenStep),
            expectation: .behavioral(savedLabel),
            extras: extras
        )
    }

    // 6a. On /fixed: assertion passes unexpectedly -> export stays blocked.
    @MainActor
    private func checkFixedPageStaysUnexported(_ replay: DraftEditorReplay) async -> Bool {
        let fixedURL = replay.baseURL.absoluteString + "/fixed"
        var fixedDraft = editorDraft(url: fixedURL, extras: DraftExtras(setup: seededSetup))
        let fixedVerification = await replay.engine.verify(fixedDraft, options: replay.options)
        guard case .passedUnexpectedly = fixedVerification.outcome else {
            XCTFail("Expected .passedUnexpectedly on /fixed, got \(fixedVerification.outcome)")
            return false
        }
        fixedDraft.verification = fixedVerification
        XCTAssertFalse(fixedDraft.isVerifiedForCurrentDraft)
        XCTAssertFalse(fixedDraft.canExport)
        return true
    }

    // 6b. On /buggy with a broken earlier step: fails before check -> .stepFailed -> export stays blocked.
    @MainActor
    private func checkBrokenStepStaysUnexported(_ replay: DraftEditorReplay) async -> Bool {
        let buggyURL = replay.baseURL.absoluteString + "/buggy"
        var brokenDraft = editorDraft(url: buggyURL, includeBrokenStep: true, extras: DraftExtras(setup: seededSetup))
        let brokenVerification = await replay.engine.verify(brokenDraft, options: replay.options)
        guard case .stepFailed(let failedIndex, _, _) = brokenVerification.outcome else {
            XCTFail("Expected .stepFailed for broken earlier step, got \(brokenVerification.outcome)")
            return false
        }
        XCTAssertEqual(failedIndex, 2)
        brokenDraft.verification = brokenVerification
        XCTAssertFalse(brokenDraft.isVerifiedForCurrentDraft)
        XCTAssertFalse(brokenDraft.canExport)
        return true
    }

    // 6c. On /buggy with valid steps + setup command: setup creates marker file, replay reproduces failure -> canExport == true.
    @MainActor
    private func verifiedBuggyDraft(_ replay: DraftEditorReplay) async throws -> QARegressionDraft? {
        let markerFile = replay.projectRoot.appendingPathComponent("setup-marker.txt")
        let buggyURL = replay.baseURL.absoluteString + "/buggy"
        try? FileManager.default.removeItem(at: markerFile)
        var buggyDraft = editorDraft(url: buggyURL, extras: DraftExtras(setup: seededSetup, linkedBugID: "BUG-496", linkedBugPath: "docs/bugs/BUG-496.md"))
        let buggyVerification = await replay.engine.verify(buggyDraft, options: replay.options)
        XCTAssertTrue(FileManager.default.fileExists(atPath: markerFile.path), "Setup command should have created setup-marker.txt")
        XCTAssertEqual(try String(contentsOf: markerFile, encoding: .utf8), "seeded")

        guard case .reproducedFailure(let detail, _) = buggyVerification.outcome else {
            XCTFail("Expected .reproducedFailure on /buggy, got \(buggyVerification.outcome)")
            return nil
        }
        XCTAssertTrue(detail.contains("Bad label"), "Failure detail should report actual text: \(detail)")
        buggyDraft.verification = buggyVerification
        XCTAssertTrue(buggyDraft.isVerifiedForCurrentDraft)
        XCTAssertTrue(buggyDraft.canExport)
        return buggyDraft
    }

    // 6d. Editing steps, expectation, or setup immediately invalidates verification and blocks export.
    private func checkEditsInvalidateVerification(_ buggyDraft: QARegressionDraft) {
        var editedStepDraft = buggyDraft
        editedStepDraft.steps[2].description = "Click Apply (edited)"
        XCTAssertFalse(editedStepDraft.isVerifiedForCurrentDraft)
        XCTAssertFalse(editedStepDraft.canExport)

        var editedStepValueDraft = buggyDraft
        editedStepValueDraft.steps[1].envVarName = "QA_ALT_TOKEN"
        XCTAssertFalse(editedStepValueDraft.isVerifiedForCurrentDraft)
        XCTAssertFalse(editedStepValueDraft.canExport)

        var editedExpectationDraft = buggyDraft
        editedExpectationDraft.expectation = .behavioral(QABehavioralAssertion(
            kind: .hasText,
            locator: uniqueTestId("status-label"),
            expectedValue: "Save draft now"
        ))
        XCTAssertFalse(editedExpectationDraft.isVerifiedForCurrentDraft)
        XCTAssertFalse(editedExpectationDraft.canExport)

        var editedSetupDraft = buggyDraft
        editedSetupDraft.setup.command = "printf 'seeded-v2' > setup-marker.txt"
        XCTAssertFalse(editedSetupDraft.isVerifiedForCurrentDraft)
        XCTAssertFalse(editedSetupDraft.canExport)
    }

    // 6e. Export verified draft and inspect all generated files on disk.
    private func checkExportedBundle(of buggyDraft: QARegressionDraft, in replay: DraftEditorReplay) throws {
        let (projectRoot, secretValue) = (replay.projectRoot, replay.secretValue)
        let bundle = try QARegressionExporter.generate(from: buggyDraft)
        let exportDir = projectRoot.appendingPathComponent(buggyDraft.exportRelativeDirectory, isDirectory: true)
        let writtenSpecURL = try QARegressionExporter.write(bundle, to: exportDir, allowedRoot: projectRoot)

        let expectedFiles = [
            bundle.specFileName,
            QARegressionExporter.runtimeFileName,
            QARegressionExporter.configFileName,
            QARegressionExporter.localRunnerFileName,
            QARegressionExporter.readmeFileName
        ]
        for fileName in expectedFiles {
            let fileURL = exportDir.appendingPathComponent(fileName)
            XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path), "Expected exported file \(fileName)")
            let contents = try String(contentsOf: fileURL, encoding: .utf8)
            XCTAssertFalse(contents.contains(secretValue), "Exported file \(fileName) leaked secret token")
            XCTAssertTrue(QASecretGuard.detectLeakedSecrets(in: contents).isEmpty, "Secret guard detected leak in \(fileName)")
        }

        try checkExportedDocuments(of: buggyDraft, spec: writtenSpecURL, directory: exportDir)
    }

    private func checkExportedDocuments(of buggyDraft: QARegressionDraft, spec writtenSpecURL: URL, directory exportDir: URL) throws {
        let specContents = try String(contentsOf: writtenSpecURL, encoding: .utf8)
        XCTAssertTrue(specContents.contains(buggyDraft.finding.id))
        XCTAssertTrue(specContents.contains("BUG-496"))
        XCTAssertTrue(specContents.contains("docs/bugs/BUG-496.md"))
        XCTAssertTrue(specContents.contains("Project team"))
        XCTAssertTrue(specContents.contains("requiredEnv(\"QA_API_TOKEN\")"))
        XCTAssertTrue(specContents.contains("toHaveText(\"Save draft\")"))

        let readmeContents = try String(contentsOf: exportDir.appendingPathComponent(QARegressionExporter.readmeFileName), encoding: .utf8)
        XCTAssertTrue(readmeContents.contains(buggyDraft.finding.id))
        XCTAssertTrue(readmeContents.contains("BUG-496"))
        XCTAssertTrue(readmeContents.contains("docs/bugs/BUG-496.md"))
        XCTAssertTrue(readmeContents.contains("Project team"))
        XCTAssertTrue(readmeContents.contains("## Run Locally"))
        XCTAssertTrue(readmeContents.contains("## Run in CI"))
        XCTAssertTrue(readmeContents.contains("QA_API_TOKEN"))
    }
}
