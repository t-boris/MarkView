import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Back to the scenario's baseline, and its restoration steps (SIM-04).
extension StudioSession {
    /// Back to the scenario's baseline (SIM-04, AC-04): a new generation (late answers of the old one are dropped), empty
    /// browser storage with only the kept cookies set again (REQ-008; the runtime writes the kept localStorage), a fresh
    /// page and the scenario's restoration steps. Returns why the restore is incomplete, if it is.
    @discardableResult
    func restore(keepingSignIn: Bool = false) async -> String? {
        guard !closed, appURL != nil else { return "The application is not running." }
        await resetSimulation()
        await resetBrowserData(keepingSignIn: keepingSignIn)
        rulesArrivedLate = false
        // Until the page is loaded and restored, a preparation that ends must not report the session ready (BUG-076).
        restoringPage = true
        defer { restoringPage = false }
        if let ahead = beginAhead(scenario.route) {
            set(.preparing, "Preparing the services the page at \(scenario.route) calls from the server")
            await ahead.value
            guard !closed else { return "The session is closed." }
        }
        guard await loadPage() else {
            restoreProblem = "The page did not finish loading."
            if state != .failed { set(.degraded, "The page did not finish loading.") }
            return restoreProblem
        }
        await waitForIdlePage("return await window.__markviewStudio.whenIdle(40000, 400);")
        var problem = await replay(scenario.steps)
        if problem == nil { problem = await expectedStateProblem() }
        if let problem {
            notice = problem
        } else if let earlier = restoreProblem, notice == earlier {
            // The page is where the scenario wanted it: what an earlier restoration said about it no longer holds.
            notice = nil
        }
        restoreProblem = problem
        await refreshPageState()
        finishRestore()
        return problem
    }

    /// A new generation of the simulation and of the clock, with the connections of the old page ended.
    private func resetSimulation() async {
        mode = mode == .record ? .interact : mode
        elementPicker.pickTask?.cancel()
        simulator.reset()
        repair.signInWall = nil
        requestPath.forgetServedAnswers()
        // A preparation in flight is not cancelled: its rules belong to the environment, not to the scenario, and the minute the
        // assistant has spent on them is not thrown away by switching scenarios (BUG-089).
        elementPicker.selection = nil
        clockAnchor = Date()
        gateway?.releaseHeld()
        // The page's connections end with its page; the server's are closed so that they connect again to the baseline.
        requestPath.channels.closeAll(source: "page")
        requestPath.channels.closeAll(source: "server", code: 1012, reason: "The simulated service was reset.")
        if ownsServer, serverFollowsClock {
            await writeClockFile()
            // The preload rereads the clock file within 250 ms; the page's first server render must see the new clock.
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
    }

    private func resetBrowserData(keepingSignIn: Bool) async {
        let signedIn = keepingSignIn ? await keptData.signInCookiesToCarry() : []
        await webView.configuration.websiteDataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        await keptData.restoreKeptCookies()
        for cookie in signedIn { await webView.configuration.websiteDataStore.httpCookieStore.setCookie(cookie) }
        keptData.restoredUser = scenario.role.user
    }

    private func finishRestore() {
        // The load may have been sent to the sign-in page before the scenario's own steps signed the user in: once the page is
        // somewhere else, there is no sign-in wall to repair.
        if repair.signInWall != nil, let path = webView.url?.path, !StudioLogFormat.isSignInPath(path) { repair.signInWall = nil }
        restoringPage = false
        updateReadiness()
        if mode == .select { elementPicker.startPicking() }
        // The page has settled: look at what it reported (the check waits until nothing else is working on the session).
        repair.scheduleAutoRepair()
    }

    /// Waits for the page to be idle. A page that does not answer is taken as it is: what follows judges what it shows.
    func waitForIdlePage(_ script: String) async {
        do {
            _ = try await call(script)
        } catch {
            AppLog.bridge.debug("UIStudio: the page did not report that it is idle: \(error.localizedDescription)")
        }
    }

    /// Wait for both the destination and its visible content: an address alone can still be a loading or error screen.
    private func expectedStateProblem() async -> String? {
        guard scenario.expectedPath != nil || scenario.expectedSelector != nil else { return nil }
        // A page the server sent to its sign-in page, in a scenario without a step that could sign it in, stays there: a few
        // seconds settle that, not the whole wait (BUG-177: 45 seconds at every open and every switch).
        let walled = scenario.steps.isEmpty && repair.signInWall != nil
        let deadline = Date().addingTimeInterval(walled ? min(3, Self.expectedStateTimeout) : Self.expectedStateTimeout)
        var pathOK = false, elementOK = scenario.expectedSelector == nil
        var stableSince: Date?
        repeat {
            pathOK = isOnExpectedPage()
            if pathOK, let selector = scenario.expectedSelector { elementOK = await isVisible(selector) }
            let settled = await isPageSettled()
            if Self.heldLongEnough(pathOK && elementOK && settled, since: &stableSince) { return nil }
            guard !Task.isCancelled, !closed else { break }
            try? await Task.sleep(nanoseconds: 200_000_000)
        } while Date() < deadline
        return expectedStateFailure(onExpectedPage: pathOK)
    }

    /// Whether the expected state has now lasted: a screen that shows for a moment on its way elsewhere does not count.
    private static func heldLongEnough(_ reached: Bool, since: inout Date?) -> Bool {
        guard reached else {
            since = nil
            return false
        }
        let start = since ?? Date()
        since = start
        return Date().timeIntervalSince(start) >= min(1, expectedStateTimeout / 2)
    }

    private func isOnExpectedPage() -> Bool {
        let appPage = webView.url.flatMap(StudioBridge.Origin.init(url:)).flatMap { origin in
            appURL.flatMap(StudioBridge.Origin.init(url:)).map { origin.sameServer($0) }
        } ?? false
        return appPage && (scenario.expectedPath.map { Self.reached(expectedPath: $0, url: webView.url, appURL: appURL) } ?? true)
    }

    private func isVisible(_ selector: String) async -> Bool {
        do {
            let result = try await call("""
                try { const e = document.querySelector(selector); if (!e) return false;
                      const s = getComputedStyle(e); return e.getClientRects().length > 0 && s.visibility !== 'hidden' && s.display !== 'none'; }
                catch (_) { return false; }
                """, ["selector": selector]) as? Bool
            return result == true
        } catch {
            // A page that is loading does not answer: the element is not visible yet, and the next round asks again.
            return false
        }
    }

    private func isPageSettled() async -> Bool {
        do {
            let pageState = try await call("return window.__markviewStudio.state();") as? [String: Any]
            return pageState?["loaded"] as? Bool == true
                && (pageState?["pending"] as? NSNumber)?.intValue == 0
                && (pageState?["buildError"] as? String)?.isEmpty == true
        } catch {
            // A page that is loading does not answer: it has not settled, and the next round asks again.
            return false
        }
    }

    private func expectedStateFailure(onExpectedPage: Bool) -> String {
        if !onExpectedPage, let expected = scenario.expectedPath {
            let actual = webView.url.map { $0.path + ($0.query.map { "?" + $0 } ?? "") } ?? "no page"
            return redactor.redact(text: "Expected page \(expected), but the application is at \(actual).")
        }
        return redactor.redact(text: "The requested screen did not settle with its expected element \(scenario.expectedSelector ?? "") visible on the page.")
    }

    /// Compare the observed page, including a requested query or fragment, without allowing another origin.
    static func reached(expectedPath: String, url: URL?, appURL: URL?) -> Bool {
        guard StudioContextValidator.isPath(expectedPath), let expected = URLComponents(string: expectedPath), let url, let appURL,
              let origin = StudioBridge.Origin(url: url), let appOrigin = StudioBridge.Origin(url: appURL), origin.sameServer(appOrigin),
              let actual = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        return actual.percentEncodedPath == expected.percentEncodedPath
            && (expected.percentEncodedQuery == nil || actual.percentEncodedQuery == expected.percentEncodedQuery)
            && (expected.percentEncodedFragment == nil || actual.percentEncodedFragment == expected.percentEncodedFragment)
    }

    /// Replays restoration steps one at a time, so that a step which loads another page (a link, a form) is followed by the
    /// rest of the steps in that page (BUG-071). Returns why the replay stopped, if it did.
    private func replay(_ steps: [StudioStep]) async -> String? {
        for (index, step) in steps.enumerated() {
            var object: [String: Any] = ["action": step.action.rawValue]
            if let selector = step.selector { object["selector"] = selector }
            if let text = step.text { object["text"] = text }
            if let ms = step.ms { object["ms"] = ms }
            let commits = pageCommits
            do {
                let result = try await call("return await window.__markviewStudio.replay([step]);", ["step": object]) as? [String: Any]
                if result?["ok"] as? Bool != true, !webView.isLoading, pageCommits == commits {
                    return "Restoration step \(index + 1) failed: " + (result?["reason"] as? String ?? "the page did not answer.")
                }
                if let waited = result?["waited"] as? Double, waited >= 300 {
                    sessionLog.add(.navigation, "Restoration step \(index + 1) waited \(String(format: "%.1f", waited / 1000)) s "
                                   + "until the page's code listened to its element")
                }
            } catch {
                // The page the step loaded replaced the one that ran it; anything else is a failure.
                guard webView.isLoading || pageCommits != commits else {
                    return "Restoration step \(index + 1) failed: the page did not answer."
                }
            }
            guard await settleAfterStep() else { return "Restoration step \(index + 1) loaded a page that did not finish loading." }
        }
        return nil
    }

    /// Waits for a page load a step started, if any, and for the page to settle.
    private func settleAfterStep() async -> Bool {
        // A click on a link starts the load just after the click.
        try? await Task.sleep(nanoseconds: 150_000_000)
        let deadline = Date().addingTimeInterval(45)
        while webView.isLoading {
            guard Date() < deadline, !Task.isCancelled else { return false }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        await waitForIdlePage("return window.__markviewStudio ? await window.__markviewStudio.whenIdle(4000, 200) : null;")
        return true
    }

    /// Reset (the toolbar): the scenario's baseline data and UI state again.
    func reset() {
        runWork("Resetting the scenario") { session in _ = await session.restore() }
    }
}
