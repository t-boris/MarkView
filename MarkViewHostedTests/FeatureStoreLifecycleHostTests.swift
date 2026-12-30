import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testSharedLifecycleLogIsIsolated() async throws {
        let log = LifecycleLog.shared
        let url = log.testFileURL
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        XCTAssertEqual(url.deletingLastPathComponent().resolvingSymlinksInPath(), temporary)
        XCTAssertTrue(url.lastPathComponent.hasPrefix("markview-host-lifecycle-"))
        let project = "/isolated-lifecycle-test/" + UUID().uuidString
        defer { log.deleteProject(project) }
        XCTAssertNotNil(log.record(.workStarted, project: project, feature: "fixture", actor: "test"))
        await log.drainTestWrites()
        let written = try String(contentsOf: url, encoding: .utf8)
        let records = try written.split(separator: "\n").map { line in
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        }
        XCTAssertTrue(records.contains { $0["project"] as? String == project })
        log.deleteProject(project)
        await log.drainTestWrites()
        let remaining = try String(contentsOf: url, encoding: .utf8)
        let remainingRecords = try remaining.split(separator: "\n").map { line in
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        }
        XCTAssertFalse(remainingRecords.contains { $0["project"] as? String == project })
    }

    @MainActor func testNewProjectDraftRules() throws {
        NewProjectDraftChecks.draft()
        NewProjectDraftChecks.names()
        NewProjectDraftChecks.confirmationGate()
        NewProjectDraftChecks.foundation()
        NewProjectDraftChecks.origin()
        let record = NewProjectDraftChecks.publication()
        // The record is a schema-versioned store (AR-36): a record the previous version wrote still loads; one that cannot be read is
        // never taken for "no record" (a second repository could be created) and is never replaced without a backup.
        try NewProjectDraftChecks.connectionRecordStore(record)
        NewProjectDraftChecks.draftStore()
    }

    @MainActor func testDiscussionStoreRules() {
        DiscussionStoreChecks.promptAndParser()
        DiscussionStoreChecks.scope()
        DiscussionStoreChecks.schemaVersionedFiles()
        DiscussionStoreChecks.itemsOfADiscussion()
    }

    @MainActor func testFeatureStoreSchemaCompatibility() async {
        let suiteName = "feature-schema-host-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suiteName)!
        let isolatedSettings = Settings(defaults)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        await FeatureStoreSchemaChecks.run(settings: isolatedSettings)
    }

    @MainActor func testNewProjectCloseCancelsWork() async {
        let suiteName = "new-project-host-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suiteName)!
        let isolatedSettings = Settings(defaults)
        let draftFolder = FileManager.default.temporaryDirectory.appendingPathComponent("new-project-drafts-" + UUID().uuidString)
        let draftStore = ProjectDraftStore(folder: draftFolder)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: draftFolder)
        }
        let checks = NewProjectCancelChecks(isolatedSettings: isolatedSettings, draftStore: draftStore)
        await checks.startAndRestart()
        await checks.closeEndsTheJobs()
        await checks.closeEndsTheStep()
        await checks.storeOutlivesTheSheet()
    }
}

extension EditorHostTests {
    @MainActor func testFeatureStoresUseIndependentSettings() throws {
        let nameA = "feature-store-isolation-a-" + UUID().uuidString
        let nameB = "feature-store-isolation-b-" + UUID().uuidString
        let defaultsA = UserDefaults(suiteName: nameA)!
        let defaultsB = UserDefaults(suiteName: nameB)!
        let settingsA = Settings(defaultsA), settingsB = Settings(defaultsB)
        let project = FileManager.default.temporaryDirectory.appendingPathComponent("feature-store-isolation-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let first = FeatureStore(settings: settingsA), second = FeatureStore(settings: settingsB)
        defer {
            first.reset()
            second.reset()
            defaultsA.removePersistentDomain(forName: nameA)
            defaultsB.removePersistentDomain(forName: nameB)
            try? FileManager.default.removeItem(at: project)
        }
        first.setup(root: project)
        first.activeSlug = "fixture"
        let projectID = String(ContentHash.of(project.standardizedFileURL.path).prefix(12))
        let key = Setting.featureActive(project: projectID)
        XCTAssertEqual(settingsA.stored(key), "fixture")
        XCTAssertNil(settingsB.stored(key))
        second.setup(root: project)
        XCTAssertNil(second.activeSlug)
    }
}

/// The assistant of the attachment check: answers each source's facts, later sources first, and counts the calls with it at once.
private actor AttachmentAssistant {
    private var running = 0
    private(set) var peak = 0
    private(set) var calls = 0

    func run(_ request: CLICompletion.Request) async throws -> CLICompletion.Result {
        running += 1
        calls += 1
        peak = max(peak, running)
        defer { running -= 1 }
        // The prompt names the source as "## New source SRC-…: <file name>".
        let line = request.prompt.components(separatedBy: "\n").first { $0.hasPrefix("## New source ") } ?? ""
        let name = line.components(separatedBy: ": ").dropFirst().joined(separator: ": ")
        let number = Int(name.filter(\.isNumber)) ?? 0
        try await Task.sleep(nanoseconds: UInt64(max(1, 10 - number)) * 20_000_000)
        let answer: [String: Any] = ["role": FeatureVocabulary.sourceRoles[0], "summary": "About \(name).",
                                     "facts": [["text": "A fact from \(name)", "certainty": "stated"]]]
        return try CLICompletion.Result(text: "", structured: answer, inputTokens: 1, outputTokens: 1, costUSD: nil)
    }
}

extension EditorHostTests {
    /// The files attached to a new feature become sources in their order; their facts are asked for side by side and each lands in
    /// its own source although the answers come back in another order. Markdown files: the copy beside each source is its file,
    /// not a source of its own (BUG-131).
    @MainActor func testAttachedFilesBecomeSourcesInOrderWithTheirFactsAskedSideBySide() async throws {
        let suiteName = "feature-attachments-host-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feature-attachments-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = try (1...4).map { n -> URL in
            let url = root.appendingPathComponent("note-\(n).md")
            try "Attachment \(n) says the export takes \(n) minutes.\n".write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        let store = FeatureStore(settings: Settings(defaults))
        store.setup(root: root)
        store.reloadSync()
        defer { store.reset() }
        let slug = try XCTUnwrap(store.createFeature(title: "Attachments", idea: "Files come with the request"))
        let assistant = AttachmentAssistant()
        AIAssistantRunner.setTestRunner { request, _, _ in try await assistant.run(request) }
        defer { AIAssistantRunner.setTestRunner(nil) }

        await store.assistant.ingestFiles(files, into: slug)

        let sources = try XCTUnwrap(store.feature(slug)).list(.source).sorted { $0.id < $1.id }
        XCTAssertEqual(sources.map(\.title), files.map(\.lastPathComponent), "the sources are numbered in the order of the files")
        for source in sources {
            let facts = (source.front["facts"]?.list ?? []).compactMap { $0["text"]?.string }
            XCTAssertEqual(facts, ["A fact from \(source.title)"], "\(source.id) holds its own file's facts")
            let copy = source.url.deletingLastPathComponent().appendingPathComponent(source.front.string("file"))
            XCTAssertTrue(source.front.string("file").hasPrefix(source.id + "-")
                          && FileManager.default.fileExists(atPath: copy.path), "\(source.id) has its file copied in beside it")
        }
        // Read again from the files, as a relaunch or another window does: still one source per file.
        store.reloadSync()
        XCTAssertEqual(try XCTUnwrap(store.feature(slug)).list(.source).map(\.title).sorted(), files.map(\.lastPathComponent))
        let calls = await assistant.calls, peak = await assistant.peak
        XCTAssertEqual(calls, files.count, "one call per file")
        XCTAssertGreaterThan(peak, 1, "the files' facts are asked for at the same time")
        XCTAssertLessThanOrEqual(peak, CLICompletion.sideBySide, "never more than CLICompletion.sideBySide at once")
    }
}

extension EditorHostTests {
    /// Files chosen on the Sources panel start one job each; their fact extractions share the assistant's slots, so no more than
    /// `CLICompletion.sideBySide` ask at once, and each file still gets its own facts.
    @MainActor func testSourcesAddedTogetherShareTheFactSlots() async throws {
        let suiteName = "feature-sources-host-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feature-sources-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = try (1...5).map { n -> URL in
            let url = root.appendingPathComponent("note-\(n).txt")
            try "Note \(n) says the import takes \(n) minutes.\n".write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        let store = FeatureStore(settings: Settings(defaults))
        store.setup(root: root)
        store.reloadSync()
        defer { store.reset() }
        let slug = try XCTUnwrap(store.createFeature(title: "Imports", idea: "Import the old data"))
        let assistant = AttachmentAssistant()
        AIAssistantRunner.setTestRunner { request, _, _ in try await assistant.run(request) }
        defer { AIAssistantRunner.setTestRunner(nil) }

        // What the Sources panel does for the files chosen in its open panel.
        for url in files {
            XCTAssertTrue(store.assistant.start("ingest:" + url.path) { await $0.ingest(.file(url), into: slug) })
        }
        for _ in 0..<1000 where files.contains(where: { store.jobs.isRunning("ingest:" + $0.path) }) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        let calls = await assistant.calls, peak = await assistant.peak
        XCTAssertEqual(calls, files.count, "one fact extraction per file")
        XCTAssertEqual(peak, CLICompletion.sideBySide, "never more than CLICompletion.sideBySide at once")
        let sources = try XCTUnwrap(store.feature(slug)).list(.source)
        XCTAssertEqual(Set(sources.map(\.title)), Set(files.map(\.lastPathComponent)))
        for source in sources {
            let facts = (source.front["facts"]?.list ?? []).compactMap { $0["text"]?.string }
            XCTAssertEqual(facts, ["A fact from \(source.title)"], "\(source.id) holds its own file's facts")
        }
    }
}

/// The assistant's side of applying settlements: names the requirements and the overview a decision changes, then holds every
/// rewrite until all of them are with it (or a few seconds have passed), so an apply that waits for some rewrites before it starts
/// others never has them all in flight.
private actor SettlementAssistant {
    private var running = 0
    private(set) var peak = 0
    private(set) var rewrites: [String] = []
    let slug: String
    let expected: Int
    init(slug: String, expected: Int) { self.slug = slug; self.expected = expected }

    func run(_ request: CLICompletion.Request) async throws -> CLICompletion.Result {
        if request.label == "apply:" + slug {
            let changes: [[String: Any]] = [["id": "DEC-001", "requirements": ["REQ-001", "REQ-002", "OVERVIEW"]]]
            return try CLICompletion.Result(text: "", structured: ["changes": changes], inputTokens: 1, outputTokens: 1, costUSD: nil)
        }
        rewrites.append(request.label)
        running += 1
        peak = max(peak, running)
        for _ in 0..<150 where running < expected { try await Task.sleep(nanoseconds: 20_000_000) }
        running -= 1
        let object: [String: Any] = request.label.hasPrefix("apply:overview:")
            ? ["edits": []]
            : ["statement": "Settled by DEC-001 (\(request.label)).", "acceptance_criteria": ["It follows DEC-001."]]
        return try CLICompletion.Result(text: "", structured: object, inputTokens: 1, outputTokens: 1, costUSD: nil)
    }
}

extension EditorHostTests {
    /// A settlement rewrites every requirement and the overview it changes at the same time: none of the rewrites reads another's
    /// answer, so the overview does not wait for the requirements.
    @MainActor func testApplyingASettlementRewritesRequirementsAndOverviewSideBySide() async throws {
        let suiteName = "feature-apply-host-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feature-apply-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = FeatureStore(settings: Settings(defaults))
        store.setup(root: root)
        store.reloadSync()
        defer { store.reset() }
        let slug = try XCTUnwrap(store.createFeature(title: "Export", idea: "Export the report"))
        for title in ["Export as PDF", "Export as CSV"] {
            store.create(.requirement, in: slug, FeatureObjectDraft(
                title: title,
                body: "## Statement\n\nThe old text.\n\n## Acceptance Criteria\n\n- [ ] The old criterion.\n", provenance: "test"))
        }
        store.create(.decision, in: slug, FeatureObjectDraft(
            title: "Exports run in the background", body: "## Decision\n\nExports run in the background.\n",
            provenance: "test"))
        store.reloadSync()
        let feature = try XCTUnwrap(store.feature(slug))
        XCTAssertEqual(feature.list(.requirement).map(\.id).sorted(), ["REQ-001", "REQ-002"])
        XCTAssertEqual(feature.settlementsToApply.map(\.id), ["DEC-001"])
        let assistant = SettlementAssistant(slug: slug, expected: 3)
        AIAssistantRunner.setTestRunner { request, _, _ in try await assistant.run(request) }
        defer { AIAssistantRunner.setTestRunner(nil) }

        await store.assistant.applyDecisions(slug)

        let rewrites = await assistant.rewrites, peak = await assistant.peak
        XCTAssertEqual(rewrites.sorted(), ["apply:REQ-001", "apply:REQ-002", "apply:overview:" + slug])
        XCTAssertEqual(peak, 3, "both requirements and the overview are rewritten at the same time")
        let applied = try XCTUnwrap(store.feature(slug))
        for id in ["REQ-001", "REQ-002"] {
            XCTAssertEqual(applied.object(id)?.section("Statement"), "Settled by DEC-001 (apply:\(id)).", "\(id) holds its own rewrite")
        }
        XCTAssertFalse(applied.object("DEC-001")?.front.string("applied").isEmpty ?? true, "the decision is marked applied")
    }
}

extension EditorHostTests {
    /// A feature's priority is written by the project tools and the panel's menu, read back by them, and is what the Issues list
    /// sorts by (BUG-152: the sort read a front matter key nothing wrote).
    @MainActor func testAFeaturesPriorityIsRecordedAndSortedBy() throws {
        let suiteName = "feature-priority-host-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feature-priority-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = FeatureStore(settings: Settings(defaults))
        store.setup(root: root)
        store.reloadSync()
        defer { store.reset() }
        func slug(of reply: BrowserAgentTools.Reply) throws -> String {
            let text = reply.text
            let start = try XCTUnwrap(text.range(of: "Created feature ")).upperBound
            return String(text[start...].prefix { $0 != " " })
        }
        func priority(_ slug: String) -> String { store.feature(slug)?.front.string(FeatureVocabulary.priorityKey) ?? "?" }

        // An agent creates features with a priority, and without one.
        let urgent = try slug(of: ProjectToolRunner.run("markview_create_feature", ["title": "Urgent", "idea": "x", "priority": "High"], store: store))
        let later = try slug(of: ProjectToolRunner.run("markview_create_feature", ["title": "Later", "idea": "x", "priority": "low"], store: store))
        let open = try slug(of: ProjectToolRunner.run("markview_create_feature", ["title": "Open", "idea": "x"], store: store))
        XCTAssertEqual([priority(urgent), priority(later), priority(open)], ["high", "low", ""])
        var reply = ProjectToolRunner.run("markview_create_feature", ["title": "Bad", "idea": "x", "priority": "urgent"], store: store)
        XCTAssertTrue(reply.text.contains("`priority` must be one of: critical, high, medium, low"), reply.text)
        XCTAssertNil(store.features.first { $0.title == "Bad" }, "a refused value creates nothing")

        // It is changed and cleared with markview_update_feature, and read back with get and list.
        reply = ProjectToolRunner.run("markview_update_feature", ["feature": open, "priority": "critical"], store: store)
        XCTAssertTrue(reply.text.contains("Priority critical."), reply.text)
        XCTAssertTrue(ProjectToolRunner.run("markview_get_feature", ["feature": open], store: store).text.contains("priority critical"))
        XCTAssertTrue(ProjectToolRunner.run("markview_list_features", [:], store: store).text.contains("[\(store.feature(open)?.status ?? "")] priority critical"))
        reply = ProjectToolRunner.run("markview_update_feature", ["feature": urgent, "priority": "p0"], store: store)
        XCTAssertTrue(reply.text.contains("an empty string clears it"), reply.text)
        XCTAssertEqual(priority(urgent), "high", "a refused value changes nothing")
        reply = ProjectToolRunner.run("markview_update_feature", ["feature": later, "priority": ""], store: store)
        XCTAssertTrue(reply.text.contains("Priority cleared."), reply.text)
        XCTAssertEqual(priority(later), "")
        XCTAssertTrue(ProjectToolRunner.run("markview_get_feature", ["feature": later], store: store).text.contains("priority -"))

        // The panel's menu writes the same key; the files are read again as another window would.
        store.setPriority(later, "medium")
        store.reloadSync()
        XCTAssertEqual(priority(later), "medium")

        // The Issues list sorts by what was recorded: critical, high, medium.
        let sorted = IssueSort(field: .priority, descending: true).sorted(store.features.filter { [urgent, later, open].contains($0.slug) }) { $0.issueFacts }
        XCTAssertEqual(sorted.map(\.slug), [open, urgent, later])
        store.setPriority(open, nil)
        store.reloadSync()
        XCTAssertEqual(priority(open), "")
        let again = IssueSort(field: .priority, descending: true).sorted(store.features.filter { [urgent, later, open].contains($0.slug) }) { $0.issueFacts }
        XCTAssertEqual(again.last?.slug, open, "a feature without a priority comes last")
    }
}

extension EditorHostTests {
    /// The open feature's Previous and Next step through the features in the Issues list's order: the project's funnel filter
    /// and sort, no wrap-around, and no place for a feature the filter hides (step-through-features-from-the-open-feature).
    @MainActor func testPreviousAndNextFollowTheIssuesListOrder() throws {
        let suiteName = "feature-step-host-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feature-step-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = FeatureStore(settings: Settings(defaults))
        store.setup(root: root)
        store.reloadSync()
        defer { store.reset() }
        func create(_ title: String, _ priority: String) throws -> String {
            let text = ProjectToolRunner.run("markview_create_feature", ["title": title, "idea": "x", "priority": priority], store: store).text
            let start = try XCTUnwrap(text.range(of: "Created feature ")).upperBound
            return String(text[start...].prefix { $0 != " " })
        }
        let alpha = try create("Alpha", "low")
        let beta = try create("Beta", "critical")
        let gamma = try create("Gamma", "high")
        let delta = try create("Delta", "critical")
        store.reloadSync()
        /// "place / count, previous, next" with "-" for none.
        func step(_ id: String, _ ids: [String]) -> String {
            let step = ListStep(of: id, in: ids)
            return "\(step.place.map(String.init) ?? "-") / \(step.count), \(step.previous ?? "-"), \(step.next ?? "-")"
        }

        // Sorted by priority, highest first: the critical ones (same day, so by id, newest first), then high, then low.
        store.issueSort = IssueSort(field: .priority, descending: true)
        let byPriority = store.listedFeatures().map(\.slug)
        XCTAssertEqual(byPriority, [delta, beta, gamma, alpha])
        XCTAssertEqual(step(delta, byPriority), "1 / 4, -, \(beta)", "first: no Previous")
        XCTAssertEqual(step(beta, byPriority), "2 / 4, \(delta), \(gamma)")
        XCTAssertEqual(step(gamma, byPriority), "3 / 4, \(beta), \(alpha)", "from the last high one to the first low one")
        XCTAssertEqual(step(alpha, byPriority), "4 / 4, \(gamma), -", "last: no Next, no wrap")

        // The other direction and the other field reorder the steps the same way they reorder the list.
        store.issueSort = IssueSort(field: .priority, descending: false)
        XCTAssertEqual(store.listedFeatures().map(\.slug), [alpha, gamma, delta, beta])
        store.issueSort = IssueSort(field: .date, descending: false)
        XCTAssertEqual(store.listedFeatures().map(\.slug), [alpha, beta, delta, gamma], "same day: by id, oldest first")

        // A feature the funnel filter hides has no place and no neighbours.
        store.issueFilter = IssueFilter([.closed])
        let closedOnly = store.listedFeatures().map(\.slug)
        XCTAssertEqual(closedOnly, [], "every feature here is open")
        XCTAssertEqual(step(delta, closedOnly), "- / 0, -, -")
        store.issueFilter = IssueFilter()

        // A single feature: its place, and both buttons off.
        XCTAssertEqual(step(alpha, [alpha]), "1 / 1, -, -")
    }
}

extension EditorHostTests {
    /// The Issues list's percentage is the open header's readiness, its tooltip lists the conditions that make it up, and a
    /// finished feature shows none (readiness-in-the-issues-list).
    @MainActor func testTheIssuesListShowsTheReadinessOfUnfinishedFeatures() throws {
        let suiteName = "feature-readiness-host-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feature-readiness-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = FeatureStore(settings: Settings(defaults))
        store.setup(root: root)
        store.reloadSync()
        defer { store.reset() }
        let text = ProjectToolRunner.run("markview_create_feature", ["title": "Gamma", "idea": "x"], store: store).text
        let slug = String(text[try XCTUnwrap(text.range(of: "Created feature ")).upperBound...].prefix { $0 != " " })
        for (title, status) in [("One", "approved"), ("Two", "draft")] {
            let reply = ProjectToolRunner.run("markview_add_requirement", ["feature": slug, "title": title, "statement": "The system shall \(title).",
                                                                           "acceptance_criteria": ["It does \(title)."], "status": status], store: store)
            XCTAssertTrue(reply.text.contains("Added REQ-"), reply.text)
        }
        // A finished feature written by hand, as the list's Closed filter reads it.
        let done = root.appendingPathComponent("docs/features/shipped", isDirectory: true)
        try FileManager.default.createDirectory(at: done, withIntermediateDirectories: true)
        try "---\ntype: feature\nid: shipped\ntitle: Shipped\nstatus: done\nschema: 1\n---\n\n# Shipped\n".write(to: done.appendingPathComponent("overview.md"), atomically: true, encoding: .utf8)
        store.reloadSync()

        let feature = try XCTUnwrap(store.feature(slug))
        XCTAssertEqual(feature.readiness, 50, "not understood yet (its dimensions are unknown) 0/1, approved 1/2, criteria 2/2")
        XCTAssertEqual(feature.readinessSummary, """
            Readiness 50%
            Feature understood 0/1
            Requirements approved 1/2
            Acceptance criteria defined 2/2
            """, "the conditions with nothing to check (no findings, no decisions) are left out, as the percentage leaves them out")
        let workflow = store.lifecycle.workflow
        XCTAssertFalse(IssueStatus.isClosed(feature.issueFacts(in: workflow)), "an unfinished feature shows its percentage")
        XCTAssertTrue(IssueStatus.isClosed(try XCTUnwrap(store.feature("shipped")).issueFacts(in: workflow)), "a done feature shows none")
    }

    /// BUG-173: explicit GitHub issue links ignore pull request URLs, free-text PR/issue mentions, and the Validity check section.
    @MainActor func testBug173IssueReferencesIgnoreValidityCheckAndProsePRMentions() throws {
        var front = FrontMatter()
        front.set("issue", "#584")
        front.set("issues", list: ["#10, #11", "414"])
        front.set("github", "https://github.com/t-boris/MarkView/issues/41#issuecomment-1234")
        let prose = """
            **Verified against:** `origin/main` @ `3c5ecbf336` (2026-12-25) — Merge pull request #582 from t-boris/feat/ci-performance
            Fixed in PR #331 and pull request #282 (https://github.com/t-boris/MarkView/pull/39).
            See issue #12, epic #9, gh #5, or placeholder https://github.com/<owner>/<repo>/issues/99#issuecomment-1.
            Explicit body link: https://github.com/t-boris/MarkView/issues/42.
            """
        XCTAssertEqual(Feature.issueReferences(in: [prose], front: front), [10, 11, 41, 42, 414, 584])

        var prOnlyFront = FrontMatter()
        prOnlyFront.set("issue", "https://github.com/t-boris/MarkView/pull/582")
        prOnlyFront.set("issues", "see issue 77 in v2.3")
        XCTAssertEqual(Feature.issueReferences(in: [prose], front: prOnlyFront), [42])

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bug-173-refs-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let bugURL = root.appendingPathComponent("BUG-165-sample.md")
        let bugMarkdown = """
            ---
            type: bug
            id: BUG-165
            title: Sample bug with Validity check
            status: in-progress
            severity: low
            issue: "#584"
            ---

            # Sample bug with Validity check

            ## Summary

            Mentions PR #331 and issue #999 in prose.

            ## Validity check

            **Outcome:** Still present on main (checked 2026-12-25).

            **Verified against:** `origin/main` @ `3c5ecbf336` (2026-12-25) — Merge pull request #582 from t-boris/feat/ci-performance

            **Reason:** Also cites https://github.com/t-boris/MarkView/issues/777 as context.
            """
        try bugMarkdown.write(to: bugURL, atomically: true, encoding: .utf8)
        let report = try XCTUnwrap(BugReport.load(bugURL))
        XCTAssertEqual(report.issueNumbers, [584], "Validity check baseline PR #582 and URL #777 must not link to the bug")
        let syncItem = try XCTUnwrap(IssueSyncLoader.bug(bugURL))
        let synced = IssueSyncLinks.references(of: syncItem, origin: "t-boris/MarkView").map(\.target.number)
        XCTAssertEqual(synced, [584], "IssueSyncLoader.bug also excludes Validity check URLs")

        let explicitBodyURL = root.appendingPathComponent("BUG-166-explicit-url.md")
        try """
            ---
            type: bug
            id: BUG-166
            title: Explicit URL outside Validity check
            status: open
            ---

            # Explicit URL outside Validity check

            ## Summary

            Tracked at https://github.com/t-boris/MarkView/issues/600.
            """.write(to: explicitBodyURL, atomically: true, encoding: .utf8)
        XCTAssertEqual(try XCTUnwrap(BugReport.load(explicitBodyURL)).issueNumbers, [600])
    }

    /// BUG-173: multiple bugs sharing a Validity check baseline merge PR (#582) must not mark unrelated PRs ambiguous or block completion.
    @MainActor func testBug173SharedValidityCheckBaselineDoesNotBlockBugDeliveryEvidence() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bug-173-delivery-" + UUID().uuidString, isDirectory: true)
        let bugsDir = root.appendingPathComponent("docs/bugs", isDirectory: true)
        try FileManager.default.createDirectory(at: bugsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        func git(_ args: [String]) async throws {
            let out = await GitHubClient.execute(args, in: root, git: true, timeout: 20)
            XCTAssertEqual(out.status, 0, "git \(args.joined(separator: " ")) failed: \(out.stderr)")
        }
        try await git(["init", "-b", "main"])
        try await git(["config", "user.name", "Test"])
        try await git(["config", "user.email", "test@example.org"])

        func writeBug(_ key: String, issue: Int) throws {
            let text = """
                ---
                type: bug
                id: \(key)
                title: Bug \(key)
                status: in-progress
                severity: high
                issue: "#\(issue)"
                ---

                # Bug \(key)

                ## Validity check

                **Outcome:** Still present on main (checked 2026-12-25).

                **Verified against:** `origin/main` @ `3c5ecbf336` (2026-12-25) — Merge pull request #582 from t-boris/feat/ci-performance
                """
            try text.write(to: bugsDir.appendingPathComponent("\(key)-sample.md"), atomically: true, encoding: .utf8)
        }
        try writeBug("BUG-165", issue: 584)
        try writeBug("BUG-166", issue: 585)
        try "init\n".write(to: root.appendingPathComponent("App.swift"), atomically: true, encoding: .utf8)
        try await git(["add", "."])
        try await git(["commit", "-m", "Initial commit"])

        // Unrelated PR #582 (the shared baseline named in both bugs' Validity check sections)
        try await git(["checkout", "-b", "feat/ci-performance"])
        try "ci\n".write(to: root.appendingPathComponent("ci.swift"), atomically: true, encoding: .utf8)
        try await git(["add", "ci.swift"])
        try await git(["commit", "-m", "Optimize CI"])
        try await git(["checkout", "main"])
        try await git(["merge", "--no-ff", "feat/ci-performance", "-m", "Merge pull request #582 from example/feat/ci-performance\n\nCI speedups"])
        let baselineMergeSHA = (await GitHubClient.execute(["rev-parse", "HEAD"], in: root, git: true, timeout: 10)).stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        // Actual batch fix PR #593 naming BUG-165, BUG-166, #584, #585
        try await git(["checkout", "-b", "fix/batch-bugs"])
        try "fix\n".write(to: root.appendingPathComponent("fix.swift"), atomically: true, encoding: .utf8)
        try await git(["add", "fix.swift"])
        try await git(["commit", "-m", "Fix BUG-165 (#584) and BUG-166 (#585)"])
        try await git(["checkout", "main"])
        try await git(["merge", "--no-ff", "fix/batch-bugs", "-m", "Merge pull request #593 from example/fix/batch-bugs\n\nFix BUG-165 and BUG-166"])
        let fixMergeSHA = (await GitHubClient.execute(["rev-parse", "HEAD"], in: root, git: true, timeout: 10)).stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        // Later unrelated PR #594 whose PR description references #582
        try await git(["checkout", "-b", "fix/ci-hardening"])
        try "harden\n".write(to: root.appendingPathComponent("harden.swift"), atomically: true, encoding: .utf8)
        try await git(["add", "harden.swift"])
        try await git(["commit", "-m", "Harden CI"])
        try await git(["checkout", "main"])
        try await git(["merge", "--no-ff", "fix/ci-hardening", "-m", "Merge pull request #594 from example/fix/ci-hardening\n\nCI hardening"])
        let laterMergeSHA = (await GitHubClient.execute(["rev-parse", "HEAD"], in: root, git: true, timeout: 10)).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        // What GitHub knows: the merged pull request that brought each merge commit, with its description.
        let pullRequests: [String: (number: Int, body: String)] = [
            baselineMergeSHA: (582, "CI performance"),
            fixMergeSHA: (593, "Fixes #584 and #585 (BUG-165, BUG-166)"),
            laterMergeSHA: (594, "Follow-up to #582")
        ]

        let suiteName = "bug-173-delivery-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = FeatureStore(settings: Settings(defaults))
        store.setup(root: root)
        store.reloadSync()
        defer { store.reset() }

        XCTAssertEqual(store.bugs.first { $0.key == "BUG-165" }?.issueNumbers, [584])
        XCTAssertEqual(store.bugs.first { $0.key == "BUG-166" }?.issueNumbers, [585])

        let previousGitHub = Settings.standard.value(Setting.gitHubEnabled)
        Settings.standard.set(true, for: Setting.gitHubEnabled)
        defer { Settings.standard.set(previousGitHub, for: Setting.gitHubEnabled) }

        let transport = IssueEvidenceCollector.Transport(
            available: { true },
            repos: { _ in [GitHubRepo(slug: "example/project", remote: "origin", isUpstream: false)] },
            run: { args, dir, isGit, timeout in
                if isGit { return await GitHubClient.execute(args, in: dir, git: true, timeout: timeout) }
                if args.prefix(2) == ["api", "graphql"] {
                    return StandInGitHub.landedPullRequests(for: args.last ?? "") { pullRequests[$0] }
                }
                if args.prefix(2) == ["pr", "view"] {
                    let json = #"{"headRefOid":"\#(fixMergeSHA)","mergeCommit":{"oid":"\#(fixMergeSHA)"},"state":"MERGED","mergedAt":"2026-12-25T18:26:14Z"}"#
                    return GitHubClient.Output(status: 0, stdout: json, stderr: "")
                }
                if args.prefix(2) == ["run", "list"] {
                    return GitHubClient.Output(status: 0, stdout: #"[{"status":"completed","conclusion":"success"}]"#, stderr: "")
                }
                if args.prefix(2) == ["release", "list"] {
                    return GitHubClient.Output(status: 0, stdout: #"[{"tagName":"v7.82.0","publishedAt":"2026-12-25T18:45:53Z","isDraft":false}]"#, stderr: "")
                }
                if args.first == "api", args.count > 1, args[1].contains("/compare/") {
                    return GitHubClient.Output(status: 0, stdout: "ahead", stderr: "")
                }
                return GitHubClient.Output(status: 1, stdout: "", stderr: "")
            }
        )

        let (v165, v166) = await IssueEvidenceCollector.$transport.withValue(transport) {
            (await store.lifecycle.deliveryVerdict(.bug, "BUG-165"),
             await store.lifecycle.deliveryVerdict(.bug, "BUG-166"))
        }
        XCTAssertTrue(v165.isComplete, "BUG-165 should resolve complete via PR #593 without #582/#594 ambiguity: \(v165)")
        XCTAssertTrue(v166.isComplete, "BUG-166 should resolve complete via PR #593 without #582/#594 ambiguity: \(v166)")
    }
}
