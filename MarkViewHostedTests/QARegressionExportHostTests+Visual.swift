import Foundation
import Network
import WebKit
import XCTest
@testable import MarkView

// MARK: - 7. Real WebKit visual regional screenshot replay (buggy vs fixed) and export

extension QARegressionExportHostTests {
    /// What the visual replays and the export of the verified draft share.
    private struct VisualReplay {
        let projectRoot: URL
        let buggyURL: String
        let fixedURL: String
        let expectation: QAVisualExpectation
        let options: QARegressionReplayOptions
        let engine = QARegressionReplayEngine()
    }

    @MainActor
    func testRealWebKitPreExportReplayVisualRegionalScreenshotBuggyVsFixed() async throws {
        let server = RegressionFixtureServer()
        server.register("/visual-buggy", html: Self.visualBuggyPage)
        server.register("/visual-fixed", html: Self.visualFixedPage)
        let baseURL = try await server.start()
        defer { server.stop() }

        let projectRoot = try temporaryProjectRoot("markview-qa-visual-replay")
        defer { try? FileManager.default.removeItem(at: projectRoot) }

        let fixedURL = baseURL.absoluteString + "/visual-fixed"
        let buggyURL = baseURL.absoluteString + "/visual-buggy"
        let expectation = try await capturedExpectation(from: fixedURL)
        let replay = VisualReplay(
            projectRoot: projectRoot,
            buggyURL: buggyURL,
            fixedURL: fixedURL,
            expectation: expectation,
            options: QARegressionReplayOptions(projectRoot: projectRoot)
        )

        guard let buggyDraft = try await verifiedVisualDraft(replay) else { return }
        guard try await checkMatchingPageStaysUnexported(replay) else { return }
        try checkExportedVisualBundle(of: buggyDraft, in: replay)
    }

    /// Captures the expected regional screenshot from the fixed page through the real WebKit driver.
    @MainActor
    private func capturedExpectation(from fixedURL: String) async throws -> QAVisualExpectation {
        let (region, rendering) = (visualRegion, visualRendering)
        let tolerance = QAVisualTolerance(
            maxDiffPixelRatio: 0.01,
            maxDiffPixels: 25,
            threshold: 0.2
        )

        let referenceDriver = QARegressionWebKitDriver()
        let referencePNG: Data
        do {
            try await referenceDriver.configure(rendering: rendering, faults: [])
            try await referenceDriver.perform(
                QARecordedStep(
                    id: "ref-open",
                    kind: .navigate,
                    description: "Open visual fixed page",
                    pageURL: fixedURL,
                    value: fixedURL,
                    source: .recorded
                ),
                baseURL: fixedURL,
                environment: [:]
            )
            referencePNG = try await referenceDriver.captureRegion(region, rendering: rendering)
            await referenceDriver.close()
        } catch {
            await referenceDriver.close()
            throw error
        }

        let referenceSize = try XCTUnwrap(QAVisualDiff.imageSize(of: referencePNG))
        XCTAssertEqual(referenceSize.width, 120)
        XCTAssertEqual(referenceSize.height, 60)

        return QAVisualExpectation(
            referenceFileName: "reference.png",
            referenceImagePNG: referencePNG,
            approved: true,
            approvedAt: Date(),
            region: region,
            rendering: rendering,
            tolerance: tolerance
        )
    }

    private var visualRegion: QACaptureRegion { QACaptureRegion.clip(x: 0, y: 0, width: 120, height: 60) }

    private var visualRendering: QARenderingSettings {
        QARenderingSettings(
            viewportWidth: 800,
            viewportHeight: 600,
            deviceScaleFactor: 1.0,
            colorScheme: "light",
            reducedMotion: "reduce",
            animations: "disabled",
            locale: "en-US",
            timezoneId: "UTC"
        )
    }

    private func visualDraft(url: String, expectation: QAVisualExpectation) -> QARegressionDraft {
        let openStep = QARecordedStep(
            id: "visual-open",
            time: 0.5,
            branch: "n1>n2",
            node: "n1",
            actor: "user",
            app: "web",
            kind: .navigate,
            description: "Open visual target",
            pageURL: url,
            value: url,
            source: .recorded
        )
        return makeReadyDraft(
            targetURL: url,
            steps: [openStep],
            expectation: .visual(expectation),
            extras: DraftExtras(linkedBugID: "BUG-497", linkedBugPath: "docs/bugs/BUG-497.md")
        )
    }

    // 7a. On /visual-buggy: regional visual comparison fails -> .reproducedFailure -> canExport == true.
    @MainActor
    private func verifiedVisualDraft(_ replay: VisualReplay) async throws -> QARegressionDraft? {
        var buggyDraft = visualDraft(url: replay.buggyURL, expectation: replay.expectation)
        let buggyVerification = await replay.engine.verify(buggyDraft, options: replay.options)
        guard case .reproducedFailure(_, let buggyDiff) = buggyVerification.outcome else {
            XCTFail("Expected .reproducedFailure on /visual-buggy, got \(buggyVerification.outcome)")
            return nil
        }
        let unwrappedBuggyDiff = try XCTUnwrap(buggyDiff)
        XCTAssertFalse(unwrappedBuggyDiff.matched)
        XCTAssertEqual(unwrappedBuggyDiff.actualWidth, 120)
        XCTAssertEqual(unwrappedBuggyDiff.actualHeight, 60)
        XCTAssertGreaterThan(unwrappedBuggyDiff.diffPixels, 0)
        XCTAssertGreaterThan(unwrappedBuggyDiff.diffRatio, 0.5)

        buggyDraft.verification = buggyVerification
        XCTAssertTrue(buggyDraft.isVerifiedForCurrentDraft)
        XCTAssertTrue(buggyDraft.canExport)
        return buggyDraft
    }

    // 7b. On /visual-fixed: regional visual comparison matches -> .passedUnexpectedly -> canExport == false.
    @MainActor
    private func checkMatchingPageStaysUnexported(_ replay: VisualReplay) async throws -> Bool {
        var fixedDraft = visualDraft(url: replay.fixedURL, expectation: replay.expectation)
        let fixedVerification = await replay.engine.verify(fixedDraft, options: replay.options)
        guard case .passedUnexpectedly(_, let fixedDiff) = fixedVerification.outcome else {
            XCTFail("Expected .passedUnexpectedly on /visual-fixed, got \(fixedVerification.outcome)")
            return false
        }
        let unwrappedFixedDiff = try XCTUnwrap(fixedDiff)
        XCTAssertTrue(unwrappedFixedDiff.matched)
        XCTAssertEqual(unwrappedFixedDiff.diffPixels, 0)
        fixedDraft.verification = fixedVerification
        XCTAssertFalse(fixedDraft.isVerifiedForCurrentDraft)
        XCTAssertFalse(fixedDraft.canExport)
        return true
    }

    // 7c. Exporting the verified visual draft writes reference.png, capture region, rendering settings, and allowed difference.
    private func checkExportedVisualBundle(of buggyDraft: QARegressionDraft, in replay: VisualReplay) throws {
        let projectRoot = replay.projectRoot
        let bundle = try QARegressionExporter.generate(from: buggyDraft)
        let exportDir = projectRoot.appendingPathComponent(buggyDraft.exportRelativeDirectory, isDirectory: true)
        let writtenSpecURL = try QARegressionExporter.write(bundle, to: exportDir, allowedRoot: projectRoot)

        let writtenRefURL = exportDir.appendingPathComponent("reference.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: writtenRefURL.path))
        let writtenRefData = try Data(contentsOf: writtenRefURL)
        let writtenRefSize = try XCTUnwrap(QAVisualDiff.imageSize(of: writtenRefData))
        XCTAssertEqual(writtenRefSize.width, 120)
        XCTAssertEqual(writtenRefSize.height, 60)

        try checkVisualSpec(at: writtenSpecURL)
        try checkVisualReadme(in: exportDir)
    }

    private func checkVisualSpec(at writtenSpecURL: URL) throws {
        let specText = try String(contentsOf: writtenSpecURL, encoding: .utf8)
        XCTAssertTrue(specText.contains("expectVisualRegionMatch"))
        XCTAssertTrue(specText.contains("./reference.png"))
        XCTAssertTrue(specText.contains("clip: { x: 0, y: 0, width: 120, height: 60 }"))
        XCTAssertTrue(specText.contains("viewport: { width: 800, height: 600 }"))
        XCTAssertTrue(specText.contains("deviceScaleFactor: 1"))
        XCTAssertTrue(specText.contains("colorScheme: \"light\""))
        XCTAssertTrue(specText.contains("reducedMotion: \"reduce\""))
        XCTAssertTrue(specText.contains("animations: \"disabled\""))
        XCTAssertTrue(specText.contains("maxDiffPixelRatio: 0.01"))
        XCTAssertTrue(specText.contains("maxDiffPixels: 25"))
        XCTAssertTrue(specText.contains("threshold: 0.2"))
    }

    private func checkVisualReadme(in exportDir: URL) throws {
        let readmeText = try String(contentsOf: exportDir.appendingPathComponent(QARegressionExporter.readmeFileName), encoding: .utf8)
        XCTAssertTrue(readmeText.contains("## Visual Reference"))
        XCTAssertTrue(readmeText.contains("reference.png"))
        XCTAssertTrue(readmeText.contains("Clip: x=0, y=0, 120x60 px"))
        XCTAssertTrue(readmeText.contains("800x600"))
        XCTAssertTrue(readmeText.contains("maxDiffPixelRatio: 0.01"))
        XCTAssertTrue(readmeText.contains("maxDiffPixels: 25"))
    }

    private static let visualBuggyPage = """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8">
          <title>Visual Buggy</title>
          <style>
            html, body { margin: 0; padding: 0; background: #ffffff; }
            .box { width: 60px; height: 30px; background: #dd1122; }
          </style>
        </head>
        <body><div class="box"></div></body>
        </html>
        """

    private static let visualFixedPage = """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8">
          <title>Visual Fixed</title>
          <style>
            html, body { margin: 0; padding: 0; background: #ffffff; }
            .box { width: 120px; height: 60px; background: #0055ff; }
          </style>
        </head>
        <body><div class="box"></div></body>
        </html>
        """
}
