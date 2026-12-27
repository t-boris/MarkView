import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The managed page: the connection policy, the page runtime, loading and scripts.
extension StudioSession {
    func installConnectionPolicy() async {
        guard let appOrigin else { return }
        let json = StudioConnectionPolicy.ruleListJSON(appOrigin: appOrigin, allowed: spec.allowedRequests)
        let identifier = "markview-ui-studio-" + StudioHash.sha256(json).prefix(16)
        let controller = webView.configuration.userContentController
        controller.removeAllContentRuleLists()
        // The page reloads under the new policy and reports the SDKs it still needs a stand-in for; one the person has just
        // allowed loads for real and must not stay listed as simulated.
        if observed.keys.contains(where: { $0.hasPrefix("sdk:") }) {
            observed = observed.filter { !$0.key.hasPrefix("sdk:") }
            rebuildDependencies()
        }
        if let list = await StudioConnectionPolicy.compile(identifier: identifier, json: json) {
            controller.add(list)
            if let old = ruleListID, old != identifier { StudioConnectionPolicy.remove(identifier: old) }
            ruleListID = identifier
            policyInstalled = true
        } else {
            policyInstalled = false
            notice = "The connection policy could not be installed; requests are still answered only by the simulation."
        }
    }

    private func runtimeScript() -> WKUserScript? {
        guard let source = Self.runtimeSource else { return nil }
        let config: [String: Any] = [
            "session": token, "generation": simulator.generation, "seed": Int(scenario.seed),
            "testTime": scenario.testTime.timeIntervalSince1970 * 1000, "locale": scenario.locale,
            "timeZone": scenario.timeZone ?? NSNull(), "electron": target?.isElectron ?? false, "electronGlobals": electronGlobals,
            "recording": mode == .record, "browser": scenario.browserProfile.runtimeConfig,
            // What a simulated payment does (BUG-103): an error scenario declines the card, every other one succeeds.
            "standIns": ["payment": scenario.kind == .error ? "decline" : "succeed", "enabled": policyInstalled],
            // The addresses the policy lets through, as the regular expressions its rules use: a script the person allowed is never
            // replaced by a stand-in.
            "allowedFilters": spec.allowedRequests.compactMap(StudioConnectionPolicy.filter(forAllowed:)),
            "keptStorage": spec.keptBrowserData?.runtimeStorage ?? [], "clockAnchor": clockAnchor.timeIntervalSince1970 * 1000,
            // The arguments of a preload bridge call are redacted in the page before they cross the bridge (REQ-016).
            "redaction": ["fields": spec.confidentialFields, "patterns": StudioRedactor.secretPatterns],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: config),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return WKUserScript(source: source.replacingOccurrences(of: "__MARKVIEW_STUDIO_CONFIG__", with: json),
                            injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page)
    }

    /// The page runtime with the current configuration, for every page loaded from now on.
    func installRuntime() -> Bool {
        guard let script = runtimeScript() else { return false }
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(script)
        return true
    }

    /// Loads the scenario's route in a fresh page of the current generation and waits for it to load.
    func loadPage() async -> Bool {
        guard let appURL, installRuntime() else {
            if Self.runtimeSource == nil { set(.failed, "The UI Studio page runtime is missing from the app bundle.") }
            return false
        }
        applyTheme()
        resizeWebView()
        buildError = nil
        let target = URL(string: scenario.route, relativeTo: appURL)?.absoluteURL ?? appURL
        route = scenario.route
        sessionLog.add(.navigation, "Loading \(target.absoluteString) (scenario \(scenario.name), generation \(simulator.generation))")
        var page = URLRequest(url: target)
        // A fresh server render: Next.js serves cached server fetches in development unless the request says no-cache.
        StudioConnectionPolicy.frameworkRequestHeaders.forEach { page.setValue($0.value, forHTTPHeaderField: $0.key) }
        await loadDocument(page)
        // The first load after MarkView started the server includes the framework's first compile (BUG-076).
        let timeout: TimeInterval = firstLoadAfterStart ? 180 : 45
        firstLoadAfterStart = false
        return await waitForLoad(timeout: timeout)
    }

    /// Starts loading `page` as a new document. A hash-routed application (`/#/attention` → `/#/accounts`) is the catch: an address that
    /// differs only by its fragment is a navigation inside the same document. WebKit keeps the old page, which keeps the old generation,
    /// so every request it makes is rejected as stale ("Failed to fetch … a message of an earlier generation") and the load never
    /// finishes. An empty page first makes the next load a new page.
    private func loadDocument(_ page: URLRequest) async {
        if let target = page.url, StudioPageLoad.isFragmentNavigation(from: webView.url, to: target) {
            sessionLog.add(.navigation, "The address differs from the page's only by its fragment: an empty page is loaded first so that the page starts again")
            await unloadPage()
        }
        loadNavigation = webView.load(page)
    }

    /// Replaces the application's page by an empty one and waits for it. The page of a server that is about to stop must not
    /// outlive it: a development client reloads its page by itself when its server is back, in a race with the session's own load
    /// (BUG-177: the reload cancelled that load, or the page that won was never taken over by its code).
    func unloadPage() async {
        guard let blank = URL(string: "about:blank") else { return }
        loadNavigation = webView.load(URLRequest(url: blank))
        _ = await waitForLoad(timeout: 10)
    }

    private func waitForLoad(timeout: TimeInterval) async -> Bool {
        let timer = Task { [weak self] in
            // A timer cancelled because the load ended must not wake the next wait: that one has its own timer.
            do { try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000)) } catch { return }
            self?.resumeLoadWaiters(false)
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { loadWaiters.append($0) }
    }

    func resumeLoadWaiters(_ loaded: Bool) {
        let waiters = loadWaiters
        loadWaiters = []
        waiters.forEach { $0.resume(returning: loaded) }
    }

    func applyTheme() {
        webView.appearance = NSAppearance(named: scenario.theme == .dark ? .darkAqua : .aqua)
    }

    func resizeWebView() {
        let size = CGSize(width: scenario.viewport.width, height: scenario.viewport.height)
        if webView.frame.size != size { webView.setFrameSize(size) }
    }

    /// Calls a script in the page. A cancelled task stops waiting for the page's answer at once (`StudioPageCall`), so that a call whose
    /// Promise never settles, as the picker's `pick()` while the person has not clicked, cannot keep the task and the session it holds alive.
    @discardableResult
    func call(_ script: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        let pending = StudioPageCall()
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<StudioPageValue, Error>) in
                guard pending.begin(continuation) else { return }
                webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { pending.finish($0) }
            }
        } onCancel: { pending.cancel() }
        return result.value
    }

    func reload() {
        runWork("Reloading") { session in
            guard await session.loadPage() else { return }
            await session.waitForIdlePage("return await window.__markviewStudio.whenIdle(20000, 300);")
            await session.refreshPageState()
            session.updateReadiness()
        }
    }

    func refreshPageState() async {
        let answer: Any?
        do {
            answer = try await call("return window.__markviewStudio ? window.__markviewStudio.state() : null;")
        } catch {
            // The route and the build error keep their last values; the page's own events update them again.
            AppLog.bridge.debug("UIStudio: the page's state could not be read: \(error.localizedDescription)")
            return
        }
        guard let state = answer as? [String: Any] else { return }
        if let route = state["route"] as? String { self.route = route }
        let overlay = (state["buildError"] as? String) ?? ""
        buildError = overlay.isEmpty ? nil : redactor.redact(text: overlay)
    }

    /// Loads the current address again, as a fresh server render, keeping the scenario's state (the banner's Reload).
    func reloadPage() {
        rulesArrivedLate = false
        guard let url = webView.url ?? appURL else { return }
        sessionLog.add(.navigation, "Loading \(url.absoluteString) again")
        var page = URLRequest(url: url)
        StudioConnectionPolicy.frameworkRequestHeaders.forEach { page.setValue($0.value, forHTTPHeaderField: $0.key) }
        startPartTask { session in await session.loadDocument(page) }
    }

    func snapshot(_ rect: CGRect?) async -> CGImage? {
        let configuration = WKSnapshotConfiguration()
        if let rect { configuration.rect = rect }
        configuration.afterScreenUpdates = true
        let image: NSImage? = await withCheckedContinuation { continuation in
            webView.takeSnapshot(with: configuration) { image, _ in continuation.resume(returning: image) }
        }
        return image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}
