import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Required HTML previews for UI features: the link check, the lifecycle condition on every step to Ready and every start, and
/// the paths that make a feature (Quick Feature, Prototype Studio, the project tools) with the real store and files.
@MainActor
final class PreviewTabsSpy: FeatureFlowTabs {
    var activeTab: OpenTab?
    private(set) var pages: [URL] = []
    func openFile(_ url: URL) {}
    func openFile(_ url: URL, inPlaceOf previous: URL?) {}
    func openHTML(_ url: URL) { pages.append(url) }
    func showGitHubTab(_ item: GitHubItem, root: URL) {}
    func reloadChangedOpenFiles(all: Bool) async {}
}

/// Answers the assistant's calls by their label: the quick intake and the preview generation.
actor PreviewAssistantFixture {
    var changesUI = true
    /// nil: the preview call fails.
    var previewFiles: [[String: String]]? = [["path": "index.html", "content": "<!doctype html><link rel=\"stylesheet\" href=\"styles.css\"><h1>Preview</h1>"],
                                             ["path": "styles.css", "content": "h1 { color: teal; }"]]
    /// Answers given to the next preview calls, in order, before `previewFiles`.
    private var queuedPreviews: [[[String: String]]] = []
    private(set) var labels: [String] = []
    private(set) var previewPrompts: [String] = []

    func set(changesUI: Bool) { self.changesUI = changesUI }
    func set(previewFiles: [[String: String]]?) { self.previewFiles = previewFiles }
    func queue(previews: [[[String: String]]]) { queuedPreviews = previews }
    func calls(_ prefix: String) -> Int { labels.filter { $0.hasPrefix(prefix) }.count }

    func run(_ request: CLICompletion.Request) throws -> CLICompletion.Result {
        let label = request.label ?? ""
        labels.append(label)
        if label.hasPrefix("preview:") {
            previewPrompts.append(request.prompt)
            if !queuedPreviews.isEmpty {
                return try CLICompletion.Result(text: "", structured: ["summary": "One screen", "files": queuedPreviews.removeFirst()],
                                                inputTokens: 0, outputTokens: 0, costUSD: nil)
            }
            guard let previewFiles else { throw NSError(domain: "PreviewFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "no drawing today"]) }
            return try CLICompletion.Result(text: "", structured: ["summary": "One screen", "files": previewFiles],
                                            inputTokens: 0, outputTokens: 0, costUSD: nil)
        }
        if label == "intake:quick-feature" {
            let object: [String: Any] = ["title": "Quick \(labels.count)", "idea": "A fixture", "problem": "A problem", "scope": "A scope",
                                         "analysis": "An analysis", "assumptions": [], "acceptance_criteria": ["It works"],
                                         "changes_ui": changesUI]
            return try CLICompletion.Result(text: "", structured: object, inputTokens: 0, outputTokens: 0, costUSD: nil)
        }
        // Source facts and anything else: an empty answer.
        return try CLICompletion.Result(text: "", structured: [String: Any](), inputTokens: 0, outputTokens: 0, costUSD: nil)
    }
}

final class FeaturePreviewHostTests: XCTestCase {
    func temporaryFolder(_ name: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name + "-" + UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    // MARK: The real store, the hand-off and the paths that make a feature

    @MainActor func makeFlow(_ root: URL) throws -> (window: WorkspaceManager, flow: FeatureFlowCoordinator, tabs: PreviewTabsSpy) {
        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        _ = try ProjectWorkflowStore(projectRoot: root).save(.standard, expectedRevision: 0)
        let tabs = PreviewTabsSpy()
        let flow = FeatureFlowCoordinator(project: window.project, assistants: window.terminals, tabs: tabs, panels: WindowPanels(layout: window.layout, chrome: window.chrome, requests: window.requests),
                                          sources: FeatureFlowSources(gitClient: window.composition.gitClient,
                                                                      research: window.composition.research))
        flow.features.setup(root: root)
        return (window, flow, tabs)
    }

    @MainActor func testQuickFeatureMakesItsPreview() async throws {
        let root = try temporaryFolder("preview-quick")
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = PreviewAssistantFixture()
        AIAssistantRunner.setTestRunner { request, _, _ in try await fixture.run(request) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let (window, flow, _) = try makeFlow(root)
        defer { flow.close(); window.composition.close() }
        let store = flow.features
        let assistant = store.assistant

        let quick = QuickPreviewRun(root: root, fixture: fixture, store: store, assistant: assistant)

        try await quick.assertAUIRequestGetsItsPreview()
        let undrawn = try await quick.assertAFailedPreviewLeavesADraft()
        try await quick.assertAPreviewCanBeGeneratedLater(undrawn)
        let generated = try await quick.assertASuppliedMockUpIsThePreview()
        let backend = try await quick.assertNoVisibleChangeNeedsNoPreview(generated: generated)
        try await quick.assertAUIChangeRedrawsThePreview(backend)
    }

    @MainActor func testPrototypeHandoffBringsItsSiteAsThePreview() async throws {
        let root = try temporaryFolder("preview-prototype")
        defer { try? FileManager.default.removeItem(at: root) }
        let (window, flow, _) = try makeFlow(root)
        defer { flow.close(); window.composition.close() }
        let store = flow.features
        let fm = FileManager.default
        let prototype = PrototypeFiles.folder(root: root, slug: "shop")
        let site = PrototypeFiles.site(of: prototype)
        try fm.createDirectory(at: site.appendingPathComponent("screens"), withIntermediateDirectories: true)
        try fm.createDirectory(at: site.appendingPathComponent("original/img"), withIntermediateDirectories: true)
        try "<link rel=\"stylesheet\" href=\"styles.css\"><script src=\"screens/cart.js\"></script>".write(to: site.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try "body{}".write(to: site.appendingPathComponent("styles.css"), atomically: true, encoding: .utf8)
        try "screen()".write(to: site.appendingPathComponent("screens/cart.js"), atomically: true, encoding: .utf8)
        try Data([0x89, 0x50]).write(to: site.appendingPathComponent("original/img/logo.png"))
        func plan(_ title: String, prototype: String) -> PrototypeHandoff.FeaturePlan {
            PrototypeHandoff.FeaturePlan(title: title, idea: "Match the prototype", overview: "# \(title)\n\n## Idea\n\nMatch the prototype\n",
                                         provenance: "Created from prototype \(prototype) v2", prototypeSlug: prototype,
                                         requirements: [.init(unitID: "cart", title: "Cart", statement: "The cart matches.", criteria: ["It matches"])],
                                         pictures: [])
        }
        let created = try await PrototypeFeatureWriter.write(plan("Match the shop", prototype: "shop"), into: store)
        var feature = try XCTUnwrap(store.feature(created.slug))
        XCTAssertEqual(feature.status, "ready")
        XCTAssertTrue(created.skipped.isEmpty, created.skipped.joined())
        XCTAssertEqual(FeaturePreview.changesUI(feature.front), true)
        XCTAssertEqual(store.lifecycle.history(.feature, created.slug)?.changes.last?.evidence, ["preview: preview/index.html"],
                       "ready is reached through the lifecycle, with the link as its evidence")
        // The copy opens without the prototype folder: every local file came along.
        try fm.removeItem(at: prototype)
        XCTAssertNotNil(FeaturePreview.check(overview: feature.overviewBody, folder: feature.folder).file)
        for path in ["styles.css", "screens/cart.js", "original/img/logo.png"] {
            XCTAssertTrue(fm.fileExists(atPath: feature.folder.appendingPathComponent("preview/" + path).path), path)
        }
        // A prototype whose site is gone: the feature is written, stays a draft and says why.
        let draft = try await PrototypeFeatureWriter.write(plan("Match the gone shop", prototype: "gone"), into: store)
        feature = try XCTUnwrap(store.feature(draft.slug))
        XCTAssertNotEqual(feature.status, "ready")
        XCTAssertEqual(draft.requirements, 1)
        XCTAssertTrue(draft.skipped.contains { $0.contains("stays a draft") && $0.contains("could not be copied") }, draft.skipped.joined())
        XCTAssertEqual(store.lastError, draft.skipped.last)
    }
}

/// One project whose quick features are made with the preview assistant's answers.
@MainActor
private struct QuickPreviewRun {
    let root: URL
    let fixture: PreviewAssistantFixture
    let store: FeatureStore
    let assistant: FeatureAssistant

    /// A UI request without a mock-up: the preview is generated, saved with the feature, linked, and the feature is ready.
    func assertAUIRequestGetsItsPreview() async throws {
        let made1 = await assistant.newQuickFeature(from: "Add a filter bar", attachments: [], linkedIssue: 1)
        let outcome = try XCTUnwrap(made1)
        let feature = try XCTUnwrap(store.feature(try XCTUnwrap(outcome.feature)))
        XCTAssertNil(outcome.note)
        XCTAssertEqual(feature.status, "ready")
        XCTAssertEqual(FeaturePreview.changesUI(feature.front), true)
        XCTAssertEqual(FeaturePreview.link(in: feature.overviewBody), "preview/index.html")
        XCTAssertTrue(FileManager.default.fileExists(atPath: feature.folder.appendingPathComponent("preview/styles.css").path), "local assets are saved with it")
        XCTAssertNotNil(FeaturePreview.check(overview: feature.overviewBody, folder: feature.folder).file)
        let generated = await fixture.calls("preview:")
        XCTAssertEqual(generated, 1)
    }

    /// Generation fails, or its files are refused: the feature stays an editable draft and the problem is named.
    /// Returns the feature whose files were refused.
    func assertAFailedPreviewLeavesADraft() async throws -> FeatureAssistant.IntakeOutcome {
        await fixture.set(previewFiles: nil)
        let made2 = await assistant.newQuickFeature(from: "Add a second bar", attachments: [], linkedIssue: 2)
        var outcome = try XCTUnwrap(made2)
        let feature = try XCTUnwrap(store.feature(try XCTUnwrap(outcome.feature)))
        XCTAssertNotEqual(feature.status, "ready")
        XCTAssertTrue(outcome.note?.contains("stays a draft") == true && outcome.note?.contains("not generated") == true, outcome.note ?? "nil")
        XCTAssertEqual(store.lastError, outcome.note)
        XCTAssertTrue(feature.overviewBody.contains("## Acceptance Criteria"), "the specification is kept")
        // The generated files are refused (no entry page): the same.
        await fixture.set(previewFiles: [["path": "styles.css", "content": "a{}"]])
        let made3 = await assistant.newQuickFeature(from: "Add a third bar", attachments: [], linkedIssue: 3)
        outcome = try XCTUnwrap(made3)
        XCTAssertNotEqual(store.feature(outcome.feature ?? "")?.status, "ready")
        XCTAssertTrue(outcome.note?.contains("no index.html") == true, outcome.note ?? "nil")
        return outcome
    }

    /// The author generates it later from the panel: the link opens and the feature can become ready.
    func assertAPreviewCanBeGeneratedLater(_ outcome: FeatureAssistant.IntakeOutcome) async throws {
        await fixture.set(previewFiles: [["path": "index.html", "content": "<h1>later</h1>"]])
        let later = try XCTUnwrap(outcome.feature)
        let problem = await assistant.generatePreview(later)
        XCTAssertNil(problem)
        XCTAssertTrue(store.moveFeature(later, to: "ready", by: .human("Boris"), surface: false).reachedStatus)
    }

    /// A supplied HTML mock-up is taken as the preview, with its assets, and nothing is generated.
    /// Returns the number of preview calls made so far.
    func assertASuppliedMockUpIsThePreview() async throws -> Int {
        let before = await fixture.calls("preview:")
        let mock = root.appendingPathComponent("mock.html"), sheet = root.appendingPathComponent("mock.css")
        try "<link rel=\"stylesheet\" href=\"mock.css\"><h1>Supplied</h1>".write(to: mock, atomically: true, encoding: .utf8)
        try "h1 { color: red; }".write(to: sheet, atomically: true, encoding: .utf8)
        let made4 = await assistant.newQuickFeature(from: "Use my mock-up", attachments: [mock, sheet], linkedIssue: 4)
        let outcome = try XCTUnwrap(made4)
        let feature = try XCTUnwrap(store.feature(try XCTUnwrap(outcome.feature)))
        XCTAssertEqual(feature.status, "ready")
        XCTAssertEqual(try String(contentsOf: feature.folder.appendingPathComponent("preview/index.html"), encoding: .utf8).contains("Supplied"), true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: feature.folder.appendingPathComponent("preview/mock.css").path))
        let after = await fixture.calls("preview:")
        XCTAssertEqual(after, before)
        return after
    }

    /// No visible change: ready without a preview, and none is generated.
    func assertNoVisibleChangeNeedsNoPreview(generated after: Int) async throws -> Feature {
        await fixture.set(changesUI: false)
        let made5 = await assistant.newQuickFeature(from: "Speed up the index", attachments: [], linkedIssue: 5)
        let outcome = try XCTUnwrap(made5)
        let feature = try XCTUnwrap(store.feature(try XCTUnwrap(outcome.feature)))
        XCTAssertEqual(feature.status, "ready")
        XCTAssertEqual(FeaturePreview.changesUI(feature.front), false)
        XCTAssertNil(FeaturePreview.link(in: feature.overviewBody))
        let last = await fixture.calls("preview:")
        XCTAssertEqual(last, after)
        return feature
    }

    /// A change of the UI requirements: the record is set and MarkView's own preview is drawn again.
    func assertAUIChangeRedrawsThePreview(_ unchanged: Feature) async throws {
        await fixture.set(previewFiles: [["path": "index.html", "content": "<h1>revised</h1>"]])
        await assistant.previewAfterSpecificationChange(unchanged.slug)
        let feature = try XCTUnwrap(store.feature(unchanged.slug))
        XCTAssertEqual(FeaturePreview.changesUI(feature.front), true)
        XCTAssertEqual(try String(contentsOf: feature.folder.appendingPathComponent("preview/index.html"), encoding: .utf8), "<h1>revised</h1>")
        XCTAssertTrue(store.discussion(feature.slug, limit: 10_000).contains("The HTML preview was updated to match."))
    }
}
