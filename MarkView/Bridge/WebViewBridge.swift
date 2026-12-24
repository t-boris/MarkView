import Foundation
import WebKit
import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Central bridge for JS-Swift communication.
///
/// The page's messages are declared in `Editor/js/bridge-contract.json` (channel "bridge"). `messages` checks each one against
/// the contract, decodes its payload into one of the `EditorMessage` types and calls the handler registered below, which passes
/// it to the delegate. A message that is not declared, or does not match its declaration, never reaches the delegate.
@MainActor
class WebViewBridge: NSObject {
    weak var delegate: WebViewBridgeDelegate?

    /// The handler of the page's `bridge` message channel (`WKUserContentController.add(_:name:)`).
    let messages: TypedWebBridge

    init(contract: BridgeContract = .bundled) {
        messages = TypedWebBridge(channel: "bridge", contract: contract)
        super.init()
        registerHandlers()
    }

    // MARK: - Message handlers

    private func registerHandlers() {
        registerEditorHandlers()
        registerRequestHandlers()
        registerToolHandlers()
        registerInsightHandlers()
    }

    /// The editor's own life: ready, its text, headings, scrolling, links and the choices it keeps for the window.
    private func registerEditorHandlers() {
        messages.on(EditorMessage.Ready.self) { [weak self] _ in
            guard let self else { return }
            self.delegate?.bridgeEditorReady(self)
        }
        messages.on(EditorMessage.ContentChanged.self) { [weak self] message in
            guard let self else { return }
            self.delegate?.bridge(self, didUpdateContent: message.payload.markdown, documentID: EditorDocumentRouting.documentID(from: message.doc))
        }
        messages.on(EditorMessage.HeadingsUpdated.self) { [weak self] message in
            guard let self else { return }
            let headings = message.payload.headings.map { HeadingItem(id: $0.id, level: $0.level, text: $0.text) }
            self.delegate?.bridge(self, didExtractHeadings: headings)
        }
        messages.on(EditorMessage.ScrollPosition.self) { [weak self] message in
            guard let self else { return }
            self.delegate?.bridge(self, didSelectHeading: message.payload.activeHeadingId)
        }
        messages.on(EditorMessage.LinkClicked.self) { [weak self] message in
            guard let self else { return }
            self.delegate?.bridge(self, didClickLink: message.payload.href)
        }
        // The editor slider's document text size (mirror only); the range is the app's rule, not the contract's.
        messages.on(EditorMessage.EditorFontSize.self) { [weak self] message in
            guard let self, EditorTextSize.range.contains(message.payload.size) else { return }
            self.delegate?.bridge(self, didChangeEditorFontSize: message.payload.size)
        }
        // One of the choices the page keeps for its window (`EditorWindowPrefs`).
        messages.on(EditorMessage.EditorWindowPref.self) { [weak self] message in
            guard let self, EditorWindowPrefs.accepts(key: message.payload.key, value: message.payload.value) else { return }
            self.delegate?.bridge(self, didSetWindowPref: message.payload.key, value: message.payload.value)
        }
    }

    /// What the person asks for from the document: opening, saving, translating, actions on a selection, a graph.
    private func registerRequestHandlers() {
        messages.on(EditorMessage.CanvasOpenFile.self) { [weak self] message in
            guard let self else { return }
            self.delegate?.bridge(self, didRequestCanvasOpenFile: message.payload.path)
        }
        messages.on(EditorMessage.SaveRequested.self) { [weak self] message in
            guard let self else { return }
            self.delegate?.bridgeSaveRequested(self, documentID: EditorDocumentRouting.documentID(from: message.doc))
        }
        messages.on(EditorMessage.TranslateRequested.self) { [weak self] message in
            guard let self else { return }
            self.delegate?.bridge(self, didRequestTranslation: message.payload.markdown, targetLang: message.payload.targetLang)
        }
        messages.on(EditorMessage.SelectionAction.self) { [weak self] message in
            guard let self else { return }
            self.delegate?.bridge(self, didRequestSelectionAction: message.payload.action, text: message.payload.text)
        }
        // Contextual feature actions on the selection; the action name is checked in Swift.
        messages.on(EditorMessage.FeatureAction.self) { [weak self] message in
            guard let self else { return }
            self.delegate?.bridge(self, didRequestFeatureAction: message.payload.action, text: message.payload.text, question: message.payload.question ?? "")
        }
        messages.on(EditorMessage.RefreshRequested.self) { [weak self] _ in
            guard let self else { return }
            self.delegate?.bridgeRefreshRequested(self)
        }
        messages.on(EditorMessage.GenerateGraph.self) { [weak self] message in
            guard let self else { return }
            let type = message.payload.type ?? "architecture"
            if type == "edit" {
                self.delegate?.bridge(self, didRequestGraph: "edit", prompt: message.payload.editInstruction ?? "", content: message.payload.currentMermaid ?? "")
            } else {
                self.delegate?.bridge(self, didRequestGraph: type, prompt: "", content: "")
            }
        }
    }

    /// The sub-protocols of the code viewer, X-Ray and the research map, and the page's own errors.
    private func registerToolHandlers() {
        // The sub-protocols: the contract fixes the action, the delegate's owner reads the rest of the fields by action.
        messages.on(EditorMessage.CodeAction.self) { [weak self] message in
            guard let self else { return }
            self.delegate?.bridge(self, didReceiveCodeAction: message.payload.action, payload: message.rawDictionary)
        }
        messages.on(EditorMessage.ArchitectureAction.self) { [weak self] message in
            guard let self else { return }
            self.delegate?.bridge(self, didReceiveArchitectureAction: message.payload.action, payload: message.rawDictionary)
        }
        messages.on(EditorMessage.ResearchMapAction.self) { [weak self] message in
            guard let self else { return }
            self.delegate?.bridge(self, didReceiveResearchMapAction: message.payload.action, payload: message.rawDictionary,
                                  documentID: EditorDocumentRouting.documentID(from: message.doc))
        }
        // Diagnostic-only: a JS-side window.onerror / unhandledrejection, routed to the diag log.
        messages.on(EditorMessage.JSError.self) { message in
            Self.logPageError(message.payload)
        }
    }

    private func registerInsightHandlers() {
        // The Recursive Insight messages. Their schema is checked by the contract (non-empty ids, the UUID shape, the depth bounds);
        // higher-level validation (skeleton membership, manifest membership) lives in WorkspaceManager.
        messages.on(EditorMessage.InsightIframeReady.self) { [weak self] message in
            guard let self else { return }
            self.delegate?.bridge(self, didReceiveInsightIframeReady: message.payload.sessionId, nodeId: message.payload.nodeId)
        }
        messages.on(EditorMessage.InsightDeepDiveClicked.self) { [weak self] message in
            guard let self else { return }
            self.delegate?.bridge(self, didRequestInsightDeepDive: message.payload.sessionId, sectionId: message.payload.sectionId, topicIndex: message.payload.topicIndex)
        }
        messages.on(EditorMessage.InsightBreadcrumbClicked.self) { [weak self] message in
            guard let self else { return }
            self.delegate?.bridge(self, didRequestInsightBreadcrumb: message.payload.sessionId, nodeId: message.payload.nodeId)
        }
        messages.on(EditorMessage.InsightRequestSave.self) { [weak self] _ in
            guard let self else { return }
            self.delegate?.bridgeRequestInsightSave(self)
        }
        messages.on(EditorMessage.InsightRequestUp.self) { [weak self] _ in
            guard let self else { return }
            self.delegate?.bridgeRequestInsightUp(self)
        }
        messages.on(EditorMessage.InsightRequestRegenerate.self) { [weak self] _ in
            guard let self else { return }
            self.delegate?.bridgeRequestInsightRegenerate(self)
        }
        messages.on(EditorMessage.InsightRequestCustomDeepDive.self) { [weak self] message in
            guard let self else { return }
            self.delegate?.bridgeRequestInsightCustomDeepDive(self, topic: message.payload.topic)
        }
        messages.on(EditorMessage.InsightRequestExploreAll.self) { [weak self] message in
            guard let self else { return }
            self.delegate?.bridgeRequestInsightExploreAll(self, depth: message.payload.depth ?? 1)
        }
        messages.on(EditorMessage.InsightRequestRetrySection.self) { [weak self] message in
            guard let self else { return }
            self.delegate?.bridgeRequestInsightRetrySection(self, sectionId: message.payload.sectionId)
        }
    }

    private static func logPageError(_ error: EditorMessage.JSError) {
        let place = "\(error.source ?? "?"):\(error.lineno.map { Int($0) } ?? -1):\(error.colno.map { Int($0) } ?? -1)"
        logInsightDiag("JS \(error.where ?? "?"): \(error.message ?? "?") at \(place)\n  stack: \((error.stack ?? "").prefix(800))")
    }
}

// MARK: - Bridge Delegate Protocol

@MainActor
protocol WebViewBridgeDelegate: AnyObject {
    func bridge(_ bridge: WebViewBridge, didUpdateContent content: String, documentID: UUID?)
    func bridge(_ bridge: WebViewBridge, didExtractHeadings headings: [HeadingItem])
    func bridge(_ bridge: WebViewBridge, didSelectHeading headingId: String)
    func bridge(_ bridge: WebViewBridge, didClickLink href: String)
    func bridgeEditorReady(_ bridge: WebViewBridge)
    /// The document text size the page's slider shows, for the document text this window hosts natively.
    func bridge(_ bridge: WebViewBridge, didChangeEditorFontSize size: Double)
    /// A choice the page keeps for its own window (`EditorWindowPrefs.keys`).
    func bridge(_ bridge: WebViewBridge, didSetWindowPref key: String, value: String)
    func bridgeSaveRequested(_ bridge: WebViewBridge, documentID: UUID?)
    func bridge(_ bridge: WebViewBridge, didRequestTranslation markdown: String, targetLang: String)
    func bridge(_ bridge: WebViewBridge, didRequestSelectionAction action: String, text: String)
    func bridge(_ bridge: WebViewBridge, didRequestFeatureAction action: String, text: String, question: String)
    func bridgeRefreshRequested(_ bridge: WebViewBridge)
    func bridge(_ bridge: WebViewBridge, didRequestGraph type: String, prompt: String, content: String)
    func bridge(_ bridge: WebViewBridge, didRequestCanvasOpenFile path: String)
    func bridge(_ bridge: WebViewBridge, didReceiveArchitectureAction action: String, payload: [String: Any])
    func bridge(_ bridge: WebViewBridge, didReceiveCodeAction action: String, payload: [String: Any])
    func bridge(_ bridge: WebViewBridge, didReceiveResearchMapAction action: String, payload: [String: Any], documentID: UUID?)

    // MARK: Insight messages (Recursive Insight v2, Task 7)
    //
    // V2 protocol: JS→Swift messages only the top frame may send (`mainFrameOnly` in the contract).
    // The contract validates the payload schema (presence, non-empty strings, Int bounds, UUID
    // shape); higher-level validation (skeleton membership, manifest membership) lives in
    // WorkspaceManager (T8).
    func bridge(_ bridge: WebViewBridge, didReceiveInsightIframeReady sessionId: String, nodeId: String)
    func bridge(_ bridge: WebViewBridge, didRequestInsightDeepDive sessionId: String, sectionId: String, topicIndex: Int)
    func bridge(_ bridge: WebViewBridge, didRequestInsightBreadcrumb sessionId: String, nodeId: String)
    func bridgeRequestInsightSave(_ bridge: WebViewBridge)
    func bridgeRequestInsightUp(_ bridge: WebViewBridge)
    func bridgeRequestInsightRegenerate(_ bridge: WebViewBridge)
    func bridgeRequestInsightCustomDeepDive(_ bridge: WebViewBridge, topic: String)
    func bridgeRequestInsightExploreAll(_ bridge: WebViewBridge, depth: Int)
    func bridgeRequestInsightRetrySection(_ bridge: WebViewBridge, sectionId: String)
}
