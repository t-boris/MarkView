import Foundation
import AppKit
import MarkViewCore
import XCTest
@testable import MarkView

/// The window and flow of the intake submission test, with the assistant that answers it.
@MainActor
private struct IntakeSubmissionFixture {
    let root: URL
    let window: WorkspaceManager
    let tabs: FeatureFlowTabsSpy
    let flow: FeatureFlowCoordinator
    let fixture: FeatureIntakeFixture

    func assertAQuickFeatureIsMadeWithItsAttachment() async throws {
        var results: [String?] = []
        let attachment = root.appendingPathComponent("attachment.md")
        try "attachment fixture".write(to: attachment, atomically: true, encoding: .utf8)
        window.requests.intake = IntakeRequest(kind: .quickFeature)
        // What the feature holds when the sheet is told: the steps that follow the specification have not run yet.
        var issueWhenClosed: String?
        flow.submitIntake(.quickFeature, IntakeMaterial(input: "make it", attachments: [attachment], linkedIssue: 5, commentOnIssue: false)) { [flow] in
            issueWhenClosed = flow.features.features.first?.front.string("issue")
            results.append($0)
        }
        let success = try await featureFlowWait { !results.isEmpty }
        XCTAssertTrue(success)
        XCTAssertEqual(results.count, 1)
        XCTAssertNil(results.first ?? "missing")
        XCTAssertNil(window.requests.intake)
        XCTAssertEqual(flow.features.features.first?.title, "Fixture feature")
        XCTAssertEqual(window.layout.featureStage, .build)
        let overview = try XCTUnwrap(flow.features.features.first?.overviewURL)
        XCTAssertEqual(tabs.opened, [overview])
        XCTAssertNotEqual(issueWhenClosed, "#5", "the sheet closes before the feature is linked, not after everything is done")
        let linked = try await featureFlowWait {
            (try? String(contentsOf: overview, encoding: .utf8)).map { FrontMatter.split($0).0.string("issue") } == "#5"
        }
        XCTAssertTrue(linked, "the background steps finish after the sheet has closed")
        let intakeRequest = await fixture.firstRequest(label: "intake:quick-feature")
        XCTAssertTrue(intakeRequest?.prompt.contains("make it") == true)
        XCTAssertTrue(intakeRequest?.prompt.contains("attachment.md") == true)
        let sources = overview.deletingLastPathComponent().appendingPathComponent(FeatureObjectKind.source.folder)
        let files = try FileManager.default.contentsOfDirectory(atPath: sources.path)
        XCTAssertTrue(files.contains { $0.hasSuffix("-attachment.md") })
    }

    func assertAFailedIntakeKeepsItsRequest() async throws {
        await fixture.setMode(.fail)
        var results: [String?] = []
        window.requests.intake = IntakeRequest(kind: .bug)
        let openBeforeFailure = tabs.opened
        flow.submitIntake(.bug, IntakeMaterial(input: "it breaks", attachments: [], linkedIssue: nil, commentOnIssue: false)) { results.append($0) }
        let failed = try await featureFlowWait { !results.isEmpty }
        XCTAssertTrue(failed)
        XCTAssertEqual(results.first ?? nil, "fixture failure")
        XCTAssertEqual(window.requests.intake?.kind, .bug)
        XCTAssertEqual(tabs.opened, openBeforeFailure)
    }

    func assertASecondSubmissionIsRefusedWhileOneRuns() async throws {
        await fixture.setMode(.delayedAnswer)
        var results: [String?] = []
        let existingFeatures = flow.features.features.count
        flow.submitIntake(.quickFeature, IntakeMaterial(input: "first", attachments: [], linkedIssue: 5, commentOnIssue: false)) { results.append($0) }
        flow.submitIntake(.quickFeature, IntakeMaterial(input: "second", attachments: [], linkedIssue: 5, commentOnIssue: false)) { results.append($0) }
        XCTAssertEqual(results.count, 1)
        XCTAssertTrue(results.first.flatMap { $0 }?.contains("already being made") == true)
        let delayedFinished = try await featureFlowWait { results.count == 2 }
        XCTAssertTrue(delayedFinished)
        XCTAssertNil(results.last ?? "missing")
        XCTAssertEqual(flow.features.features.count, existingFeatures + 1)
        // Let the first one's background steps end before the next scenario makes the assistant wait.
        let settled = try await featureFlowWait { flow.features.features.filter { $0.front.string("issue") == "#5" }.count == existingFeatures + 1 }
        XCTAssertTrue(settled)
    }

    func assertClosingCancelsThePendingSubmission() async throws {
        await fixture.setMode(.wait)
        var results: [String?] = []
        window.requests.intake = IntakeRequest(kind: .quickFeature)
        let previous = await fixture.count()
        flow.submitIntake(.quickFeature, IntakeMaterial(input: "one", attachments: [], linkedIssue: nil, commentOnIssue: false)) { results.append($0) }
        flow.submitIntake(.quickFeature, IntakeMaterial(input: "two", attachments: [], linkedIssue: nil, commentOnIssue: false)) { results.append($0) }
        XCTAssertEqual(results.count, 1)
        XCTAssertTrue(results.first.flatMap { $0 }?.contains("already being made") == true)
        for _ in 0..<200 {
            if await fixture.count() > previous { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let count = await fixture.count()
        XCTAssertEqual(count, previous + 1)
        let openBeforeClose = tabs.opened
        let featureFolder = root.appendingPathComponent("docs/features")
        let featuresBeforeClose = try FileManager.default.contentsOfDirectory(atPath: featureFolder.path).sorted()
        flow.close()
        let cancelled = try await featureFlowWait { results.count == 2 }
        if !cancelled {
            flow.features.assistant.stopAction("intake:quick-feature")
            _ = try await featureFlowWait { results.count == 2 }
        }
        XCTAssertTrue(cancelled, "Closing the window must cancel the pending assistant request and notify the sheet")
        let cancelledCalls = await fixture.cancellationCount()
        XCTAssertEqual(cancelledCalls, 1)
        XCTAssertNotNil(window.requests.intake)
        XCTAssertEqual(tabs.opened, openBeforeClose)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: featureFolder.path).sorted(), featuresBeforeClose)
    }
}

/// The documents an intake can be started from.
private struct IntakeDocuments {
    let root: URL
    let docs: URL
    let doc: URL
    let outside: URL
}

extension EditorHostTests {
    @MainActor func testRealFeatureFlowIntakeSubmission() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feature-intake-host-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = FeatureIntakeFixture()
        AIAssistantRunner.setTestRunner { request, delta, activity in try await fixture.run(request, delta, activity) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        _ = try ProjectWorkflowStore(projectRoot: root).save(.standard, expectedRevision: 0)
        let tabs = FeatureFlowTabsSpy()
        let flow = FeatureFlowCoordinator(project: window.project, assistants: window.terminals, tabs: tabs, panels: WindowPanels(layout: window.layout, chrome: window.chrome, requests: window.requests),
                                          sources: FeatureFlowSources(gitClient: window.composition.gitClient,
                                                                      research: window.composition.research))
        defer { flow.close() }
        flow.features.setup(root: root)
        let intake = IntakeSubmissionFixture(root: root, window: window, tabs: tabs, flow: flow, fixture: fixture)
        try await intake.assertAQuickFeatureIsMadeWithItsAttachment()
        try await intake.assertAFailedIntakeKeepsItsRequest()
        try await intake.assertASecondSubmissionIsRefusedWhileOneRuns()
        try await intake.assertClosingCancelsThePendingSubmission()
    }

    @MainActor func testRealFeatureFlowIntakeAndPresentation() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("feature-flow-host-" + UUID().uuidString)
        let root = base.appendingPathComponent("project", isDirectory: true)
        let docs = root.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let doc = docs.appendingPathComponent("spec.md")
        let outside = base.appendingPathComponent("outside.md")
        let created = root.appendingPathComponent("docs/features/new-idea/overview.md")
        try FileManager.default.createDirectory(at: created.deletingLastPathComponent(), withIntermediateDirectories: true)
        for url in [doc, outside, created] { try "fixture".write(to: url, atomically: true, encoding: .utf8) }
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: base.appendingPathComponent("recent.json"))
        defer { window.composition.close() }
        openKeepingFolderHistory(window, root)
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        try await assertEveryIntakeEntryPoint(window, documents: IntakeDocuments(root: root, docs: docs, doc: doc, outside: outside))
        try await assertCreatedWorkIsPresented(window, root: root, created: created)
    }

    @MainActor private func assertEveryIntakeEntryPoint(_ window: WorkspaceManager, documents: IntakeDocuments) async throws {
        let flow = window.flow
        let (root, docs, doc, outside) = (documents.root, documents.docs, documents.doc, documents.outside)
        flow.startIntake(.bug, fromIssue: 7)
        XCTAssertEqual(window.requests.intake?.kind, .bug)
        XCTAssertEqual(window.requests.intake?.linkedIssue, 7)
        XCTAssertEqual(window.requests.intake?.loadIssue, 7)
        let pull = try JSONDecoder().decode(GHPullRequest.self, from: Data(#"{"number":9,"title":"Fix it","headRefName":"fix","baseRefName":"main","state":"OPEN","url":"https://example.invalid/9"}"#.utf8))
        flow.startIntake(.feature, fromPullRequest: pull)
        XCTAssertEqual(window.requests.intake?.loadPullRequest, 9)
        XCTAssertEqual(window.requests.intake?.text, "Pull request #9: Fix it (fix → main)")
        flow.startIntake(.feature, fromDocument: doc)
        XCTAssertEqual(window.requests.intake?.attachments, [doc])
        XCTAssertEqual(window.requests.intake?.text, "Build a feature from the document docs/spec.md (attached).")
        flow.startIntake(.research, fromDocument: doc)
        XCTAssertEqual(window.requests.intake?.targets, [doc])
        XCTAssertEqual(window.requests.intake?.attachments, [])
        flow.startIntake(.understand, fromDocument: doc)
        XCTAssertEqual(window.requests.intake?.attachments, [])
        XCTAssertNil(window.requests.intake?.targets)
        XCTAssertTrue(window.requests.intake?.text.contains("docs/spec.md") == true)
        flow.startResearch(fromFolder: docs)
        XCTAssertEqual(window.requests.intake?.targets, [docs])
        XCTAssertTrue(window.requests.intake?.text.hasPrefix("Review the documents in docs and its subfolders") == true)
        flow.newResearch()
        XCTAssertEqual(window.requests.intake?.kind, .research)
        XCTAssertNil(window.requests.intake?.targets)
        await window.tabs.openTextFile(doc)
        XCTAssertEqual(flow.researchDefaultTargets, [doc])
        await window.tabs.openTextFile(outside)
        XCTAssertTrue(flow.researchDefaultTargets.isEmpty)
        window.toolTabs.open(.git)
        XCTAssertTrue(flow.researchDefaultTargets.isEmpty, "A tool tab is not a research document")
    }

    @MainActor private func assertCreatedWorkIsPresented(_ window: WorkspaceManager, root: URL, created: URL) async throws {
        let flow = window.flow
        flow.showCreatedProject(root, specification: "new-idea")
        XCTAssertEqual(flow.features.activeSlug, "new-idea")
        XCTAssertEqual(window.layout.leftPanel, "issues")
        XCTAssertEqual(window.layout.issuesFeature, "new-idea")
        XCTAssertEqual(window.layout.featureStage, .explore)
        XCTAssertEqual(window.layout.navigatorTab, .feature)
        XCTAssertTrue(window.chrome.showTOC)
        XCTAssertTrue(window.chrome.showFileTree)
        for _ in 0..<200 where window.tabs.activeTab?.url != created { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(window.tabs.activeTab?.url, created)
        let prototypeOverview = root.appendingPathComponent("prototype-overview.md")
        try "prototype".write(to: prototypeOverview, atomically: true, encoding: .utf8)
        flow.featureWritten("from-prototype", overview: prototypeOverview)
        XCTAssertEqual(flow.features.activeSlug, "from-prototype")
        XCTAssertEqual(window.layout.featureStage, .build)
        for _ in 0..<200 where window.tabs.activeTab?.url != prototypeOverview { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(window.tabs.activeTab?.url, prototypeOverview)
        flow.intakeFinished(.quickFeature, outcome: FeatureAssistant.IntakeOutcome(file: nil, feature: "quick"))
        XCTAssertEqual(window.layout.featureStage, .build)
        XCTAssertEqual(flow.features.activeSlug, "quick")
        flow.intakeFinished(.feature, outcome: FeatureAssistant.IntakeOutcome(file: nil, feature: "full"))
        XCTAssertEqual(window.layout.featureStage, .explore)
        XCTAssertEqual(flow.features.activeSlug, "full")
        let bugFile = root.appendingPathComponent("bug.md")
        try "bug".write(to: bugFile, atomically: true, encoding: .utf8)
        window.chrome.showTOC = false
        flow.intakeFinished(.bug, outcome: FeatureAssistant.IntakeOutcome(file: bugFile))
        XCTAssertTrue(window.chrome.showTOC)
        XCTAssertEqual(window.layout.navigatorTab, .feature)
        for _ in 0..<200 where window.tabs.activeTab?.url != bugFile { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(window.tabs.activeTab?.url, bugFile)
        flow.showFeatureContext("ctx")
        XCTAssertEqual(flow.features.activeSlug, "ctx")
        XCTAssertEqual(window.layout.issuesFeature, "ctx")
        XCTAssertTrue(window.chrome.showTOC)
        XCTAssertTrue(window.chrome.terminalVisible)
        flow.showFeatureContext(nil)
        XCTAssertEqual(window.layout.issuesFeature, "ctx")
    }
}
