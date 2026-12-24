import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The steps of the gate test on one project's real store and files, in the order a feature meets them.
@MainActor
private struct PreviewGateRun {
    let window: WorkspaceManager
    let flow: FeatureFlowCoordinator
    let tabs: PreviewTabsSpy
    var store: FeatureStore { flow.features }
    let person = LifecycleActor.human("Boris")

    /// A feature with no record cannot become ready: it must say whether it changes the UI.
    func assertReadyNeedsARecordAndAPage(_ slug: String) {
        store.moveFeature(slug, to: "draft", by: person)
        XCTAssertEqual(store.feature(slug)?.status, "draft", "a UI feature can be saved as a draft")
        var result = store.moveFeature(slug, to: "ready", by: person, surface: false)
        XCTAssertFalse(result.reachedStatus)
        XCTAssertTrue(result.explanation.contains("does not record whether it changes the UI"), result.explanation)
        // No visible change: no preview needed.
        store.setChangesUI(slug, false)
        XCTAssertNil(store.lifecycle.previewRefusal(slug, to: "ready"))
        // A UI change: the transition is refused, the feature stays editable, and the refusal names the problem.
        store.setChangesUI(slug, true)
        result = store.moveFeature(slug, to: "ready", by: .ai("AI agent"), surface: false)
        XCTAssertFalse(result.reachedStatus)
        XCTAssertEqual(store.feature(slug)?.status, "draft")
        XCTAssertTrue(result.explanation.contains("no link to an HTML preview"), result.explanation)
        store.updateFeature(slug) { _, body in body = FeaturePreview.settingLink(FeaturePreview.entryLink, in: body) }
        result = store.moveFeature(slug, to: "ready", by: person, surface: false)
        XCTAssertTrue(result.explanation.contains("the file is missing"), result.explanation)
    }

    /// The hand-off to implementation is refused before anything is sent, also straight from a draft.
    func assertTheHandoffIsRefused(_ slug: String, folder: URL) {
        XCTAssertNotNil(store.lifecycle.previewStartRefusal(slug))
        XCTAssertFalse(store.lifecycle.canStartByHandoff(.feature, slug))
        store.lastError = nil
        flow.implementWithAI(folder)
        XCTAssertNil(window.requests.doneRequest, "the hand-off sheet does not open")
        XCTAssertTrue(store.lastError?.contains("the file is missing") == true)
        flow.startImplementation(folder, done: .standard)
        XCTAssertEqual(store.feature(slug)?.status, "draft")
        XCTAssertNil(flow.cockpitLaunch(for: folder, done: .standard), "no Cockpit plan is prepared")
        XCTAssertNil(flow.previewToReview(for: folder))
        store.markImplementing(slug, handoff: "Create issues")
        XCTAssertEqual(store.feature(slug)?.status, "draft", "no start goes around the check")
    }

    /// The project tools: a path that does not open is refused; one that opens is linked.
    func assertTheProjectToolsLinkOnlyAPageThatOpens(_ slug: String, folder: URL) throws {
        try FeaturePreview.write(files: [("index.html", "<h1>Preview</h1>")], to: folder)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("preview/index.html"))
        var reply = ProjectToolRunner.run("markview_update_feature", ["feature": slug, "preview": "preview/index.html"], store: store)
        XCTAssertTrue(reply.isError && reply.text.contains("the file is missing"), reply.text)
        reply = ProjectToolRunner.run("markview_set_status", ["feature": slug, "status": "ready"], store: store)
        try FeaturePreview.write(files: [("index.html", "<h1>Preview</h1>")], to: folder)
        reply = ProjectToolRunner.run("markview_update_feature", ["feature": slug, "preview": "preview/index.html"], store: store)
        XCTAssertFalse(reply.isError, reply.text)
        XCTAssertTrue(reply.text.contains("the link opens"), reply.text)
        XCTAssertTrue(ProjectToolRunner.run("markview_get_feature", ["feature": slug], store: store).text.contains("Changes the UI: yes"))
    }

    /// With a working preview the same steps go through, and the history keeps the link as the evidence.
    func assertAWorkingPreviewOpensTheSteps(_ slug: String, folder: URL) {
        XCTAssertNil(store.lifecycle.previewRefusal(slug, to: "ready"))
        let result = store.moveFeature(slug, to: "ready", by: person, surface: false)
        XCTAssertTrue(result.reachedStatus, result.explanation)
        XCTAssertEqual(store.lifecycle.history(.feature, slug)?.changes.last?.evidence, ["preview: preview/index.html"])
        XCTAssertEqual(flow.previewToReview(for: folder)?.link, "preview/index.html")
        flow.openPreview(of: folder)
        XCTAssertEqual(tabs.pages.map(\.lastPathComponent), ["index.html"], "the preview opens rendered, in a browser tab")
        XCTAssertNil(store.lifecycle.previewStartRefusal(slug), "the hand-off is open again")
        XCTAssertTrue(store.lifecycle.canStartByHandoff(.feature, slug))
    }

    /// The preview breaks after Ready: the hand-off is refused again, until a person overrides it (DEC-007).
    func assertABrokenPreviewClosesTheHandoff(_ slug: String, folder: URL) throws {
        try FileManager.default.removeItem(at: folder.appendingPathComponent("preview"))
        XCTAssertNotNil(store.lifecycle.previewStartRefusal(slug))
        store.markImplementing(slug, handoff: "Claude Code")
        XCTAssertEqual(store.feature(slug)?.status, "ready")
        let result = store.lifecycle.transition(.feature, slug, to: "implementing", actor: person,
                                            with: TransitionOptions(reason: "The preview is on another branch", force: true))
        XCTAssertTrue(result.reachedStatus, result.explanation)
    }

    /// A feature that was ready before the rule (no record) starts without a preview; a change of its UI requirements ends that.
    func assertAnEarlierReadyFeatureIsExempt() throws {
        let old = try XCTUnwrap(store.createFeature(title: "Ready before the rule", idea: "A fixture"))
        store.updateFeature(old) { front, _ in front.set("status", "ready") }
        XCTAssertNil(store.lifecycle.previewStartRefusal(old))
        XCTAssertFalse(store.lifecycle.previewEvidence(.feature, old)?.isRequired ?? true)
        store.setChangesUI(old, true)
        XCTAssertNotNil(store.lifecycle.previewStartRefusal(old))
        store.setChangesUI(old, nil)
        store.markImplementing(old, handoff: "Claude Code")
        XCTAssertEqual(store.feature(old)?.status, "implementing")
    }

    /// The project tools report a refused ready instead of claiming it.
    func assertTheProjectToolsReportARefusedReady() {
        var reply = ProjectToolRunner.run("markview_create_feature", ["title": "Agent UI feature", "idea": "x", "status": "ready", "changes_ui": true], store: store)
        XCTAssertTrue(reply.text.contains("It was not moved to ready"), reply.text)
        XCTAssertFalse(reply.text.contains("status ready"), reply.text)
        reply = ProjectToolRunner.run("markview_create_feature", ["title": "Agent backend feature", "idea": "x", "status": "ready", "changes_ui": false], store: store)
        XCTAssertTrue(reply.text.contains("status ready"), reply.text)
    }
}

extension FeaturePreviewHostTests {
    @MainActor func testPreviewGateOnEveryPathOfTheStore() async throws {
        let root = try temporaryFolder("preview-store")
        defer { try? FileManager.default.removeItem(at: root) }
        let (window, flow, tabs) = try makeFlow(root)
        defer { flow.close(); window.composition.close() }
        let gate = PreviewGateRun(window: window, flow: flow, tabs: tabs)
        let store = flow.features

        let slug = try XCTUnwrap(store.createFeature(title: "Preview gate", idea: "A fixture"))
        let folder = try XCTUnwrap(store.feature(slug)?.folder)
        gate.assertReadyNeedsARecordAndAPage(slug)
        gate.assertTheHandoffIsRefused(slug, folder: folder)
        try gate.assertTheProjectToolsLinkOnlyAPageThatOpens(slug, folder: folder)
        gate.assertAWorkingPreviewOpensTheSteps(slug, folder: folder)
        try gate.assertABrokenPreviewClosesTheHandoff(slug, folder: folder)
        try gate.assertAnEarlierReadyFeatureIsExempt()
        gate.assertTheProjectToolsReportARefusedReady()
    }
}
