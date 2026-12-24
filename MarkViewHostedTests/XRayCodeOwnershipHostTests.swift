import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testRealCodeExplanationCancellationAndRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("xray-explain-" + UUID().uuidString, isDirectory: true)
        let directory = root.appendingPathComponent("cache", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = XRayCancellationFixture()
        AIAssistantRunner.setTestRunner { request, delta, _ in try await fixture.run(request, onDelta: delta) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let store = CodeExplainStore()
        defer { store.reset() }
        let run = XRayExplainRun(store: store, fixture: fixture, root: root, directory: directory)
        try await run.firstExplanation()
        await fixture.holdCancellations()
        defer { Task { await fixture.releaseCancellations() } }
        try await run.replacement()
        try await run.resetThenAnswer()
    }

    @MainActor func testRealCodeNavigationCancellationAndReplacement() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("xray-navigation-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = XRayCancellationFixture()
        AIAssistantRunner.setTestRunner { request, delta, _ in try await fixture.run(request, onDelta: delta) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let navigation = CodeNavigationStore()
        defer { navigation.reset() }
        let events = XRayNavigationEvents()
        let observer = NotificationCenter.default.addObserver(forName: .codeNavEvent, object: navigation, queue: .main) { note in
            if let json = note.userInfo?["json"] as? String { events.append(json) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let sourceFolder = root.appendingPathComponent("Sources/App", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        let url = sourceFolder.appendingPathComponent("Model.swift")
        try "import Foundation\nstruct Model {}\n".write(to: url, atomically: true, encoding: .utf8)
        try "import Foundation\nstruct ViewThing { let model = Model() }\n"
            .write(to: sourceFolder.appendingPathComponent("ViewThing.swift"), atomically: true, encoding: .utf8)
        let run = XRayNavigationRun(navigation: navigation, fixture: fixture, events: events, url: url, root: root)
        try await run.latestLookupWins()
        try await run.stoppedQuestion()
        try await run.replacedQuestion()
    }

    /// A topic filter's rating is built from the sections alone: it runs while the keyword search does, and its levels replace the
    /// search's provisional ones.
    @MainActor func testCodeRatingRunsBesideItsKeywordSearch() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("xray-rate-" + UUID().uuidString, isDirectory: true)
        let directory = root.appendingPathComponent("cache", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = CodeRatingFixture()
        AIAssistantRunner.setTestRunner { request, _, _ in try await fixture.run(request) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let store = CodeExplainStore()
        defer { store.reset() }
        let path = "Sources/Model.swift"
        let content = "struct Model {}\nvar value = 1\n"
        store.explain(path: path, content: content, root: root, directory: directory, db: nil)
        try await xrayWait(500) { store.explanations[path] != nil && !store.working.contains(path) }
        XCTAssertEqual(store.explanations[path]?.sections.count, 2)
        let filter = ImportanceRater.Filter(id: "topic", name: "Topic", criterion: "where is the model", levels: ["strong", "none"])
        store.rate(path: path, content: content, filter: filter, in: .init(root: root, directory: directory, db: nil))
        try await xrayWait(1000) { !store.working.contains(path) }
        let peak = await fixture.peak
        XCTAssertEqual(peak, 2, "the rating is with the assistant while the keyword search is")
        let ratings = store.explanations[path]?.ratings["topic"]
        XCTAssertEqual(ratings?["s1"]?.level, "strong")
        XCTAssertEqual(ratings?["s1"]?.reason, "Declares the model.", "the rating replaces the provisional level")
        XCTAssertEqual(ratings?["s2"]?.level, "none")
    }
}

/// One file explained through the store, cancelled and explained again.
@MainActor private struct XRayExplainRun {
    let store: CodeExplainStore
    let fixture: XRayCancellationFixture
    let root: URL
    let directory: URL
    let path = "Sources/Model.swift"
    let content = "struct Model {}\nvar value = 1\n"

    private func explain() {
        store.explain(path: path, content: content, root: root, directory: directory, db: nil)
    }

    func firstExplanation() async throws {
        explain()
        try await xrayWait(500) { await fixture.requests("explain-file") == 1 }
        let firstRequests = await fixture.requests("explain-file")
        XCTAssertEqual(firstRequests, 1)
        XCTAssertTrue(store.working.contains(path))
    }

    func replacement() async throws {
        store.reset()
        try await xrayWait(500) { await fixture.cancellationEntryCount() == 1 }
        let entered = await fixture.cancellationEntryCount()
        XCTAssertEqual(entered, 1)
        XCTAssertTrue(store.working.isEmpty)
        XCTAssertTrue(store.explanations.isEmpty)
        explain()
        try await xrayWait(500) { await fixture.requests("explain-file") == 2 }
        let replacementRequests = await fixture.requests("explain-file")
        XCTAssertEqual(replacementRequests, 2)
        await fixture.releaseCancellations()
        try await xrayWait(500) { await fixture.cancellations("explain-file") == 1 }
        let cancelled = await fixture.cancellations("explain-file")
        XCTAssertEqual(cancelled, 1)
        XCTAssertTrue(store.working.contains(path), "The older cancelled task must not clear its replacement's state")
    }

    func resetThenAnswer() async throws {
        store.reset()
        try await xrayWait(500) { await fixture.cancellations("explain-file") == 2 }
        let bothCancelled = await fixture.cancellations("explain-file")
        XCTAssertEqual(bothCancelled, 2)
        XCTAssertTrue(store.working.isEmpty)
        XCTAssertTrue(store.explanations.isEmpty)
        XCTAssertTrue((try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.isEmpty ?? true)
        await fixture.answerNextCalls()
        explain()
        try await xrayWait(500) { store.explanations[path] != nil && !store.working.contains(path) }
        XCTAssertEqual(store.explanations[path]?.summary, "A fixture model.")
        XCTAssertFalse(store.working.contains(path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 1)
    }
}

/// Lookups and questions about one file of code.
@MainActor private struct XRayNavigationRun {
    let navigation: CodeNavigationStore
    let fixture: XRayCancellationFixture
    let events: XRayNavigationEvents
    let url: URL
    let root: URL

    private func ask(_ id: String, question: String) {
        navigation.ask(.init(id: id, question: question, snippet: "struct Model {}", start: 1, end: 1, path: "Sources/App/Model.swift",
                       language: "swift", history: [], url: url, root: root), db: nil)
    }

    func latestLookupWins() async throws {
        var opened: [String] = []
        let open: (URL, Int) -> Void = { url, _ in opened.append(url.lastPathComponent) }
        navigation.goToDefinition(.init(name: "Model", line: 1, url: url, path: "Sources/App/Model.swift", root: root), open: open)
        navigation.goToDefinition(.init(name: "ViewThing", line: 1, url: url, path: "Sources/App/Model.swift", root: root), open: open)
        try await xrayWait(500) { !opened.isEmpty }
        XCTAssertEqual(opened, ["ViewThing.swift"], "The latest symbol lookup wins")
        let beforeUsage = events.count()
        navigation.findUsages(name: "Model", url: url, path: "Sources/App/Model.swift", root: root)
        navigation.reset()
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(events.count(), beforeUsage, "A lookup cancelled on close must not send results")
    }

    func stoppedQuestion() async throws {
        ask("q1", question: "Why?")
        try await xrayWait(500) { await fixture.requests("code-question") == 1 }
        let firstRequests = await fixture.requests("code-question")
        XCTAssertEqual(firstRequests, 1)
        navigation.stopAnswer(id: "q1")
        try await xrayWait(500) { await fixture.cancellations("code-question") == 1 && events.containsStopped("q1") }
        let firstCancelled = await fixture.cancellations("code-question")
        XCTAssertEqual(firstCancelled, 1)
        XCTAssertTrue(events.containsStopped("q1"))
    }

    func replacedQuestion() async throws {
        ask("q2", question: "First")
        try await xrayWait(500) { await fixture.requests("code-question") == 2 }
        ask("q2", question: "Replacement")
        try await xrayWait(500) {
            let requests = await fixture.requests("code-question")
            let cancellations = await fixture.cancellations("code-question")
            return requests == 3 && cancellations == 2
        }
        let requests = await fixture.requests("code-question")
        let replaced = await fixture.cancellations("code-question")
        XCTAssertEqual(requests, 3)
        XCTAssertEqual(replaced, 2)
        navigation.reset()
        try await xrayWait(500) { await fixture.cancellations("code-question") == 3 }
        let cancelled = await fixture.cancellations("code-question")
        XCTAssertEqual(cancelled, 3)
    }
}

/// Explains a file at once, then holds the keyword search and the rating of a topic filter until both are with it (or a few
/// seconds have passed), so a rating that waits for the search never has both in flight.
private actor CodeRatingFixture {
    private var running = 0
    private(set) var peak = 0

    func run(_ request: CLICompletion.Request) async throws -> CLICompletion.Result {
        if request.label == "explain-file" {
            let sections: [[String: Any]] = [
                ["startLine": 1, "endLine": 1, "title": "Model", "explanation": "The model.", "importance": "normal"],
                ["startLine": 2, "endLine": 2, "title": "Value", "explanation": "A value.", "importance": "normal"],
            ]
            return try CLICompletion.Result(text: "", structured: ["summary": "A model file.", "sections": sections],
                                            inputTokens: 0, outputTokens: 0, costUSD: nil)
        }
        running += 1
        peak = max(peak, running)
        for _ in 0..<150 where running < 2 { try await Task.sleep(nanoseconds: 20_000_000) }
        running -= 1
        let object: [String: Any] = request.prompt.hasPrefix("Criterion:")
            ? ["terms": ["model", "struct"]]
            : ["ratings": [["key": "s1", "level": "strong", "reason": "Declares the model."],
                           ["key": "s2", "level": "none", "reason": "A plain value."]]]
        return try CLICompletion.Result(text: "", structured: object, inputTokens: 0, outputTokens: 0, costUSD: nil)
    }
}
