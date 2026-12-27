import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Answers the book's chapter calls at once and holds each "parts" call until a second one is running (or a few seconds have
/// passed), so a run that makes the parts calls one after another never has two of them in flight.
/// Rates every item of an importance call as "high" after a short wait, counting the calls with the assistant at once: a zoom that
/// starts every container's rating together has them all in flight.
private actor XRayZoomRatingFixture {
    private var running = 0
    private(set) var peak = 0
    private(set) var calls = 0

    func run(_ request: CLICompletion.Request) async throws -> CLICompletion.Result {
        guard request.label == "importance" else {
            return try CLICompletion.Result(text: "", structured: [String: Any](), inputTokens: 0, outputTokens: 0, costUSD: nil)
        }
        calls += 1
        running += 1
        peak = max(peak, running)
        defer { running -= 1 }
        try await Task.sleep(nanoseconds: 250_000_000)
        let keys = request.prompt.split(separator: "\n").compactMap { line -> String? in
            line.hasPrefix("### key: ") ? String(line.dropFirst("### key: ".count)) : nil
        }
        let ratings: [[String: Any]] = keys.map { ["key": $0, "level": "high", "reason": "Rated by the fixture."] }
        return try CLICompletion.Result(text: "", structured: ["ratings": ratings], inputTokens: 0, outputTokens: 0, costUSD: nil)
    }
}
private actor XRayBookPartsFixture {
    private var running = 0
    private(set) var peak = 0
    private(set) var partsCalls = 0

    func run(_ request: CLICompletion.Request) async throws -> CLICompletion.Result {
        guard request.label == "xray-book:parts" else {
            let object: [String: Any] = ["chapter": ["summary": "What \(request.label) says."], "sections": []]
            return try CLICompletion.Result(text: "", structured: object, inputTokens: 0, outputTokens: 0, costUSD: nil)
        }
        partsCalls += 1
        running += 1
        peak = max(peak, running)
        for _ in 0..<150 where running < 2 { try await Task.sleep(nanoseconds: 20_000_000) }
        running -= 1
        let ids = request.prompt.split(separator: "\n").compactMap { line -> String? in
            guard line.hasPrefix("- ") else { return nil }
            return line.dropFirst(2).split(separator: " ").first.map(String.init)
        }
        var object: [String: Any] = ["parts": ids.map { ["id": $0, "summary": "Blurb of \($0)"] }]
        if request.systemPrompt?.contains("the BOOK itself") == true { object["book"] = ["summary": "The whole book."] }
        return try CLICompletion.Result(text: "", structured: object, inputTokens: 0, outputTokens: 0, costUSD: nil)
    }
}
/// Answers the calls of one Analyze by their kind (the naming by its "clusters" schema, the deployment map by its "nodes" schema,
/// the Book by its `xray-book:` label) and counts the calls with it at once. Every cluster is named "Named <id>" and rated
/// critical, every chapter is summarized "What <path> says." and rated high. In `.namingLast` the naming holds its answer until
/// the Book's work is on screen; in `.bookLast` it holds it until a chapter call has started, and every chapter call holds its
/// answer until the naming is on screen. Each wait gives up after 3 seconds, and the other calls take a short while, so calls that
/// start together overlap.
private actor XRayAnalyzeFixture {
    enum Order { case namingLast, bookLast }

    private let order: Order
    private let namingShown: @Sendable @MainActor () -> Bool
    private let bookShown: @Sendable @MainActor () -> Bool
    private var running = 0
    private var naming = 0
    private var chaptersStarted = 0
    private var activeChapters = 0
    private(set) var peak = 0
    private(set) var bookStartedWhileNaming = false

    init(order: Order, namingShown: @escaping @Sendable @MainActor () -> Bool, bookShown: @escaping @Sendable @MainActor () -> Bool) {
        self.order = order
        self.namingShown = namingShown
        self.bookShown = bookShown
    }

    private func hold(until shown: @Sendable @MainActor () -> Bool) async throws {
        for _ in 0..<150 {
            if await shown() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func run(_ request: CLICompletion.Request) async throws -> CLICompletion.Result {
        running += 1
        peak = max(peak, running)
        defer { running -= 1 }
        let properties = request.jsonSchema?["properties"] as? [String: Any] ?? [:]
        let answer: [String: Any]
        if properties["capabilities"] != nil {
            answer = try await namingAnswer(request.prompt)
        } else if properties["nodes"] != nil {
            try await Task.sleep(nanoseconds: 100_000_000)
            let node: [String: Any] = ["id": "app", "name": "Fixture app", "kind": "app", "tech": "macOS app", "summary": "The app.",
                                       "parent": "", "runs": [String]()]
            answer = ["nodes": [node], "edges": [[String: Any]]()]
        } else if request.label == "xray-book:parts" {
            answer = ["parts": [[String: Any]](), "book": ["summary": "The whole book."]]
        } else {
            answer = try await chapterAnswer(request.label)
        }
        return try CLICompletion.Result(text: "", structured: answer, inputTokens: 0, outputTokens: 0, costUSD: nil)
    }

    private func namingAnswer(_ prompt: String) async throws -> [String: Any] {
        if activeChapters > 0 { bookStartedWhileNaming = true }
        naming += 1
        defer { naming -= 1 }
        switch order {
        case .namingLast: try await hold(until: bookShown)
        case .bookLast: for _ in 0..<150 where chaptersStarted == 0 { try await Task.sleep(nanoseconds: 20_000_000) }
        }
        let ids = prompt.split(separator: "\n").compactMap { line -> String? in
            guard line.hasPrefix("s") else { return nil }
            return line.split(separator: " ").first.map(String.init)
        }
        let theme: [String: Any] = ["id": "orders", "name": "Manage orders", "purpose": "Order lifecycle", "layer": "Trading",
                                    "parent": "", "importance": "high", "sources": [], "uses": [], "features": [], "partial": false]
        let operation: [String: Any] = ["id": "create", "name": "Create order", "purpose": "Record an order", "layer": "",
                                        "parent": "orders", "importance": "critical", "sources": ids, "uses": [], "features": [], "partial": false]
        return ["capabilities": [theme, operation]]
    }

    private func chapterAnswer(_ label: String) async throws -> [String: Any] {
        chaptersStarted += 1
        activeChapters += 1
        defer { activeChapters -= 1 }
        if naming > 0 { bookStartedWhileNaming = true }
        switch order {
        case .namingLast: try await Task.sleep(nanoseconds: 100_000_000)
        case .bookLast: try await hold(until: namingShown)
        }
        let path = String(label.dropFirst("xray-book:".count))
        return ["chapter": ["summary": "What \(path) says.", "importance": "high"], "sections": [[String: Any]]()]
    }
}

extension EditorHostTests {
    /// The parts of a book are described by calls that do not depend on each other: they run side by side, and every part gets
    /// the blurb of its own call.
    @MainActor func testXRayBookPartsAreDescribedSideBySide() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("xray-book-parts-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // More parts than one call lists (`BookAnnotator.partsPerCall`), so the parts need two calls.
        let partCount = BookAnnotator.partsPerCall + 5
        try writeParts(partCount, under: root)
        let restoreSettings = xrayQuietSettings()
        defer { restoreSettings() }
        let fixture = XRayBookPartsFixture()
        AIAssistantRunner.setTestRunner { request, _, _ in try await fixture.run(request) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let store = ArchitectureStore()
        defer { store.reset() }
        store.open(root: root, db: nil)
        try await xrayWait(1000) { store.snapshot?.view("docs") != nil && !store.isBusy }
        XCTAssertNotNil(store.snapshot?.view("docs"))
        store.describeBook(path: nil, root: root, db: nil)
        try await xrayWait(3000) {
            if store.isBusy { return false }
            return await fixture.partsCalls > 0
        }
        let calls = await fixture.partsCalls
        let peak = await fixture.peak
        XCTAssertEqual(calls, 2, "two calls describe the parts")
        XCTAssertEqual(peak, 2, "the parts calls run at the same time")
        let nodes = store.snapshot?.view("docs")?.nodes ?? []
        let parts = nodes.filter { $0.kind == "dir" }
        XCTAssertEqual(parts.count, partCount)
        XCTAssertTrue(parts.allSatisfy { $0.summary == "Blurb of \($0.id)" }, "every part has the blurb of its own call")
        XCTAssertEqual(nodes.first { $0.kind == "root" }?.summary, "The whole book.")
        XCTAssertNil(store.error)
    }

    private func writeParts(_ partCount: Int, under root: URL) throws {
        for index in 1...partCount {
            let folder = root.appendingPathComponent(String(format: "part-%02d", index), isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try "Plain notes about part \(index).\n".write(to: folder.appendingPathComponent("notes.md"), atomically: true, encoding: .utf8)
        }
    }

    /// Zooming out over many containers asks for every container's importance at once; the ratings run `CLICompletion.sideBySide`
    /// at a time and every container still gets its own.
    @MainActor func testZoomRatingsShareTheStoreSlots() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("xray-zoom-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try writeModules(under: root)
        let restoreSettings = xrayQuietSettings()
        defer { restoreSettings() }
        let fixture = XRayZoomRatingFixture()
        AIAssistantRunner.setTestRunner { request, _, _ in try await fixture.run(request) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        let store = ArchitectureStore()
        defer { store.reset() }
        store.open(root: root, db: nil)
        try await xrayWait(1000) { store.snapshot?.view("modules") != nil && !store.isBusy }
        let view = try XCTUnwrap(store.snapshot?.view("modules"))
        let kinds: Set<String> = ["component", "dir", "package", "file"]
        let parents = Set(view.nodes.filter { kinds.contains($0.kind) }.compactMap(\.parent)).sorted()
        XCTAssertGreaterThan(parents.count, CLICompletion.sideBySide + 1, "more containers than slots: \(parents)")
        for parent in parents {
            store.filters.rateImportance(viewId: "modules", parentId: parent, filterId: "importance", root: root, db: nil)
        }
        let rateable = view.nodes.filter({ kinds.contains($0.kind) && $0.parent != nil }).count
        try await xrayWait(1000) {
            let calls = await fixture.calls
            let rated = store.snapshot?.ratings["importance"]?.count ?? 0
            return calls == parents.count && rated >= rateable
        }
        let calls = await fixture.calls, peak = await fixture.peak
        XCTAssertEqual(calls, parents.count, "one rating per container")
        XCTAssertEqual(peak, CLICompletion.sideBySide, "never more than CLICompletion.sideBySide ratings at once")
        let ratings = store.snapshot?.ratings["importance"] ?? [:]
        XCTAssertFalse(ratings.isEmpty)
        XCTAssertTrue(ratings.values.allSatisfy { $0.level == "high" }, "every container's items hold their rating")
    }

    private func writeModules(under root: URL) throws {
        for module in 1...6 {
            let folder = root.appendingPathComponent(String(format: "Sources/Module%02d", module), isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in ["Model", "View"] {
                try "struct \(file)\(module) { var value = \(module) }\n"
                    .write(to: folder.appendingPathComponent("\(file)\(module).swift"), atomically: true, encoding: .utf8)
            }
        }
    }

    /// Analyze annotates the Book while it names the components, and the Book's work stays when the naming lands after it.
    @MainActor func testAnalyzeAnnotatesTheBookBesideNaming() async throws {
        try await checkAnalyzeBookBesideNaming(.namingLast)
    }

    /// The other way round: the Book's answers land after the naming's, and the names and their levels stay.
    @MainActor func testAnalyzeBookLandingAfterNamingKeepsTheNames() async throws {
        try await checkAnalyzeBookBesideNaming(.bookLast)
    }

    /// One Analyze of two Swift folders and six chapters without headings: a chapter call starts while the naming runs, at most
    /// four calls are with the assistant at once, and the end state holds the naming's names and levels, the Book's summaries
    /// and levels, and the deployment map.
    @MainActor private func checkAnalyzeBookBesideNaming(_ order: XRayAnalyzeFixture.Order) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("xray-analyze-book-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let chapters = try writeAnalyzedProject(under: root)
        let restoreSettings = xrayQuietSettings()
        defer { restoreSettings() }
        let store = ArchitectureStore()
        defer { store.reset() }
        let fixture = XRayAnalyzeFixture(
            order: order,
            namingShown: { store.snapshot?.interpretation?.capabilities.first?.name == "Manage orders" },
            bookShown: { store.snapshot?.view("docs")?.nodes.first { $0.kind == "root" }?.summary == "The whole book." })
        AIAssistantRunner.setTestRunner { request, _, _ in try await fixture.run(request) }
        defer { AIAssistantRunner.setTestRunner(nil) }
        store.open(root: root, db: nil)
        try await xrayWait(1000) { store.snapshot?.view("docs") != nil && !store.isBusy }
        let scanned = store.snapshot?.view("docs")?.nodes.filter { $0.kind == "doc" }.compactMap(\.path) ?? []
        XCTAssertEqual(Set(scanned), Set(chapters))

        store.analyze(root: root, db: nil)
        XCTAssertTrue(store.isBusy)
        try await xrayWait(1500) { !store.isBusy }
        XCTAssertFalse(store.isBusy, "Analyze ends")
        let startedWhileNaming = await fixture.bookStartedWhileNaming
        let peak = await fixture.peak
        XCTAssertTrue(startedWhileNaming, "a chapter call overlaps the functional analysis")
        XCTAssertLessThanOrEqual(peak, 8, "one Analyze has at most eight calls with the assistant at once")

        let snapshot = try XCTUnwrap(store.snapshot)
        checkNamesAndBook(snapshot, chapters: chapters)
        XCTAssertNil(store.error)
    }

    private func writeAnalyzedProject(under root: URL) throws -> [String] {
        for folder in ["App", "Core"] {
            let sources = root.appendingPathComponent("Sources/" + folder, isDirectory: true)
            try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
            try "struct \(folder)Model { var id = 1 }\n".write(to: sources.appendingPathComponent("\(folder)Model.swift"), atomically: true, encoding: .utf8)
        }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("docs", isDirectory: true), withIntermediateDirectories: true)
        let chapters = (1...6).map { "docs/notes-\($0).md" }
        for (index, path) in chapters.enumerated() {
            try "Plain notes, part \(index + 1), with no headings.\n".write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }
        return chapters
    }

    private func checkNamesAndBook(_ snapshot: ArchitectureSnapshot, chapters: [String]) {
        let ratings = snapshot.ratings[ImportanceRater.importance.id] ?? [:]
        let capabilities = snapshot.interpretation?.capabilities ?? []
        XCTAssertEqual(capabilities.map(\.name), ["Manage orders", "Create order"])
        XCTAssertEqual(capabilities.last?.parent, "orders")
        XCTAssertEqual(capabilities.last?.sources.count, 2)
        XCTAssertEqual(ratings["c:behavior:c:create"]?.level, "critical")
        XCTAssertEqual(ratings["c:behavior:c:orders"]?.level, "high")
        let annotated = snapshot.view("docs")?.nodes.filter { $0.kind == "doc" } ?? []
        XCTAssertEqual(annotated.count, chapters.count)
        for chapter in annotated {
            let path = chapter.path ?? ""
            XCTAssertEqual(chapter.summary, "What \(path) says.", "the Book's summary of \(path) stays")
            XCTAssertNotNil(chapter.summarySignature, "\(path) counts as annotated")
            XCTAssertEqual(ratings["p:" + path]?.level, "high", "the Book's level of \(path) stays")
        }
        XCTAssertEqual(snapshot.view("deployment")?.nodes.first { $0.kind == "app" }?.name, "Fixture app", "the deployment map is there")
    }
}

/// Answers the map and naming questions, and keeps which kind of question was asked.
private actor XRayLargeProjectFixture {
    private(set) var asked: [String] = []

    func run(_ request: CLICompletion.Request) throws -> CLICompletion.Result {
        let fields = (request.jsonSchema?["properties"] as? [String: Any]) ?? [:]
        let kind: String, answer: [String: Any]
        if fields["applications"] != nil {
            (kind, answer) = ("inventory", ["applications": [[
                "name": "Shop", "kind": "cli", "tech": "Swift", "summary": "Sells", "folders": ["Sources"],
                "declarations": ["Package.swift"], "evidence": ["path": "Package.swift", "line": 1, "quote": "let package = Package("]]],
                "libraries": [], "services": [], "excluded": []])
        } else if fields["ends"] != nil {
            (kind, answer) = ("boundary", ["ends": []])
        } else if fields["parts"] != nil {
            (kind, answer) = ("names", ["parts": (0..<24).map { ["part": $0, "name": "Named part \($0)"] }])
        } else {
            (kind, answer) = ("other", [:])
        }
        asked.append(kind)
        return try CLICompletion.Result(text: "", structured: answer, inputTokens: 0, outputTokens: 0, costUSD: nil)
    }
}

@MainActor
final class XRayLargeProjectHostTests: XCTestCase {
    /// DEC-003: the size cap holds back the code analysis only.
    func testAProjectAboveTheSizeCapStillGetsItsPartNamesAndApplicationMap() async throws {
        guard Bundle.main.bundleIdentifier == "com.markview.tests.apphost" else {
            XCTFail("The assistant settings may only be changed in the isolated test host")
            return
        }
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("large-project-" + UUID().uuidString, isDirectory: true)
        let root = home.appendingPathComponent("shop", isDirectory: true)
        let sources = root.appendingPathComponent("Sources/Shop", isDirectory: true)
        try fm.createDirectory(at: sources, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        try "// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: \"Shop\", targets: [.executableTarget(name: \"Shop\")])\n"
            .write(to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        // Chains of twenty types that use one another, so the code has parts to name.
        for number in 0..<AutoAnalysisScheduler.maximumSourceFiles {
            let next = number % 20 == 19 ? "" : "let next: T\(number + 1)? = nil; "
            try "struct T\(number) { \(next)func value() -> Int { \(number) } }\n"
                .write(to: sources.appendingPathComponent("T\(number).swift"), atomically: false, encoding: .utf8)
        }
        // The availability probe runs the command-line tool; the questions go to the test runner.
        let tool = home.appendingPathComponent("claude")
        try """
            #!/bin/sh
            [ "$1" = "--version" ] && echo "2.1.0 (Claude Code)" && exit 0
            echo '{"loggedIn": true}'
            """.write(to: tool, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)

        let settings = Settings.standard
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let path = Setting.cliPath(claude.rawValue)
        let oldPath = settings.stored(path), oldBackend = settings.stored(Setting.aiBackend)
        let oldAuto = settings.stored(Setting.autoAnalyze)
        settings.set(tool.path, for: path)
        settings.set(claude.rawValue, for: Setting.aiBackend)
        settings.set(true, for: Setting.autoAnalyze)
        let fixture = XRayLargeProjectFixture()
        AIAssistantRunner.setTestRunner { request, _, _ in try await fixture.run(request) }
        defer {
            AIAssistantRunner.setTestRunner(nil)
            settings.set(oldPath, for: path)
            settings.set(oldBackend, for: Setting.aiBackend)
            settings.set(oldAuto, for: Setting.autoAnalyze)
        }

        let store = ArchitectureStore()
        defer { store.reset() }
        store.startAutomaticCodeAnalysis(root: root, db: nil)
        try await xrayWait(30_000) { !store.isBusy && store.automaticState != .scanning }

        let asked = await fixture.asked
        // The sources and Package.swift.
        XCTAssertEqual(store.automaticState, .tooLarge(files: AutoAnalysisScheduler.maximumSourceFiles + 1), "\(asked)")
        XCTAssertEqual(store.systemMap?.applications.map(\.name), ["Shop"], "\(asked) \(store.error ?? "")")
        XCTAssertFalse(LivingPartNames.load(root).names.isEmpty, "\(asked)")
        XCTAssertFalse(asked.contains("other"), "the code is not analyzed above the cap: \(asked)")
        XCTAssertEqual(asked.first, "names", "names come before the map: \(asked)")
    }
}

/// Answers for two applications; the question about `Worker` waits until the test lets it through.
private actor XRayTwoApplicationsFixture {
    private(set) var asked: [String] = []
    private var held: CheckedContinuation<Void, Never>?
    private var released = false

    func release() {
        released = true
        held?.resume()
        held = nil
    }

    func run(_ request: CLICompletion.Request) async throws -> CLICompletion.Result {
        let fields = (request.jsonSchema?["properties"] as? [String: Any]) ?? [:]
        let kind: String, answer: [String: Any]
        if fields["applications"] != nil {
            let applications = ["Shop", "Worker"].map { name in [
                "name": name, "kind": "cli", "tech": "Swift", "summary": name, "folders": ["Sources/\(name)"],
                "declarations": ["Package.swift"],
                "evidence": ["path": "Package.swift", "line": 1, "quote": "let package = Package("]] as [String: Any] }
            (kind, answer) = ("inventory", ["applications": applications, "libraries": [], "services": [], "excluded": []])
        } else if fields["ends"] != nil {
            let worker = request.prompt.contains("the application \"Worker\"")
            if worker, !released { await withCheckedContinuation { held = $0 } }
            let ends: [[String: Any]] = worker ? [] : [[
                "action": "uses", "medium": "database", "address": "", "target": "Postgres",
                "evidence": ["path": "Sources/Shop/main.swift", "line": 1, "quote": "import PostgresNIO"]]]
            (kind, answer) = (worker ? "worker" : "shop", ["ends": ends])
        } else if request.label == "code-architecture" {
            (kind, answer) = ("code", [:])
        } else {
            (kind, answer) = ("other", [:])
        }
        asked.append(kind)
        return try CLICompletion.Result(text: "", structured: answer, inputTokens: 0, outputTokens: 0, costUSD: nil)
    }
}

@MainActor
final class XRayProgressiveMapHostTests: XCTestCase {
    /// The links of a read application are on screen, and the code is being read, while another application is not done.
    func testLinksAreShownAsReadAndTheCodeIsAnalyzedBesideTheMap() async throws {
        guard Bundle.main.bundleIdentifier == "com.markview.tests.apphost" else {
            XCTFail("The assistant settings may only be changed in the isolated test host")
            return
        }
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("two-applications-" + UUID().uuidString, isDirectory: true)
        let root = home.appendingPathComponent("shop", isDirectory: true)
        defer { try? fm.removeItem(at: home) }
        for (name, code) in [("Shop", "import PostgresNIO\nstruct Cart { func total() -> Int { 1 } }\n"),
                             ("Worker", "struct Job { func run() {} }\n")] {
            let folder = root.appendingPathComponent("Sources/\(name)", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try code.write(to: folder.appendingPathComponent("main.swift"), atomically: true, encoding: .utf8)
        }
        try "let package = Package(name: \"Shop\", targets: [.executableTarget(name: \"Shop\"), .executableTarget(name: \"Worker\")])\n"
            .write(to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        let tool = home.appendingPathComponent("claude")
        try """
            #!/bin/sh
            [ "$1" = "--version" ] && echo "2.1.0 (Claude Code)" && exit 0
            echo '{"loggedIn": true}'
            """.write(to: tool, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)

        let settings = Settings.standard
        let claude = try XCTUnwrap(CLITool(rawValue: "claude"))
        let path = Setting.cliPath(claude.rawValue)
        let oldPath = settings.stored(path), oldBackend = settings.stored(Setting.aiBackend)
        let oldAuto = settings.stored(Setting.autoAnalyze)
        settings.set(tool.path, for: path)
        settings.set(claude.rawValue, for: Setting.aiBackend)
        settings.set(true, for: Setting.autoAnalyze)
        let fixture = XRayTwoApplicationsFixture()
        AIAssistantRunner.setTestRunner { request, _, _ in try await fixture.run(request) }
        let store = ArchitectureStore()
        defer {
            store.reset()
            AIAssistantRunner.setTestRunner(nil)
            settings.set(oldPath, for: path)
            settings.set(oldBackend, for: Setting.aiBackend)
            settings.set(oldAuto, for: Setting.autoAnalyze)
        }

        store.startAutomaticCodeAnalysis(root: root, db: nil)
        do {
            try await xrayWait(30_000) { store.systemMap?.links.isEmpty == false }
            var asked = await fixture.asked
            for _ in 0..<600 where !asked.contains("code") {
                try await Task.sleep(nanoseconds: 50_000_000)
                asked = await fixture.asked
            }
            XCTAssertTrue(asked.contains("code"), "the code is read while the map is: \(asked)")
            XCTAssertFalse(asked.contains("worker"), "\(asked)")
            XCTAssertTrue(store.isBusy)
            let stage = try XCTUnwrap(store.progress?.stages?.first { $0.id == "system" })
            XCTAssertEqual(stage.status, .active)
            XCTAssertEqual(stage.title, "Applications and services · 1 of 2")
        } catch {
            await fixture.release()
            throw error
        }
        await fixture.release()
        try await xrayWait(30_000) { !store.isBusy }
        let asked = await fixture.asked
        XCTAssertTrue(asked.contains("worker"), "\(asked)")
        XCTAssertNil(store.progress)
        XCTAssertEqual(store.systemMap?.applications.map(\.name), ["Shop", "Worker"])
        XCTAssertEqual(ArchitectureStore.storedSystemMap(root)?.complete, true)
    }
}
