import Foundation
import MarkViewCore
@testable import MarkView

/// The assistant of the explore-all tests. A node's skeleton (`insight-skeleton`; the prompt's "Topic / scope:" line names the
/// node) has two sections titled after the node and, in the first, two deep-dive topics: `A` has `A.1` and `A.2`. A section
/// (`insight-section`; the prompt's "Section title:" line names its node) streams one fragment. A skeleton waits until three nodes
/// are in flight, or half a second, so a walk that can run that many side by side does. A node is in flight from the start of its
/// skeleton to the end of its last section. With `holdingSections`, the second section of every node but the first one to ask
/// for it waits until it is cancelled, so the walk can be stopped while nodes are half written.
actor InsightExploreFixture {
    let holdingSections: Bool
    private var clock = 0
    private var inFlight = 0
    private var sectionsLeft: [String: Int] = [:]
    private(set) var peak = 0
    private(set) var calls = 0
    private(set) var skeletonCalls: [String: Int] = [:]
    private(set) var skeletonStarted: [String: Int] = [:]
    private(set) var skeletonEnded: [String: Int] = [:]
    private(set) var sectionsStarted: [String: [Int]] = [:]
    /// The node whose second section answers while the others wait (`holdingSections`), and how many wait.
    private(set) var released: String?
    private(set) var held = 0

    init(holdingSections: Bool = false) {
        self.holdingSections = holdingSections
    }

    func run(_ request: CLICompletion.Request, onDelta: (@Sendable (String) -> Void)?) async throws -> CLICompletion.Result {
        calls += 1
        if request.label == "insight-skeleton" {
            return try await skeleton(of: Self.line("Topic / scope: ", in: request.prompt))
        }
        return try await section(Self.line("Section title: ", in: request.prompt), onDelta: onDelta)
    }

    private static func line(_ prefix: String, in prompt: String) -> String {
        let found = prompt.split(separator: "\n").first { $0.hasPrefix(prefix) }
        return found.map { String($0.dropFirst(prefix.count)) } ?? ""
    }

    private func tick() -> Int {
        clock += 1
        return clock
    }

    private func skeleton(of node: String) async throws -> CLICompletion.Result {
        skeletonCalls[node, default: 0] += 1
        skeletonStarted[node] = tick()
        inFlight += 1
        peak = max(peak, inFlight)
        sectionsLeft[node] = 2
        let deadline = Date().addingTimeInterval(0.5)
        do {
            while inFlight < 3 && Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        } catch {
            inFlight -= 1
            throw error
        }
        skeletonEnded[node] = tick()
        let topics: [[String: Any]] = ["1", "2"].map { index -> [String: Any] in
            ["id": "t\(index)", "label": "\(node).\(index)", "hint": "hint \(node).\(index)", "scopeHint": [String]()]
        }
        let first: [String: Any] = ["id": "s1", "type": "prose", "title": "\(node) · 1", "metadata": [String: Any](), "deepDiveTopics": topics]
        let second: [String: Any] = ["id": "s2", "type": "prose", "title": "\(node) · 2", "metadata": [String: Any]()]
        let skeleton: [String: Any] = ["title": node, "sections": [first, second]]
        return try CLICompletion.Result(text: "", structured: skeleton, inputTokens: 0, outputTokens: 0, costUSD: nil)
    }

    private func section(_ title: String, onDelta: (@Sendable (String) -> Void)?) async throws -> CLICompletion.Result {
        let node = title.components(separatedBy: " · ").first ?? title
        sectionsStarted[node, default: []].append(tick())
        defer {
            sectionsLeft[node, default: 0] -= 1
            if sectionsLeft[node] == 0 { inFlight -= 1 }
        }
        var wait: UInt64 = 20_000_000
        if holdingSections && title.hasSuffix(" · 2") {
            if released == nil { released = node }
            if released == node {
                // Long enough for the first sections of the others to land before this node's tree is saved.
                wait = 200_000_000
            } else {
                wait = 60_000_000_000
                held += 1
            }
        }
        try await Task.sleep(nanoseconds: wait)
        let html = "<p>Body of \(title)</p>"
        onDelta?(html)
        return try CLICompletion.Result(text: html, structured: nil, inputTokens: 0, outputTokens: 0, costUSD: nil)
    }
}

/// A session restored on a root page whose deep-dive topics are A to E, with A twice, over a real GraphRAG and a temporary
/// database, so a walk runs the app's own prompts and parsing against the fixture assistant.
@MainActor
func exploreAllSession(in sandbox: URL) async throws -> (session: InsightSession, cache: InsightCache, rootId: UUID) {
    try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
    let files = [sandbox.appendingPathComponent("one.md"), sandbox.appendingPathComponent("two.md")]
    for file in files { try "# \(file.lastPathComponent)\n".write(to: file, atomically: true, encoding: .utf8) }
    let database = try await SemanticDatabase.open(workspacePath: sandbox)
    let cache = try InsightCache(workspaceURL: sandbox, sessionId: UUID(), pagePolicy: InsightHTMLTemplate.policyKey)

    func topics(_ labels: [String]) -> [InsightDeepDiveTopic] {
        labels.enumerated().map { InsightDeepDiveTopic(id: "t\($0.offset)", label: $0.element, hint: "hint \($0.element)", scopeHint: []) }
    }
    let rootId = InsightCache.deterministicRootUUID(forFolderPath: sandbox.path)
    let root = InsightNode(id: rootId, parentId: nil, level: 0, title: "Root", scope: .folderRoot)
    root.skeleton = InsightSkeleton(title: "Root", suggestedTheme: nil, sections: [
        InsightSection(id: "s1", type: .prose, title: "Overview", scopeHint: nil, metadata: [:], deepDiveTopics: topics(["A", "B", "C"])),
        InsightSection(id: "s2", type: .prose, title: "More", scopeHint: nil, metadata: [:], deepDiveTopics: topics(["D", "E", "A"])),
    ])
    root.sectionStates = ["s1": SectionState(buffer: "<p>root</p>", status: .ready), "s2": SectionState(buffer: "<p>more</p>", status: .ready)]
    root.status = .ready
    try cache.writeSnapshotData(try InsightTreeSnapshot(rootId: rootId, folderPath: sandbox.path, nodes: [root]).encoded())

    let session = InsightSession(folderURL: sandbox, mdFiles: files, graphRAG: GraphRAG(db: database), cache: cache)
    await session.generateRoot()
    return (session, cache, rootId)
}
