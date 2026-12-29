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

    /// Create closes the sheet at once and leaves the window as it is; when the feature is made the right panel opens on it and
    /// the document in the editor stays.
    func assertAQuickFeatureIsMadeBehindTheWindow() async throws {
        await fixture.setMode(.delayedAnswer)
        let attachment = root.appendingPathComponent("attachment.md")
        try "attachment fixture".write(to: attachment, atomically: true, encoding: .utf8)
        window.layout.navigatorTab = .contents
        window.layout.leftPanel = "files"
        window.chrome.showTOC = false
        window.chrome.terminalVisible = false
        window.requests.intake = IntakeRequest(kind: .quickFeature)
        flow.submitIntake(.quickFeature, IntakeMaterial(input: "make it\nand more", attachments: [attachment], linkedIssue: 5, commentOnIssue: false))
        XCTAssertNil(window.requests.intake, "the sheet closes with Create, before the assistant has answered")
        XCTAssertEqual(flow.makings.map(\.summary), ["make it"])
        XCTAssertNil(flow.makings.first?.failure)
        XCTAssertEqual(window.layout.navigatorTab, .contents, "the window is where the person left it while the feature is made")
        XCTAssertFalse(window.chrome.terminalVisible)
        XCTAssertTrue(flow.features.features.isEmpty)
        let made = try await featureFlowWait { flow.makings.isEmpty }
        XCTAssertTrue(made)
        let feature = try XCTUnwrap(flow.features.features.first)
        XCTAssertEqual(feature.title, "Fixture feature")
        XCTAssertEqual(flow.features.activeSlug, feature.slug)
        XCTAssertTrue(window.chrome.terminalVisible, "the right panel opens when the feature is made, also when it was closed")
        XCTAssertEqual(window.layout.navigatorTab, .feature, "and it is on the feature")
        XCTAssertTrue(window.chrome.showTOC)
        XCTAssertEqual(window.layout.featureStage, .build)
        XCTAssertEqual(window.layout.issuesFeature, feature.slug)
        XCTAssertEqual(window.layout.leftPanel, "files", "the left panel stays where the person is")
        XCTAssertEqual(tabs.opened, [], "no document is opened over the one the person works in")
        let overview = feature.overviewURL
        let linked = try await featureFlowWait {
            (try? String(contentsOf: overview, encoding: .utf8)).map { FrontMatter.split($0).0.string("issue") } == "#5"
        }
        XCTAssertTrue(linked, "the steps after the specification finish behind the window")
        let intakeRequest = await fixture.firstRequest(labelled: "intake:quick-feature:")
        XCTAssertTrue(intakeRequest?.prompt.contains("make it") == true)
        XCTAssertTrue(intakeRequest?.prompt.contains("attachment.md") == true)
        let sources = overview.deletingLastPathComponent().appendingPathComponent(FeatureObjectKind.source.folder)
        let files = try FileManager.default.contentsOfDirectory(atPath: sources.path)
        XCTAssertTrue(files.contains { $0.hasSuffix("-attachment.md") })
    }

    /// What the assistant does not make is kept with its text, its files and the reason; opened again and made, the bug has its
    /// attachment (the copy of the report that was not written is not in its way).
    func assertWhatIsNotMadeIsKeptAndOpensAgain() async throws {
        await fixture.setMode(.fail)
        let attachment = root.appendingPathComponent("log.txt")
        try "a log".write(to: attachment, atomically: true, encoding: .utf8)
        let openBefore = tabs.opened
        flow.submitIntake(.bug, IntakeMaterial(input: "it breaks", attachments: [attachment], linkedIssue: 7, commentOnIssue: true))
        XCTAssertNil(window.requests.intake)
        let failed = try await featureFlowWait { flow.makings.first?.failure != nil }
        XCTAssertTrue(failed)
        let unmade = try XCTUnwrap(flow.makings.first)
        XCTAssertEqual(unmade.failure, "fixture failure")
        XCTAssertNil(window.requests.intake, "no sheet comes back by itself")
        XCTAssertEqual(tabs.opened, openBefore)
        XCTAssertNil(flow.features.assistant.actions[unmade.key], "the reason is told in one place")
        XCTAssertTrue(flow.features.bugs.isEmpty)
        flow.reopen(unmade)
        XCTAssertTrue(flow.makings.isEmpty)
        let again = try XCTUnwrap(window.requests.intake)
        XCTAssertEqual(again.kind, .bug)
        XCTAssertEqual(again.text, "it breaks")
        XCTAssertEqual(again.attachments, [attachment])
        XCTAssertEqual(again.linkedIssue, 7)
        XCTAssertTrue(again.commentOnIssue)
        XCTAssertEqual(again.failure, "fixture failure")
        await fixture.setMode(.bugAnswer)
        flow.submitIntake(.bug, IntakeMaterial(input: again.text, attachments: again.attachments, linkedIssue: nil, commentOnIssue: false))
        let made = try await featureFlowWait { flow.makings.isEmpty }
        XCTAssertTrue(made)
        let bug = try XCTUnwrap(flow.features.bugs.first)
        XCTAssertEqual(tabs.opened.last?.resolvingSymlinksInPath().path, bug.url.resolvingSymlinksInPath().path,
                       "the panel shows a bug by its report, so the report opens")
        XCTAssertEqual(window.layout.navigatorTab, .feature)
        XCTAssertTrue(window.chrome.terminalVisible)
        let report = try String(contentsOf: bug.url, encoding: .utf8)
        XCTAssertTrue(report.contains("assets/\(bug.key)-log.txt"), "the attachment is in the report made at the second try")
    }

    /// Several are made side by side: each with a call of its own, and two bugs do not take one number.
    func assertSeveralAreMadeSideBySide() async throws {
        await fixture.setMode(.delayedAnswer)
        let features = flow.features.features.count, bugs = flow.features.bugs.count
        let calls = await fixture.count()
        flow.submitIntake(.quickFeature, IntakeMaterial(input: "first", attachments: [], linkedIssue: 5, commentOnIssue: false))
        flow.submitIntake(.quickFeature, IntakeMaterial(input: "second", attachments: [], linkedIssue: 5, commentOnIssue: false))
        flow.submitIntake(.bug, IntakeMaterial(input: "one bug", attachments: [], linkedIssue: 8, commentOnIssue: false))
        flow.submitIntake(.bug, IntakeMaterial(input: "another bug", attachments: [], linkedIssue: 9, commentOnIssue: false))
        XCTAssertEqual(flow.makings.count, 4)
        XCTAssertEqual(Set(flow.makings.map(\.key)).count, 4)
        var asked = calls
        for _ in 0..<100 where asked < calls + 4 {
            try await Task.sleep(nanoseconds: 5_000_000)
            asked = await fixture.count()
        }
        XCTAssertEqual(asked, calls + 4)
        XCTAssertEqual(flow.makings.count, 4, "every one is asked for before the first is answered")
        let made = try await featureFlowWait { flow.makings.isEmpty }
        XCTAssertTrue(made)
        XCTAssertEqual(flow.features.features.count, features + 2)
        XCTAssertEqual(flow.features.bugs.count, bugs + 2)
        XCTAssertEqual(Set(flow.features.bugs.map(\.key)).count, bugs + 2, "two reports written side by side have two numbers")
        // Let the features' later steps end before the next scenario makes the assistant wait.
        let settled = try await featureFlowWait { flow.features.features.filter { $0.front.string("issue") == "#5" }.count == features + 2 }
        XCTAssertTrue(settled)
    }

    /// Stop ends the assistant's call; what was being made stays, to be opened again.
    func assertStopKeepsWhatWasBeingMade() async throws {
        await fixture.setMode(.wait)
        let calls = await fixture.count(), cancelled = await fixture.cancellationCount()
        flow.submitIntake(.feature, IntakeMaterial(input: "a long one", attachments: [], linkedIssue: nil, commentOnIssue: false))
        let making = try XCTUnwrap(flow.makings.first)
        for _ in 0..<200 {
            if await fixture.count() > calls { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        flow.stop(making)
        let stopped = try await featureFlowWait { flow.makings.first?.failure != nil }
        XCTAssertTrue(stopped)
        XCTAssertEqual(flow.makings.first?.failure, "Stopped before it was made.")
        let cancelledNow = await fixture.cancellationCount()
        XCTAssertEqual(cancelledNow, cancelled + 1)
        flow.dismiss(making)
        XCTAssertTrue(flow.makings.isEmpty)
    }

    /// Closing the folder ends the work and keeps nothing of it.
    func assertClosingEndsWhatIsBeingMade() async throws {
        await fixture.setMode(.wait)
        let calls = await fixture.count(), cancelled = await fixture.cancellationCount()
        flow.submitIntake(.quickFeature, IntakeMaterial(input: "one", attachments: [], linkedIssue: nil, commentOnIssue: false))
        for _ in 0..<200 {
            if await fixture.count() > calls { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let openBeforeClose = tabs.opened
        let featureFolder = root.appendingPathComponent("docs/features")
        let featuresBeforeClose = try FileManager.default.contentsOfDirectory(atPath: featureFolder.path).sorted()
        flow.close()
        XCTAssertTrue(flow.makings.isEmpty)
        var cancelledNow = cancelled
        for _ in 0..<200 where cancelledNow == cancelled {
            try await Task.sleep(nanoseconds: 10_000_000)
            cancelledNow = await fixture.cancellationCount()
        }
        XCTAssertEqual(cancelledNow, cancelled + 1, "closing the window ends the assistant's call")
        XCTAssertNil(window.requests.intake)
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
        try await intake.assertAQuickFeatureIsMadeBehindTheWindow()
        try await intake.assertWhatIsNotMadeIsKeptAndOpensAgain()
        try await intake.assertSeveralAreMadeSideBySide()
        try await intake.assertStopKeepsWhatWasBeingMade()
        try await intake.assertClosingEndsWhatIsBeingMade()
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
