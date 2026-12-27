import WebKit

/// The web view's delegate and the messages of the page runtime.
extension StudioSession: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url, let appOrigin else { return decisionHandler(.allow) }
        let scheme = url.scheme?.lowercased() ?? ""
        if ["about", "data", "blob"].contains(scheme) { return decisionHandler(.allow) }
        if navigationAction.targetFrame?.isMainFrame != false {
            if allowsSimulatedPage(url) { return decisionHandler(.allow) }
            guard let origin = StudioBridge.Origin(url: url), origin.sameServer(appOrigin) else {
                if !simulateNavigation(navigationAction) { noteBlockedNavigation(url) }
                return decisionHandler(.cancel)
            }
            logPageNavigation(navigationAction, to: url)
        }
        decisionHandler(.allow)
    }

    private func noteBlockedNavigation(_ url: URL) {
        note(.blocked, "Navigation to \(url.absoluteString) was blocked: it leaves the application.")
        sessionLog.add(.navigation, problem: true, "Blocked navigation to \(url.absoluteString): it leaves the application")
    }

    /// The page's own navigations; MarkView's loads are logged where they start, redirects when they arrive.
    private func logPageNavigation(_ action: WKNavigationAction, to url: URL) {
        let made: String
        switch action.navigationType {
        case .linkActivated: made = "Link"
        case .formSubmitted, .formResubmitted: made = "Form \(action.request.httpMethod ?? "GET")"
        case .backForward: made = "Back or forward"
        case .reload: made = "Reload"
        default: return
        }
        sessionLog.add(.navigation, "\(made) to \(url.absoluteString)")
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        navigationURL = webView.url
    }

    /// A server redirect of the main frame (REQ-011), such as an application sending every page to its sign-in page:
    /// `webView.url` is the new address.
    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
        let from = navigationURL, to = webView.url
        navigationURL = to
        let signIn = to.map { StudioLogFormat.isSignInPath($0.path) } ?? false
        if signIn, let to { repair.noteSignInWall(to.path) }
        sessionLog.add(.navigation, problem: signIn, "Server redirect \(from?.absoluteString ?? "?") → \(to?.absoluteString ?? "?")"
                       + (signIn ? " (a sign-in page)" : ""))
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        pageCommits += 1
        requestPath.channels.closeAll(source: "page")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        resumeLoadWaiters(true)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if endsAnotherLoad(navigation, error as NSError) { return }
        resumeLoadWaiters(false)
    }

    /// A navigation the session's own load replaced. After the development server restarts, the old page starts a reload of its
    /// own; the session's load cancels it, and that cancellation is not the end of the load being waited for (BUG-177: the
    /// scenario's steps were not replayed, and the page stayed on the sign-in page).
    private func endsAnotherLoad(_ navigation: WKNavigation?, _ failure: NSError) -> Bool {
        guard failure.code == NSURLErrorCancelled, let own = loadNavigation, let navigation else { return false }
        return navigation !== own
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let failure = error as NSError
        if tookOverNavigation(failure) { return }
        if endsAnotherLoad(navigation, failure) { return }
        if failure.code != NSURLErrorCancelled {
            let address = (failure.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? navigationURL
            sessionLog.add(.navigation, problem: true, "The page at \(address?.absoluteString ?? "?") did not load: "
                           + "\(failure.localizedDescription) (\(failure.domain) \(failure.code))")
            notice = "The page did not load: \(error.localizedDescription)"
        }
        resumeLoadWaiters(false)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        set(.degraded, "The page's web content process ended. Reset to load it again.")
        resumeLoadWaiters(false)
    }

    /// Pop-ups stay in the session's page.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, let appOrigin, StudioBridge.Origin(url: url)?.sameServer(appOrigin) == true {
            webView.load(navigationAction.request)
        }
        return nil
    }

    /// The Mac's camera and microphone are never opened (REQ-008): the page runtime answers getUserMedia from the scenario,
    /// and a request that reaches WebKit anyway is denied.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }

    /// The Mac's location is never given to the page (REQ-008); the runtime answers navigator.geolocation from the scenario.
    @available(macOS 27.0, *)
    func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }

    func receive(_ message: WKScriptMessage, reply: @escaping (Any?, String?) -> Void) {
        guard !closed, let appOrigin else { return reply(nil, "The session is not ready.") }
        let security = message.frameInfo.securityOrigin
        let port = security.port != 0 ? security.port : (security.protocol == "https" ? 443 : 80)
        let origin = StudioBridge.Origin(scheme: security.protocol, host: security.host, port: port)
        let expected = StudioBridge.Expectation(session: token, generation: simulator.generation, origin: appOrigin)
        switch StudioBridge.validate(message.body, isMainFrame: message.frameInfo.isMainFrame, origin: origin, expecting: expected) {
        case .failure(let rejection):
            rejectedMessages += 1
            reply(nil, "Rejected: \(rejection.description).")
        case .success(.event(let event)):
            handle(event)
            reply(true, nil)
        case .success(.request(let request)):
            requestPath.handle(request, reply: reply)
        case .success(.channel(let message)):
            requestPath.handleChannel(message, reply: reply)
        }
    }
}
