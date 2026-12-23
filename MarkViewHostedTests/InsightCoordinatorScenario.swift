import Foundation
import XCTest
@testable import MarkView

/// An analysed folder with a real insight cache and a tree of a root and one child, written by the shipping template.
@MainActor
struct InsightCoordinatorScenario {
    let fm = FileManager.default
    let analysed: URL
    let first: URL, second: URL
    let cache: InsightCache
    let rootId: UUID
    let childId = UUID()
    let rootNode: InsightNode
    let childNode: InsightNode

    /// Fails the test and returns nil when the cache does not open on the analysed folder.
    init?(sandbox: URL) {
        func write(_ text: String, to url: URL) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
        let analysed = sandbox.appendingPathComponent("analysed", isDirectory: true)
        let first = analysed.appendingPathComponent("one.md"), second = analysed.appendingPathComponent("two.md")
        write("# one", to: first)
        write("# two", to: second)
        guard let cache = try? InsightCache(workspaceURL: analysed, sessionId: UUID(), pagePolicy: InsightHTMLTemplate.policyKey) else {
            XCTFail("the cache opens on a real folder with the vendored libraries")
            return nil
        }
        rootId = InsightCache.deterministicRootUUID(forFolderPath: analysed.path)
        rootNode = InsightNode(id: rootId, parentId: nil, level: 0, title: "Analysed", scope: .folderRoot)
        rootNode.skeleton = Self.skeleton(title: "Analysed", topics: ["Auth flow", "Storage"])
        rootNode.children = [childId]
        childNode = InsightNode(id: childId, parentId: rootId, level: 1, title: "Auth flow",
                                scope: .topic(label: "Auth flow", hint: "hint Auth flow", files: [first]))
        childNode.skeleton = Self.skeleton(title: "Auth flow", topics: [])
        self.analysed = analysed
        self.first = first
        self.second = second
        self.cache = cache
    }

    static func skeleton(title: String, topics: [String]) -> InsightSkeleton {
        InsightSkeleton(title: title, suggestedTheme: nil, sections: [
            InsightSection(id: "s1", type: .prose, title: "Overview", scopeHint: nil, metadata: [:],
                           deepDiveTopics: topics.enumerated().map {
                               InsightDeepDiveTopic(id: "t\($0.offset)", label: $0.element, hint: "hint \($0.element)", scopeHint: [])
                           })
        ])
    }

    func check(_ condition: Bool, _ label: String, line: UInt = #line) {
            XCTAssertTrue(condition, label, line: line)
    }

    func waitUntil(_ seconds: Double = 5, _ condition: @MainActor () -> Bool) async -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                if await condition() { return true }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            return await condition()
    }
}
