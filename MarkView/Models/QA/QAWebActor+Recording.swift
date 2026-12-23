import AppKit
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// End-to-End QA: where an action's target is on the page, captured right before the action is carried out.

extension QAWebActor {
    /// The frame a target is in; no info for the main frame.
    private struct RecordedFrame {
        var info: WKFrameInfo? = nil
        var selector: String? = nil
    }

    private struct RecordedTargetCandidatePayload: Decodable {
        var strategy: String
        var value: String
        var role: String?
        var attribute: String?
        var exact: Bool?
        var matchCount: Int
    }

    private struct RecordedTargetPayload: Decodable {
        var pageURL: String
        var tagName: String
        var fieldName: String
        var isSecretField: Bool
        var isFileInput: Bool
        var candidates: [RecordedTargetCandidatePayload]
    }

    func recordedTarget(for action: QAAction) async -> QARecordedTargetCapture? {
        guard !closed else { return nil }
        let topURL = QASecretGuard.scrubURL(session.webView.url?.absoluteString ?? "").url
        let withoutLocator = QARecordedTargetCapture(pageURL: topURL, locator: nil)
        guard [.click, .fill, .select].contains(action.kind), BrowserAgentExecutor.Frames.validRef(action.ref),
              let frame = await recordedFrame(of: action.ref),
              let payload = await recordedPayload(ref: BrowserAgentExecutor.Frames.localRef(action.ref), in: frame.info) else { return withoutLocator }
        return capture(payload, frame: frame, topURL: topURL)
    }

    /// Nil when the ref names a frame that is not known.
    private func recordedFrame(of ref: String) async -> RecordedFrame? {
        guard ref.hasPrefix("f") else { return RecordedFrame() }
        guard let entry = session.agentFrames.entry(for: ref) else { return nil }
        var frame = RecordedFrame(info: entry.info)
        if entry.chain.count == 1, let hop = entry.chain.first {
            frame.selector = await recordedFrameSelector(for: hop)
        }
        return frame
    }

    private func recordedPayload(ref: String, in frame: WKFrameInfo?) async -> RecordedTargetPayload? {
        do {
            guard let raw = try await session.webView.callAsyncJavaScript(QAWebRecordingScripts.target, arguments: ["ref": ref], in: frame, contentWorld: .page) as? String
            else { return nil }
            return try JSONDecoder().decode(RecordedTargetPayload.self, from: Data(raw.utf8))
        } catch {
            AppLog.app.debug("QA recordedTarget could not be read: \(error.localizedDescription)")
            return nil
        }
    }

    private func capture(_ payload: RecordedTargetPayload, frame: RecordedFrame, topURL: String) -> QARecordedTargetCapture {
        let pageIsOwn = frame.info == nil && !payload.pageURL.isEmpty
        let rawPageURL = pageIsOwn || topURL.isEmpty ? payload.pageURL : topURL
        let candidates = payload.candidates.compactMap { candidate($0, frameSelector: frame.selector) }
        let fieldName = payload.fieldName.trimmingCharacters(in: .whitespacesAndNewlines)
        let tagName = payload.tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        return QARecordedTargetCapture(
            pageURL: QASecretGuard.scrubURL(rawPageURL).url,
            locator: QALocatorSpec.best(from: candidates),
            isSecretField: payload.isSecretField,
            isFileInput: payload.isFileInput,
            fieldName: fieldName.isEmpty ? nil : fieldName,
            tagName: tagName.isEmpty ? nil : tagName
        )
    }

    /// Nil for a candidate that cannot be used: an unknown strategy, no value, or a selector on MarkView's own marks.
    private func candidate(_ item: RecordedTargetCandidatePayload, frameSelector: String?) -> QALocatorCandidate? {
        guard let strategy = QALocatorStrategy(rawValue: item.strategy) else { return nil }
        let trimmed = item.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if strategy == .css && (trimmed.contains("data-mv-ref") || trimmed.contains("data-mv-frame")) {
            return nil
        }
        return QALocatorCandidate(
            strategy: strategy,
            value: item.value,
            role: item.role,
            attribute: item.attribute,
            exact: item.exact ?? true,
            matchCount: max(1, item.matchCount),
            nth: nil,
            frameSelector: frameSelector
        )
    }

    private func recordedFrameSelector(for hop: BrowserAgentExecutor.Frames.Hop) async -> String? {
        let value: Any?
        do {
            value = try await session.webView.callAsyncJavaScript(QAWebRecordingScripts.frameSelector, arguments: ["token": hop.token], in: hop.parent, contentWorld: .page)
        } catch {
            AppLog.app.debug("QA frame selector could not be read: \(error.localizedDescription)")
            return nil
        }
        guard let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("data-mv-frame"),
              !trimmed.contains("data-mv-ref"),
              QASecretGuard.detectLeakedSecrets(in: trimmed).isEmpty else {
            return nil
        }
        return trimmed
    }
}
