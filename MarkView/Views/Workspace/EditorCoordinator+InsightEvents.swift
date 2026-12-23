import SwiftUI

extension EditorView.Coordinator {
    // MARK: - Insight delegate methods (Recursive Insight v2, Task 7)
    //
    // Forward UI events from the v2 insight iframe player to the window's `InsightCoordinator`, which resolves the
    // target `InsightSession` by `sessionId` (or the selected tab) and dispatches the session method
    // (expand / navigateTo / up / save).

    func bridge(_ bridge: WebViewBridge, didReceiveInsightIframeReady sessionId: String, nodeId: String) {
        Task { @MainActor in
            self.parent.insight.didReceiveInsightIframeReady(sessionId: sessionId, nodeId: nodeId)
        }
    }

    func bridge(_ bridge: WebViewBridge, didRequestInsightDeepDive sessionId: String, sectionId: String, topicIndex: Int) {
        Task { @MainActor in
            self.parent.insight.didRequestInsightDeepDive(sessionId: sessionId, sectionId: sectionId, topicIndex: topicIndex)
        }
    }

    func bridge(_ bridge: WebViewBridge, didRequestInsightBreadcrumb sessionId: String, nodeId: String) {
        Task { @MainActor in
            self.parent.insight.didRequestInsightBreadcrumb(sessionId: sessionId, nodeId: nodeId)
        }
    }

    func bridgeRequestInsightSave(_ bridge: WebViewBridge) {
        Task { @MainActor in
            self.parent.insight.didRequestInsightSave()
        }
    }

    func bridgeRequestInsightUp(_ bridge: WebViewBridge) {
        Task { @MainActor in
            self.parent.insight.didRequestInsightUp()
        }
    }

    func bridgeRequestInsightRegenerate(_ bridge: WebViewBridge) {
        Task { @MainActor in
            self.parent.insight.didRequestInsightRegenerate()
        }
    }

    func bridgeRequestInsightCustomDeepDive(_ bridge: WebViewBridge, topic: String) {
        Task { @MainActor in
            self.parent.insight.didRequestInsightCustomDeepDive(topic: topic)
        }
    }

    func bridgeRequestInsightExploreAll(_ bridge: WebViewBridge, depth: Int) {
        Task { @MainActor in
            self.parent.insight.didRequestInsightExploreAll(depth: depth)
        }
    }

    func bridgeRequestInsightRetrySection(_ bridge: WebViewBridge, sectionId: String) {
        Task { @MainActor in
            self.parent.insight.didRequestInsightRetrySection(sectionId: sectionId)
        }
    }
}
