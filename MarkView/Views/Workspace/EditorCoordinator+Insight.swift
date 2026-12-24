import SwiftUI
import WebKit
import Combine

/// Recursive Insight tabs: following the session the page shows and forwarding what it produces.
extension EditorView.Coordinator {
    // MARK: - Insight routing (Recursive Insight v2, Task 7)

    /// Route an `.insight` tab to the bridge using the v2 protocol: subscribe to
    /// `session.$skeleton`, `$currentNodeSections`, `$lastError`, `$statusMessage`
    /// and forward to the corresponding `bridge.*` setters. Idempotent: re-rendering
    /// the same session is a no-op (subscriptions are kept). All sinks capture
    /// `[weak self, weak session, weak webView]` to preserve no-retain-cycle invariant.
    func routeInsight(session: InsightSession, webView: WKWebView) {
        let sessionId = session.id.uuidString
        let skeletonAtEntry = session.skeleton.map { "PRESENT(\($0.sections.count) sections)" } ?? "nil"

        WebViewBridge.logInsightDiag("routeInsight ENTRY sid=\(sessionId.prefix(8)) currentSid=\(self.currentInsightSessionId?.prefix(8) ?? "nil") skeletonAtEntry=\(skeletonAtEntry)")

        // Same session as before — already subscribed and streaming. No-op.
        if currentInsightSessionId == sessionId {
            WebViewBridge.logInsightDiag("routeInsight EARLY-RETURN: same sessionId — subscriptions already wired")
            return
        }

        // Different session (or first .insight after .file) — drop old subs, reset
        // state. The `$skeleton` subscription's first non-nil emission will paint
        // the iframe; if the skeleton is already present it replays on subscribe.
        insightCancellables.removeAll()
        currentInsightSessionId = sessionId
        lastForwardedSectionLength.removeAll()
        // Invalidate file-side dedupe so a subsequent switch back to a .file tab
        // is forced to re-render from scratch (the WebView's content is now insight).
        lastLoadedContent = ""
        currentDocumentBaseURL = nil

        // The coordinator's ordered close (Decision 11 §4, step 1) asks this page to revoke the session's blob URLs
        // BEFORE `await session.cancel()` allows new Combine emissions. The page listens until it is gone; once its web view
        // is gone, closing the tab frees the blobs anyway.
        insightBlobRelease = self.parent.insight.blobReleases.sink { [weak self] in self?.releaseInsightBlobs() }

        followInsightSkeleton(session, webView: webView)
        followInsightSections(session, webView: webView)
        followInsightError(session, webView: webView)
        followInsightStatus(session, webView: webView)
    }

    private func followInsightSkeleton(_ session: InsightSession, webView: WKWebView) {
        let sessionId = session.id.uuidString
        // Skeleton paint. compactMap drops the initial `nil` (T6 init) so the
        // iframe srcdoc is built only when a real skeleton is available. Reset
        // `lastForwardedSectionLength` BEFORE forwarding so the next
        // `$currentNodeSections` emission computes deltas from 0 against the new
        // section ids (skeleton replace = new node = new section keys).
        WebViewBridge.logInsightDiag("routeInsight SUBSCRIBE \\$skeleton sid=\(sessionId.prefix(8))")
        session.$skeleton
            .compactMap { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak session, weak webView] skeleton in
                WebViewBridge.logInsightDiag("\\$skeleton SINK FIRED — self=\(self == nil ? "nil" : "ok") session=\(session == nil ? "nil" : "ok") webView=\(webView == nil ? "nil" : "ok") sections=\(skeleton.sections.count)")
                guard let self = self,
                      let session = session,
                      let webView = webView else {
                    WebViewBridge.logInsightDiag("\\$skeleton SINK aborted by guard")
                    return
                }
                self.lastForwardedSectionLength.removeAll()
                let nodeId = session.currentNode()?.id.uuidString ?? ""
                let crumbs = session.breadcrumbs().map { ($0.id.uuidString, $0.title) }
                WebViewBridge.logInsightDiag("\\$skeleton SINK calling bridge.loadInsightSkeleton sid=\(session.id.uuidString.prefix(8)) nid=\(nodeId.prefix(8)) crumbs=\(crumbs.count)")
                self.bridge.loadInsightSkeleton(
                    skeleton: skeleton,
                    sessionId: session.id.uuidString,
                    nodeId: nodeId,
                    breadcrumbs: crumbs,
                    into: webView
                )
            }
            .store(in: &insightCancellables)
    }

    private func followInsightSections(_ session: InsightSession, webView: WKWebView) {
        // Per-section streaming deltas. dropFirst() because @Published replays the
        // current dict on subscribe — at session-route time it's either empty or
        // already mid-stream; in either case the skeleton subscription drives the
        // initial paint and we only want subsequent appends here.
        //
        // Per-key delta: for each section, compute the suffix not yet forwarded.
        // Shrink-detection (retry path may replace `buffer` with a shorter retry
        // value): if `state.buffer.count < lastLen` reset cursor to 0 and forward
        // the whole new buffer.
        // No dropFirst() — at subscribe time the @Published value may
        // already contain restored sectionStates (snapshot path) whose
        // buffers must be flushed to the iframe immediately. The empty
        // initial dict is filtered inside the sink (loop over empty
        // dict is a no-op anyway).
        session.$currentNodeSections
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak session, weak webView] sections in
                guard let self = self,
                      let session = session,
                      let webView = webView else { return }
                if sections.isEmpty { return }
                let sid = session.id.uuidString
                for (sectionId, state) in sections {
                    self.forwardInsightSection(sectionId, state: state, sessionId: sid, webView: webView)
                }
            }
            .store(in: &insightCancellables)
    }

    /// Sends the page what it does not have yet of one section.
    private func forwardInsightSection(_ sectionId: String, state: SectionState, sessionId sid: String, webView: WKWebView) {
        // FAILED sections with empty buffer → replace skeleton-
        // loaders with an error placeholder + retry button.
        // We use the existing updateInsightSection chunk path
        // so the iframe's flush mechanism picks it up.
        if state.status == .failed && state.buffer.isEmpty {
            showFailedInsightSection(sectionId, sessionId: sid, webView: webView)
            return
        }
        let bufferLen = state.buffer.count
        var lastLen = lastForwardedSectionLength[sectionId, default: 0]
        if bufferLen < lastLen {
            // Shrink: retry replaced the buffer with a shorter value.
            lastLen = 0
        }
        if bufferLen <= lastLen { return }
        let delta = String(state.buffer.dropFirst(lastLen))
        if delta.isEmpty { return }
        lastForwardedSectionLength[sectionId] = bufferLen
        bridge.updateInsightSection(
            sessionId: sid,
            sectionId: sectionId,
            htmlChunk: delta,
            into: webView
        )
    }

    private func showFailedInsightSection(_ sectionId: String, sessionId sid: String, webView: WKWebView) {
        // Only send once per failed section.
        if lastForwardedSectionLength[sectionId, default: 0] >= 1 { return }
        let escapedId = sectionId.replacingOccurrences(of: "\"", with: "&quot;")
        let placeholder = """
        <div style="padding:14px 16px;border-left:4px solid #ef4444;background:#fef2f2;border-radius:4px;font-size:13px;">
            <strong>⚠️ Section failed to generate</strong>
            <p style="margin:6px 0 8px;color:#7f1d1d;">The LLM call for this section failed (likely transient network/TLS error).</p>
            <button data-retry-section="\(escapedId)" style="background:#ef4444;color:#fff;border:none;border-radius:4px;padding:6px 12px;font-size:12px;cursor:pointer;">↻ Retry this section</button>
        </div>
        """
        lastForwardedSectionLength[sectionId] = 1
        bridge.updateInsightSection(
            sessionId: sid,
            sectionId: sectionId,
            htmlChunk: placeholder,
            into: webView
        )
    }

    private func followInsightError(_ session: InsightSession, webView: WKWebView) {
        // Error forwarding. Use the session's lastErrorRetryable flag
        // (Decision 11 §3) — non-retryable errors (noAPIKey, parse failures, 4xx,
        // a response over the size cap) must NOT show a [Retry] affordance in JS.
        session.$lastError
            .compactMap { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak session, weak webView] errorMsg in
                guard let self = self,
                      let session = session,
                      let webView = webView else { return }
                self.bridge.setInsightError(
                    sessionId: session.id.uuidString,
                    message: errorMsg,
                    retryable: session.lastErrorRetryable,
                    into: webView
                )
            }
            .store(in: &insightCancellables)
    }

    private func followInsightStatus(_ session: InsightSession, webView: WKWebView) {
        // Status bar updates. Filter empty strings INSIDE the sink (rather
        // than .dropFirst()) so the very first non-empty status — which is
        // the "Phase 1: analyzing N files…" message published by
        // generateRoot — is always delivered. With .dropFirst() there was
        // a race: if generateRoot ran before this sink subscribed, the
        // current value at subscribe time was the Phase-1 message, and
        // .dropFirst() then swallowed it, leaving the user with NO visible
        // progress until Phase 1 finished (~60 s).
        session.$statusMessage
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak session, weak webView] status in
                guard let self = self,
                      let session = session,
                      let webView = webView else { return }
                if status.isEmpty { return } // skip the @Published empty initial value
                let phase = Self.derivePhaseTag(from: status)
                self.bridge.setInsightStatus(
                    sessionId: session.id.uuidString,
                    message: status,
                    phase: phase,
                    into: webView
                )
            }
            .store(in: &insightCancellables)
    }

    /// Coarse status-phase tag derived from `InsightSession.statusMessage`. The
    /// parent JS uses this for status-bar tinting; loose match is fine because
    /// T6 emits a small set of canonical messages (see InsightSession.swift).
    private static func derivePhaseTag(from message: String) -> String {
        let lower = message.lowercased()
        if lower.contains("phase 1") { return "phase-1" }
        if lower.contains("phase 2") { return "phase-2" }
        if lower.hasPrefix("ready") { return "ready" }
        // Final/restored states — also drop the iframe "Initializing..."
        // banner.
        if lower.contains("complete") || lower.contains("restored from cache") || lower.contains("loaded from cache") {
            return "ready"
        }
        return ""
    }

    /// Revokes the blob URLs the insight iframe made for its vendored libraries (the first step of closing an insight tab).
    private func releaseInsightBlobs() {
        guard let webView else { return }
        bridge.releaseInsightBlobs(into: webView)
    }
}
