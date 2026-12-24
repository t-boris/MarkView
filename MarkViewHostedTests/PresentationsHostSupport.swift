import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// A scripted assistant for the Presentations tool: it records every request, answers a deck by the request's subject, and can be
/// told to hold an answer back or to fail.
final class PresentationAssistantScript: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [CLICompletion.Request] = []
    private var held: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var holding: Set<String> = []
    private var failing: Set<String> = []
    private var overviews: [String] = []
    private var cancelled = 0

    /// The subject a request is about: "overview", or the topic it names.
    static func subject(of prompt: String) -> String {
        guard let start = prompt.range(of: "Write a deck about the topic \""),
              let end = prompt[start.upperBound...].firstIndex(of: "\"") else { return "overview" }
        return String(prompt[start.upperBound..<end])
    }

    var seen: [CLICompletion.Request] { lock.withLock { requests } }
    var cancellations: Int { lock.withLock { cancelled } }
    func count(of subject: String) -> Int { seen.filter { Self.subject(of: $0.prompt) == subject }.count }

    /// The next answers about `subject` wait until `release(subject)`.
    func hold(_ subject: String) { lock.withLock { _ = holding.insert(subject) } }

    func release(_ subject: String) {
        let waiting = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            holding.remove(subject)
            return held.removeValue(forKey: subject) ?? []
        }
        waiting.forEach { $0.resume() }
    }

    func fail(_ subject: String, _ on: Bool = true) { lock.withLock { if on { failing.insert(subject) } else { failing.remove(subject) } } }

    /// The overview answers to give, first to last; the last one repeats.
    func scriptOverviews(_ answers: [String]) { lock.withLock { overviews = answers } }

    var runner: PresentationGenerator.Runner {
        { [self] request, _, _ in
            let subject = Self.subject(of: request.prompt)
            lock.withLock { requests.append(request) }
            if lock.withLock({ holding.contains(subject) }) {
                await withTaskCancellationHandler {
                    await withCheckedContinuation { continuation in
                        let resumeNow = lock.withLock { () -> Bool in
                            guard holding.contains(subject) else { return true }
                            held[subject, default: []].append(continuation)
                            return false
                        }
                        if resumeNow { continuation.resume() }
                    }
                } onCancel: {
                    self.release(subject)
                }
            }
            if Task.isCancelled {
                lock.withLock { cancelled += 1 }
                throw CancellationError()
            }
            if lock.withLock({ failing.contains(subject) }) { throw CLICompletion.Failure.failed(request.tool, "the stub was told to fail") }
            let text = subject == "overview" ? nextOverview() : Self.topicDeck(subject)
            return try CLICompletion.Result(text: text, structured: nil, inputTokens: 0, outputTokens: 0, costUSD: nil)
        }
    }

    private func nextOverview() -> String {
        lock.withLock { overviews.count > 1 ? overviews.removeFirst() : (overviews.first ?? Self.overview) }
    }

    static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    static func slide(_ title: String, _ text: String, topics: [String] = [], visual: [String: Any]? = nil) -> [String: Any] {
        ["kicker": "Scenario", "title": title, "paragraphs": [text], "topics": topics,
         "visual": visual ?? ["kind": "diagram", "markup": "<svg viewBox=\"0 0 320 220\"><rect width=\"40\" height=\"20\"/></svg>", "caption": "How it fits"]]
    }

    /// Four slides: Workspace on slide 1, Search on slides 3 and 4, a project image and a picture the request never offered.
    static let overview = json(["title": "Project overview", "sources": ["README.md"], "slides": [
        slide("Purpose", "The shop turns a folder into a Workspace.", topics: ["Workspace"],
              visual: ["kind": "illustration", "prompt": "A friendly bike shop", "caption": "The shop"]),
        slide("Start", "Open the folder.", visual: ["kind": "image", "path": "docs/shot.png", "caption": "The window"]),
        slide("Find", "A teammate runs Search for a term.", topics: ["Search"],
              visual: ["kind": "image", "path": "private/secret.png", "caption": "Hidden"]),
        slide("Read", "The document found through search names the code.")
    ]])

    /// The overview after a regeneration: Search moved to slides 2 and 5, Workspace is gone.
    static let overviewAgain = json(["title": "Project overview", "sources": ["README.md"], "slides": [
        slide("Purpose", "The shop is a place for bikes."),
        slide("Find", "The teammate types a term into Search.", topics: ["Search"]),
        slide("Open", "Open a document."),
        slide("Follow", "Follow a link to the code."),
        slide("Again", "Run Search again from the document.")
    ]])

    static func topicDeck(_ topic: String) -> String {
        let nested = topic == "Search" ? "Indexing" : (topic == "Workspace" ? "Tabs" : "Details")
        return json(["title": topic, "sources": ["docs/guide.md"], "slides": [
            slide("What \(topic) is", "\(topic) in one paragraph."),
            slide("How it works", "It relies on \(nested).", topics: [nested]),
            slide("Where it connects", "It serves the rest of the project.")
        ]])
    }
}

/// A small project in a temporary folder under version control, with files a presentation must never read.
struct PresentationFixture {
    let root: URL

    static let publicMarkers = ["PUBLIC-README", "PUBLIC-GUIDE", "PUBLIC-CODE"]
    static let secretMarkers = ["SECRET-ENV", "SECRET-CREDENTIALS", "SECRET-IGNORED", "SECRET-KEYFILE"]
    /// The smallest PNG: one transparent pixel.
    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==") ?? Data()

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("presentations-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try write("README.md", "# Bike shop\nA shop for bikes. PUBLIC-README\n")
        try write("docs/guide.md", "Search finds a bike by name. PUBLIC-GUIDE\n")
        try write("src/cart.swift", "func addToCart() {} // PUBLIC-CODE\n")
        try write(".env", "STRIPE_KEY=SECRET-ENV\n")
        try write("config/credentials.json", "{\"token\": \"SECRET-CREDENTIALS\"}\n")
        try write("deploy/server.pem", "SECRET-KEYFILE\n")
        try write("private/notes.md", "SECRET-IGNORED\n")
        try write(".gitignore", "private/\n")
        try AtomicFile.write(Self.png, to: root.appendingPathComponent("docs/shot.png"))
        try AtomicFile.write(Self.png, to: root.appendingPathComponent("private/secret.png"))
        try git(["init", "-q"])
        try git(["add", "-A"])
        try git(["-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "-q", "-m", "Fixture"])
    }

    func write(_ path: String, _ text: String) throws {
        try AtomicFile.write(text, to: root.appendingPathComponent(path))
    }

    @discardableResult
    func git(_ arguments: [String]) throws -> String {
        let result = Subprocess.runBlocking(SubprocessSpec(executable: "git", arguments: ["-C", root.path] + arguments, timeout: 30))
        guard result.succeeded else { throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: result.stderr]) }
        return result.stdout
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

/// One window's Presentations tool over a fixture, with a scripted assistant and a scripted image service.
@MainActor
final class PresentationScenario {
    /// What the image service does.
    enum Pictures {
        case drawn, notConfigured, failing
    }

    let fixture: PresentationFixture
    let script = PresentationAssistantScript()
    let project: StubProject
    private(set) var host: PresentationsHost
    private let pictures: Pictures

    init(pictures: Pictures = .notConfigured) throws {
        fixture = try PresentationFixture()
        project = StubProject(root: fixture.root)
        self.pictures = pictures
        host = Self.makeHost(project: project, script: script, pictures: pictures)
        host.prepare(fixture.root)
    }

    /// A host as a newly opened window would have.
    private static func makeHost(project: StubProject, script: PresentationAssistantScript, pictures: Pictures) -> PresentationsHost {
        let illustrator: @Sendable () async -> PresentationIllustrator.Illustrate? = {
            switch pictures {
            case .notConfigured: return nil
            case .drawn: return { _ in PresentationFixture.png }
            case .failing: return { _ in throw PresentationIllustrator.Failure.refused(500) }
            }
        }
        return PresentationsHost(project: project, generator: PresentationGenerator(runner: script.runner, illustrator: illustrator))
    }

    /// Closes the tool and opens it again, as closing and reopening the project does.
    func reopen() async {
        await host.settle()
        host.close()
        host = Self.makeHost(project: project, script: script, pictures: pictures)
        host.prepare(fixture.root)
    }

    func wait(_ seconds: TimeInterval = 10, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > deadline { return false }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return true
    }

    /// Creates a presentation and waits until its overview is on screen.
    func create() async throws -> Presentation {
        host.createPresentation()
        _ = await wait { if case .reader = self.host.screen { return true } else { return false } }
        await host.settle()
        return try XCTUnwrap(host.open, "the overview was not generated: \(host.problem ?? "no problem reported")")
    }

    /// What a presentation holds, without the moments it was made at (a saved date keeps whole seconds only).
    static func content(_ presentation: Presentation?) -> [String] {
        (presentation?.decks ?? []).map { deck in
            "\(deck.id) \(deck.topic ?? "-") \(deck.title) \(deck.slides) \(deck.sources) \(deck.mentions)"
        } + [presentation?.id ?? "", presentation?.name ?? "", presentation?.overviewID ?? ""]
    }

    var position: ReaderStep? { host.open.flatMap { host.path(of: $0).last } }

    func savedFile(_ id: String) -> URL {
        fixture.root.appendingPathComponent(".dde/presentations/\(id)/presentation.json")
    }
}
