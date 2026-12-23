import Foundation
import XCTest
@testable import MarkView

/// The session restored from the cache, and FU-25: pages are served only under the policy the manifest names.
extension InsightCoordinatorScenario {
    func savedSession() async -> InsightSession {
        print("\n-- coordinator")
            rootNode.sectionStates = ["s1": SectionState(buffer: "<p>root</p>", status: .ready)]
            childNode.sectionStates = ["s1": SectionState(buffer: "<p>auth</p>", status: .ready)]
            rootNode.status = .ready
            childNode.status = .ready
            let snapshot = InsightTreeSnapshot(rootId: rootId, folderPath: analysed.path, nodes: [rootNode, childNode])
            check(InsightTreeSnapshot.decode(try! snapshot.encoded())?.rootId == rootId, "a saved tree reads back")
            check(InsightTreeSnapshot.decode(Data("{ \"rootId\": ".utf8)) == nil, "a saved tree that cannot be read is a miss (logged), not a crash")
            try? cache.writeSnapshotData(try! snapshot.encoded())

            let session = InsightSession(folderURL: analysed, mdFiles: [first, second], graphRAG: nil, cache: cache)
            await session.generateRoot()
            check(session.nodes.count == 2 && session.currentNodeId == rootId && session.skeletonReady,
                  "the session restores the root and its child from the cache snapshot")
        return session
    }

    func pagesAreServedOnlyUnderThePolicy(_ liveRootBefore: String) async {
        print("\n-- page policy")
        let policy = InsightHTMLTemplate.policyKey
        currentPolicyKeepsThePages(policy, liveRootBefore: liveRootBefore)
        guard let reopened = reopenOverAnOlderPage(policy, liveRootBefore: liveRootBefore) else { return }
        await restoringRewritesEveryPage(from: reopened)
        aPolicyChangeDropsThePagesAgain()
    }

    private func currentPolicyKeepsThePages(_ policy: String, liveRootBefore: String) {
            let manifest = InsightManifest(sessionId: UUID(), folderName: "analysed", createdAt: Date(), nodes: [], pagePolicy: policy)
            try? cache.updateManifest(manifest)
            let sameCache = try? InsightCache(workspaceURL: analysed, sessionId: UUID(), pagePolicy: policy)
            check(sameCache?.droppedStalePages == false && (try? sameCache?.readNode(nodeId: rootId)) == liveRootBefore,
                  "a cache whose manifest names the policy in force keeps its pages")
    }

    private func reopenOverAnOlderPage(_ policy: String, liveRootBefore: String) -> InsightCache? {
        // A page an older version wrote: its policy allowed every inline script.
        let olderPage = liveRootBefore.replacingOccurrences(of: "script-src 'self' \(InsightHTMLTemplate.bootstrapHash)", with: "script-src 'self' 'unsafe-inline'")
        check(olderPage != liveRootBefore && olderPage.contains("script-src 'self' 'unsafe-inline'"), "the older page of the scenario allows every inline script")
        try? cache.writeNode(nodeId: rootId, html: olderPage)
        try? cache.updateManifest(InsightManifest(sessionId: UUID(), folderName: "analysed", createdAt: Date(), nodes: []))   // no policy recorded: as before FU-25
        guard let reopened = try? InsightCache(workspaceURL: analysed, sessionId: UUID(), pagePolicy: policy) else {
            check(false, "the cache opens again")
            return nil
        }
        check(reopened.droppedStalePages && (try? reopened.readNode(nodeId: rootId)) == nil,
              "a cache written before the policy had a key loses its pages when it is opened, so the older page is not served")
        check(reopened.readSnapshotData() != nil && reopened.vendoredLibURL(matching: "mermaid", extension: "js") != nil,
              "the saved tree and the bundled libraries stay")
        check((try? reopened.loadManifest())?.pagePolicy == policy, "the manifest names the policy now")
        let again = try? InsightCache(workspaceURL: analysed, sessionId: UUID(), pagePolicy: policy)
        check(again?.droppedStalePages == false, "opening it a second time drops nothing")
        return reopened
    }

    private func restoringRewritesEveryPage(from reopened: InsightCache) async {
            let restored = InsightSession(folderURL: analysed, mdFiles: [first, second], graphRAG: nil, cache: reopened)
            await restored.generateRoot()
            let rewritten = (try? reopened.readNode(nodeId: rootId)) ?? ""
            let rewrittenScriptSources = rewritten.components(separatedBy: "script-src ").dropFirst().first?.components(separatedBy: ";").first ?? ""
            check(restored.nodes.count == 2 && rewrittenScriptSources == "'self' \(InsightHTMLTemplate.bootstrapHash)"
                  && (try? reopened.readNode(nodeId: childId)) != nil && rewritten.contains("<p>root</p>"),
                  "restoring the saved tree writes the pages of every node again, from that tree, under the policy in force")
    }

    private func aPolicyChangeDropsThePagesAgain() {
            let moved = try? InsightCache(workspaceURL: analysed, sessionId: UUID(), pagePolicy: "another-policy")
            check(moved?.droppedStalePages == true && (try? moved?.readNode(nodeId: rootId)) == nil && (try? moved?.loadManifest())?.pagePolicy == "another-policy",
                  "a change of the policy drops the pages again")
    }
}
