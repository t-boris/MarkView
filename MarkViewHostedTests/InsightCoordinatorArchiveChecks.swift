import Foundation
import XCTest
@testable import MarkView

/// The archive on a real cache: pages built by the shipping template, rewritten for a standalone browser.
extension InsightCoordinatorScenario {
    func checkArchiveFileNames() {
            print("\n-- archive file names")
            check(InsightArchiveExport.sanitizeFilename("My docs/2026 (draft)") == "My_docs_2026_draft", "a folder name keeps strict ASCII letters, digits and underscores")
            check(InsightArchiveExport.sanitizeFilename("Мои заметки") == "insight", "a name with no ASCII letters falls back to `insight`")
            check(InsightArchiveExport.sanitizeFilename("__a__b__") == "a_b", "runs of underscores collapse and the ends are trimmed")
            let name = InsightArchiveExport.defaultFilename(folderName: "notes", date: Date(timeIntervalSince1970: 1_800_000_000))
            check(name.hasPrefix("notes_insight_") && name.hasSuffix("Z.zip") && !name.contains(":"), "the default archive name carries a colon-free ISO timestamp (\(name))")
    }

    func standaloneArchiveIsRewritten() async -> String {
        print("\n-- standalone archive")
            let nodes = [rootId: rootNode, childId: childNode]
            let map = InsightArchiveExport.childMap(nodes: nodes)
            check(map[rootId]?["s1"]?[0] == childId && map[rootId]?["s1"]?[1] == nil && map[childId] == nil,
                  "the deep dive whose topic label is a child's title maps to that child; the other topic maps to none")

        writePages(nodes)
            let liveRootBefore = (try? cache.readNode(nodeId: rootId)) ?? ""
            check(liveRootBefore.contains("<button class=\"deep-dive\"") && liveRootBefore.contains("\"../_assets/"),
                  "the shipping template emits deep-dive buttons and `../_assets/` library references")
        await checkStandaloneCopy(childMap: map, liveRootBefore: liveRootBefore)
        return liveRootBefore
    }

    private func writePages(_ nodes: [UUID: InsightNode]) {
            for (id, node) in nodes {
                var crumbs: [(nodeId: String, title: String)] = []
                var cursor: InsightNode? = node
                while let current = cursor {
                    crumbs.insert((current.id.uuidString, current.title), at: 0)
                    cursor = current.parentId.flatMap { nodes[$0] }
                }
                let html = InsightHTMLTemplate.html(skeleton: node.skeleton!, sectionStates: [:], breadcrumbs: crumbs, cache: cache)
                try? cache.writeNode(nodeId: id, html: html)
            }
    }

    private func checkStandaloneCopy(childMap map: [UUID: [String: [Int: UUID]]], liveRootBefore: String) async {
            do {
                let staging = try await cache.archiveStagingDirectory()
                let exportRoot = try InsightArchiveExport.makeStagingCopy(from: staging)
                defer { try? fm.removeItem(at: exportRoot) }
                check(exportRoot != staging && fm.fileExists(atPath: exportRoot.appendingPathComponent("nodes").path)
                      && fm.fileExists(atPath: exportRoot.appendingPathComponent("_assets").path),
                      "the staging copy is a new folder holding nodes/ and _assets/ at its root")
                try InsightArchiveExport.rewriteForStandalone(exportRoot: exportRoot, rootNodeId: rootId, nodeChildMap: map)
                let index = (try? String(contentsOf: exportRoot.appendingPathComponent("index.html"), encoding: .utf8)) ?? ""
                check(!index.isEmpty && !index.contains("\"../_assets/") && index.contains("\"_assets/"),
                      "the root page is promoted to index.html with its library references one level shallower")
                check(index.contains("<a class=\"deep-dive\" href=\"nodes/\(childId.uuidString).html\""),
                      "a deep dive that has a child page becomes a link to nodes/<child>.html")
                check(index.contains("<button class=\"deep-dive\" data-section-id=\"s1\" data-topic-index=\"1\""),
                      "a deep dive without a child stays an inert button")
                let childPage = (try? String(contentsOf: exportRoot.appendingPathComponent("nodes/\(childId.uuidString).html"), encoding: .utf8)) ?? ""
                check(childPage.contains("<a class=\"crumb\" href=\"../index.html\">") && !childPage.contains("href=\"#"),
                      "a node page's breadcrumb to the root points at ../index.html, and no `#` breadcrumb is left")
                let rootPage = (try? String(contentsOf: exportRoot.appendingPathComponent("nodes/\(rootId.uuidString).html"), encoding: .utf8)) ?? ""
                check(rootPage.contains("<a class=\"deep-dive\" href=\"\(childId.uuidString).html\""),
                      "the root's copy under nodes/ links its child as a sibling")
                let liveRootAfter = (try? cache.readNode(nodeId: rootId)) ?? ""
                check(liveRootAfter == liveRootBefore, "rewriting the copy leaves the live cache untouched")
            } catch {
                check(false, "the archive staging and rewrite run without error: \(error)")
            }
    }
}
