import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the app tells the page: the Swift-to-JavaScript half of the bridge.
extension WebViewBridge {
    // MARK: - Commands to JavaScript
    //
    // Every command is a `JS.call` of a page function with JSON-encoded arguments (AR-04): no value is ever spliced into script text.

    /// Names the tab whose document the page shows next; the page names it in every message (`sendToSwift`). It runs in the same
    /// script as the load so no message can pair the new id with the old document. An empty id means the page shows no tab's
    /// document. `mvSetDocument` first hands unsaved WYSIWYG edits of the previous document to the app under the previous id
    /// (BUG-043).
    private static func documentIDCall(_ id: UUID?) -> String? {
        JS.call("window.mvSetDocument", args: [id?.uuidString ?? ""])
    }

    /// Runs `script` and logs `what` when the page reports an error; nil (a value that could not be encoded) is logged and dropped.
    private func run(_ script: String?, what: String, in webView: WKWebView, completion: (() -> Void)? = nil) {
        guard let script else {
            AppLog.bridge.error("Error \(what): the arguments could not be encoded")
            completion?()
            return
        }
        webView.evaluateJavaScript(script) { _, error in
            if let error { AppLog.bridge.error("Error \(what): \(error)") }
            completion?()
        }
    }

    /// Tell the page that no tab's document is on screen (an insight or the X-Ray replaces it).
    func clearDocument(in webView: WKWebView) {
        guard let script = Self.documentIDCall(nil) else { return }
        webView.evaluateJavaScript(script)
    }

    /// Load markdown content into the editor; `documentID` is the tab that owns it.
    func loadContent(_ markdown: String, documentID: UUID?, into webView: WKWebView, completion: @escaping () -> Void) {
        run(JS.sequence([Self.documentIDCall(documentID), JS.call("window.setContent", args: [markdown])]),
            what: "setting content", in: webView, completion: completion)
    }

    /// A level or source update travels independently of the architecture snapshot.
    func setProcessState(_ state: ProcessGraphStore.State, root: String?, in webView: WKWebView) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let json = JS.JSONText(encoding: state, encoder: encoder) else { return }
        run(JS.call("window.setProcessState", args: [root ?? "", json], ifDefined: true), what: "updating the process map", in: webView)
    }

    /// The answer to the organism's search inside files; `nil` clears it.
    func setOrganismContentSearch(_ result: CodeOrganismStore.ContentSearchPayload?, root: String?, in webView: WKWebView) {
        guard let data = try? JSONEncoder().encode(result), let json = String(data: data, encoding: .utf8) else { return }
        webView.callAsyncJavaScript(
            "window.setOrganismContentSearch && window.setOrganismContentSearch(root, JSON.parse(result))",
            arguments: ["root": root ?? "", "result": json],
            in: nil,
            in: .page
        ) { result in
            if case .failure(let error) = result { AppLog.bridge.error("Error updating Code Organism search: \(error)") }
        }
    }

    /// The Living view's map, or the reason there is none.
    func setLivingMap(_ payload: String, root: String?, in webView: WKWebView) {
        webView.callAsyncJavaScript(
            "window.setLivingMap && window.setLivingMap(root, JSON.parse(payload))",
            arguments: ["root": root ?? "", "payload": payload], in: nil, in: .page, completionHandler: nil)
    }

    func setLivingFound(_ payload: String, root: String?, in webView: WKWebView) {
        webView.callAsyncJavaScript(
            "window.setLivingFound && window.setLivingFound(root, JSON.parse(payload))",
            arguments: ["root": root ?? "", "payload": payload], in: nil, in: .page, completionHandler: nil)
    }

    /// Code Organism snapshots, layouts, recordings, and comparisons travel independently of the 2D architecture snapshot.
    func setOrganismState(_ state: CodeOrganismStore.State, root: String?, in webView: WKWebView) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(state), let json = String(data: data, encoding: .utf8) else { return }
        webView.callAsyncJavaScript(
            "window.setOrganismState && window.setOrganismState(root, JSON.parse(state))",
            arguments: ["root": root ?? "", "state": json],
            in: nil,
            in: .page
        ) { result in
            if case .failure(let error) = result { AppLog.bridge.error("Error updating Code Organism view: \(error)") }
        }
    }

    /// The Development view of an X-Ray tab: its toggle, marks and drill-down travel apart from the X-Ray snapshot.
    /// `json` is a JSON object text.
    func setDevelopmentState(_ json: String, root: String?, in webView: WKWebView) {
        webView.callAsyncJavaScript(
            "window.setDevelopmentState && window.setDevelopmentState(root, JSON.parse(state))",
            arguments: ["root": root ?? "", "state": json],
            in: nil,
            in: .page
        ) { result in
            if case .failure(let error) = result { AppLog.bridge.error("Error updating the Development view: \(error)") }
        }
    }

    func showArchitecture(_ json: String, in webView: WKWebView) {
        // Pass already encoded data as a WebKit argument. Quoting the entire snapshot as
        // JavaScript on the main actor took another full pass over large projects.
        webView.callAsyncJavaScript("window.showArchitecture(JSON.parse(snapshot))", arguments: ["snapshot": json], in: nil, in: .page) { result in
            if case .failure(let error) = result { AppLog.bridge.error("Error rendering architecture: \(error)") }
        }
    }

    /// Live AI-analysis progress for the Architecture tab. `json` is a JSON object text or "null".
    func setArchitectureProgress(_ json: String, in webView: WKWebView) {
        run(JS.call("window.setArchitectureProgress", args: [JS.JSONText(json)], ifDefined: true), what: "sending the architecture progress", in: webView)
    }

    /// Project operations are updated independently of the much larger X-Ray snapshot.
    func setProjectOperations(_ json: String, in webView: WKWebView) {
        run(JS.call("window.setProjectOperations", args: [JS.JSONText(json)], ifDefined: true), what: "sending the project operations", in: webView)
    }

    /// The state of the research map the page shows (markview-research-map-*.js). `json` is a JSON object text.
    func setResearchMap(_ json: String, documentID: UUID?, in webView: WKWebView) {
        run(JS.call("window.mvResearchMapSet", args: [documentID?.uuidString ?? "", JS.JSONText(json)], ifDefined: true),
            what: "sending the research map", in: webView)
    }

    /// What the code viewer shows: the text and how it is labelled. `returnLabel` names the view the reader came from, or is empty.
    struct CodeDocument {
        let content: String
        let language: String
        let fileName: String
        var returnLabel = ""
    }

    /// Show source code read-only in the code viewer (markview-code.js).
    func loadCodeContent(_ code: CodeDocument, documentID: UUID?, into webView: WKWebView) {
        let arguments = [code.content, code.language, code.fileName, code.returnLabel]
        run(JS.sequence([Self.documentIDCall(documentID), JS.call("window.setCodeContent", args: arguments)]),
            what: "setting code content", in: webView)
    }

    /// Margin notes for the file in the code viewer (markview-code.js). `json` is a JSON object text.
    func setCodeNotes(_ json: String, in webView: WKWebView) {
        run(JS.call("window.setCodeNotes", args: [JS.JSONText(json)], ifDefined: true), what: "sending the code notes", in: webView)
    }

    /// The Audit's problems in the file in the code viewer (markview-code.js). `json` is a JSON object text.
    func setCodeAudit(_ json: String, in webView: WKWebView) {
        run(JS.call("window.setCodeAudit", args: [JS.JSONText(json)], ifDefined: true), what: "sending the audit marks", in: webView)
    }

    /// A go-to-definition / usages result or an AI answer for the code viewer.
    func sendCodeNavEvent(_ json: String, in webView: WKWebView) {
        run(JS.call("window.onCodeNavEvent", args: [JS.JSONText(json)], ifDefined: true), what: "sending the code navigation event", in: webView)
    }

    /// Select and centre 1-based lines in the code viewer (queued while it loads).
    func revealCodeLine(_ line: Int, endLine: Int?, in webView: WKWebView) {
        run(JS.call("window.codeGotoLine", args: [line, endLine ?? line], ifDefined: true), what: "revealing a code line", in: webView)
    }

    /// Show a key of a JSON / YAML file: its node in the tree viewer, or its line in a source view. `pathJSON` is the key path as JSON text.
    func revealStructure(pathJSON: String, line: Int, in webView: WKWebView) {
        run(JS.call("window.revealStructure", args: [pathJSON, line], ifDefined: true), what: "revealing a key", in: webView)
    }

    func revealDocumentLine(_ line: Int, in webView: WKWebView) {
        run(JS.call("window.documentGotoLine", args: [line], ifDefined: true), what: "revealing a document line", in: webView)
    }

    /// Show a data file (table, Parquet, SQLite, log): the page fetches it from `markview-data:`.
    /// `reload`: the same file changed on disk (a followed log keeps following).
    func loadDataContent(_ url: URL, fileType: String, reload: Bool, documentID: UUID?, into webView: WKWebView) {
        let source = DataFileSchemeHandler.address(of: url)
        let payload: [String: Any] = ["src": source, "kind": fileType, "name": url.lastPathComponent, "reload": reload]
        run(JS.sequence([Self.documentIDCall(documentID), JS.call("window.setDataContent", args: [payload], ifDefined: true)]),
            what: "setting data content", in: webView)
    }

    func loadStructuredContent(_ content: String, fileType: String, documentID: UUID?, into webView: WKWebView, completion: @escaping () -> Void) {
        run(JS.sequence([Self.documentIDCall(documentID), JS.call("window.setStructuredContent", args: [content, fileType])]),
            what: "setting structured content", in: webView, completion: completion)
    }

    // MARK: - v2 Insight commands (Recursive Insight, Task 7)
    //
    // The Swift→JS setters that drive the parent JS that owns the sandboxed insight iframe (Decision 2). Booleans are JSON
    // `true`/`false` (never `1`/`0`: the parent JS branches on the literal). The skeleton is encoded with `JSONEncoder`
    // and handed over as `JS.JSONText`.

    /// Diagnostic logger for Insight bridge events (AR-09: never writes to world-readable /tmp files
    /// and never logs document or section contents).
    static func logInsightDiag(_ message: String) {
        // Earlier builds wrote a world-readable log here; it is removed where one is still left.
        let legacyLog = "/tmp/markview-insight-diag.log"
        if FileManager.default.fileExists(atPath: legacyLog) {
            do {
                try FileManager.default.removeItem(atPath: legacyLog)
            } catch {
                AppLog.insight.error("Could not remove the legacy Insight diagnostic log: \(error.localizedDescription)")
            }
        }
        #if DEBUG
        AppLog.insight.debug("\(message)")
        #endif
    }

    /// Phase-1 paint: tell parent JS to (re)build the iframe srcdoc placeholder
    /// grid for `skeleton` and switch to insight view. Parent owns the iframe;
    /// the bridge speaks only to the parent (not to the iframe).
    /// Calls `window.loadInsightSkeleton(skeleton, sessionId, nodeId, breadcrumbs)`.
    func loadInsightSkeleton(skeleton: InsightSkeleton, sessionId: String, nodeId: String, breadcrumbs: [(String, String)] = [], into webView: WKWebView) {
        // Empty breadcrumbs mean "use the skeleton title as a single root crumb" — that's the JS fallback. They are passed
        // separately so the Codable InsightSkeleton schema (used for cache snapshots + tool_use validation) stays unchanged.
        let crumbs = breadcrumbs.map { ["nodeId": $0.0, "title": $0.1] }
        guard let skeletonJSON = JS.JSONText(encoding: skeleton),
              // `window.loadInsightSkeleton` is `async function` → returns a Promise; discarding it avoids the
              // "unsupported type" error from evaluateJavaScript.
              let js = JS.call("window.loadInsightSkeleton", args: [skeletonJSON, sessionId, nodeId, crumbs], discardingResult: true) else {
            AppLog.insight.error("Error in loadInsightSkeleton: failed to encode payload")
            Self.logInsightDiag("loadInsightSkeleton: failed to encode payload")
            return
        }
        Self.logInsightDiag("eval loadInsightSkeleton (bytes=\(js.utf8.count))")
        webView.evaluateJavaScript(js) { _, error in
            if let error = error {
                AppLog.insight.error("Error in loadInsightSkeleton: \(error)")
                Self.logInsightDiag("eval failed for loadInsightSkeleton: error=\(error.localizedDescription)")
            }
        }
    }

    /// Phase-2 streaming: forward a per-section HTML delta to parent JS, which
    /// relays into the iframe via `iframe.contentWindow.postMessage` (the iframe
    /// is sandboxed null-origin, so postMessage is the only inbound channel).
    /// Calls `window.updateInsightSection(sessionId, sectionId, htmlChunk)`.
    func updateInsightSection(sessionId: String, sectionId: String, htmlChunk: String, into webView: WKWebView) {
        guard let js = JS.call("window.updateInsightSection", args: [sessionId, sectionId, htmlChunk]) else {
            AppLog.insight.error("Error in updateInsightSection: failed to encode payload")
            Self.logInsightDiag("updateInsightSection: failed to encode payload")
            return
        }
        Self.logInsightDiag("eval updateInsightSection (chunkBytes=\(htmlChunk.utf8.count))")
        webView.evaluateJavaScript(js) { _, error in
            if let error = error {
                AppLog.insight.error("Error in updateInsightSection: \(error)")
                Self.logInsightDiag("eval failed for updateInsightSection: error=\(error.localizedDescription)")
            }
        }
    }

    /// Render an error banner in parent chrome (status bar). `retryable` is a
    /// JSON boolean `true`/`false` — NEVER `1`/`0` (the parent JS branches on the
    /// literal). Regression guard from v1 round-2 fix.
    /// Calls `window.setInsightError(sessionId, message, retryable)`.
    func setInsightError(sessionId: String, message: String, retryable: Bool, into webView: WKWebView) {
        guard let js = JS.call("window.setInsightError", args: [sessionId, message, retryable]) else {
            AppLog.insight.error("Error in setInsightError: failed to encode payload")
            Self.logInsightDiag("setInsightError: failed to encode payload")
            return
        }
        Self.logInsightDiag("eval setInsightError (msgBytes=\(message.utf8.count))")
        webView.evaluateJavaScript(js) { _, error in
            if let error = error {
                AppLog.insight.error("Error in setInsightError: \(error)")
                Self.logInsightDiag("eval failed for setInsightError: error=\(error.localizedDescription)")
            }
        }
    }

    /// Update the bottom status bar in parent chrome
    /// (e.g. "Phase 2: 3/7 sections..."). `phase` is a free-form tag the parent
    /// uses for status-bar tinting (`phase-1`, `phase-2`, `ready`, etc.).
    /// Calls `window.setInsightStatus(sessionId, message, phase)`.
    func setInsightStatus(sessionId: String, message: String, phase: String, into webView: WKWebView) {
        guard let js = JS.call("window.setInsightStatus", args: [sessionId, message, phase]) else {
            AppLog.insight.error("Error in setInsightStatus: failed to encode payload")
            Self.logInsightDiag("setInsightStatus: failed to encode payload")
            return
        }
        Self.logInsightDiag("eval setInsightStatus (phase=\(phase))")
        webView.evaluateJavaScript(js) { _, error in
            if let error = error {
                AppLog.insight.error("Error in setInsightStatus: \(error)")
                Self.logInsightDiag("eval failed for setInsightStatus: error=\(error.localizedDescription)")
            }
        }
    }

    /// Revoke ALL blob URLs created for the closing insight session
    /// (Decision 11 §2). Called by `InsightCoordinator.close` (through its page)
    /// as STEP 1 of 4 (BEFORE `await session.cancel()`) so no in-flight
    /// Combine sub fires after revocation.
    /// Calls `window.releaseInsightBlobs()`.
    func releaseInsightBlobs(into webView: WKWebView) {
        guard let js = JS.call("window.releaseInsightBlobs") else { return }
        Self.logInsightDiag("eval releaseInsightBlobs")
        webView.evaluateJavaScript(js) { _, error in
            if let error = error {
                AppLog.insight.error("Error in releaseInsightBlobs: \(error)")
                Self.logInsightDiag("eval failed for releaseInsightBlobs: error=\(error.localizedDescription)")
            }
        }
    }

    /// Set the document base URL for resolving relative image/link paths.
    func setDocumentBase(_ directoryURL: URL, in webView: WKWebView) {
        var base = directoryURL.absoluteString
        if !base.hasSuffix("/") { base += "/" }
        run(JS.call("window.setDocumentBase", args: [base]), what: "setting the document base", in: webView)
    }

    /// Set the theme for the editor
    /// `arguments` come from `WindowTheme.webArguments`: the theme id, the accent or null, and the theme's data.
    func setTheme(_ arguments: WebThemeArguments, in webView: WKWebView) {
        run(JS.call("window.setTheme", args: arguments.list), what: "setting the theme", in: webView)
    }

    /// Scroll to a specific heading.
    func scrollToHeading(_ headingId: String, in webView: WKWebView) {
        run(JS.call("window.scrollToHeading", args: [headingId]), what: "scrolling to a heading", in: webView)
    }
}
