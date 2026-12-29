import WebKit
#if canImport(MarkViewCore)
#endif

extension BrowserSession: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        // A link with a `download` attribute (also a blob: or data: one) is a download, not a page.
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else {
            decisionHandler(.allow)
            return
        }
        if ["http", "https", "about", "data", "blob", "file", "ws", "wss"].contains(scheme) {
            decisionHandler(.allow)
        } else {
            // mailto:, tel:, app links: their own apps (only for manual browsing, never during background automation).
            decisionHandler(.cancel)
            if navigationAction.navigationType == .linkActivated && activeAutomationCount == 0 && webView.window != nil {
                NSWorkspace.shared.open(url)
            }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        // A file the server sends as an attachment is saved even when the browser could show it.
        let disposition = (navigationResponse.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased() ?? ""
        let attachment = disposition.trimmingCharacters(in: .whitespaces).hasPrefix("attachment")
        decisionHandler(attachment || !(navigationResponse.canShowMIMEType || !navigationResponse.isForMainFrame) ? .download : .allow)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        agentFrames.reset()
        loadError = nil
        failedURL = nil
        fillOffer = nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        notifications?.pageChanged()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        report(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        report(error)
    }

    private func report(_ error: Error) {
        let error = error as NSError
        // A new navigation replaced this one, or a download took it over.
        if error.code == NSURLErrorCancelled || (error.domain == "WebKitErrorDomain" && error.code == 102) { return }
        failedURL = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? url
        if let host = failedURL?.host, BrowserAddress.isLocal(host), error.code == NSURLErrorCannotConnectToHost {
            let port = failedURL?.port.map { ":\($0)" } ?? ""
            loadError = "Nothing is answering at \(host)\(port). Is the development server running?"
        } else {
            loadError = error.localizedDescription
        }
    }

    /// Development servers on this machine often use self-signed certificates.
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping @MainActor (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           BrowserAddress.isLocal(challenge.protectionSpace.host), let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.shouldPerformDownload {
            webView.startDownload(using: navigationAction.request) { [weak self] download in download.delegate = self }
            return nil
        }
        let cause = resolveOpenCause(for: navigationAction)
        // A script's popup (sign-in) stays a window linked to its page; links open as tabs.
        if BrowserPopup.isPopup(windowFeatures) {
            let popup = BrowserPopup(configuration: configuration, features: windowFeatures) { [weak self] prompt, frame in
                self?.channelAnswer(to: prompt, from: frame)
            }
            let popupID = popup.id
            popup.onClose = { [weak self] closed in self?.handlePopupClosed(closed) }
            popups.append(popup)
            if cause == .automated {
                deferredPopupSequence += 1
                unavailablePopupNotice = nil
                pendingPopups.append(PendingPopupInfo(id: popupID, url: navigationAction.request.url, title: "", isAvailable: true))
                popup.onMetadataChange = { [weak self] changed in self?.updatePendingPopupMetadata(changed) }
                // Keep hidden while preserving window.opener until the user explicitly opens it (DEC-002).
            } else {
                popup.show()
            }
            return popup.webView
        }
        if let url = navigationAction.request.url {
            if let host { host.browserSession(self, openInNewTab: url, activate: cause == .manual) } else { load(url) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor (String?) -> Void) {
        let prefix = "__mv_cause_\(provenanceToken):"
        if prompt.hasPrefix(prefix) {
            let value = String(prompt.dropFirst(prefix.count))
            if value == "auto" { pendingOpenCause = (.automated, Date()) }
            else if value == "manual" { pendingOpenCause = (.manual, Date()) }
            completionHandler("")
            return
        }
        if let answer = channelAnswer(to: prompt, from: frame) {
            completionHandler(answer)
            return
        }
        if agentControlled {
            agentDialogs.append("prompt: " + prompt)
            completionHandler(defaultText)
            return
        }
        completionHandler(nil)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
        if agentControlled {
            agentDialogs.append("alert: " + message)
            completionHandler()
            return
        }
        prompts.inform(frame.request.url?.host ?? "Page", message)
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
        if agentControlled {
            agentDialogs.append("confirm (answered OK): " + message)
            completionHandler(true)
            return
        }
        let question = UserPrompt(title: frame.request.url?.host ?? "Page", detail: message, buttons: ["OK", "Cancel"])
        completionHandler(prompts.confirm(question, proceedingWith: 0))
    }

    /// The answer to a `prompt` that is no question to the person but a script of the tab asking the tab, synchronously: the
    /// page's permission to show notifications (`BrowserNotificationScript`). nil for every other prompt.
    func channelAnswer(to prompt: String, from frame: WKFrameInfo) -> String? {
        guard let notifications, prompt == BrowserNotificationScript.channel(token: provenanceToken) + "permission" else { return nil }
        return notifications.permission(for: frame.securityOrigin)
    }

    /// A page's camera or microphone request (BUG-158). A page the person is looking at gets WebKit's own question, which
    /// names the site and the devices; a page an agent is driving, or one that is not on screen, is refused without one.
    static func mediaCaptureDecision(automating: Bool, onScreen: Bool) -> WKPermissionDecision {
        automating || !onScreen ? .deny : .prompt
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        let automating = activeAutomationCount > 0 || backgroundAutomationCount > 0
        decisionHandler(Self.mediaCaptureDecision(automating: automating, onScreen: webView.window?.isVisible == true))
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        if backgroundAutomationCount > 0 || (activeAutomationCount > 0 && webView.window == nil) {
            blockedOpenPanelDuringAutomation = true
            completionHandler(nil)
            return
        }
        // The person is asked through the tab's prompter (`AR-22`): the app shows its panel, a QA player gives its built-in picture.
        completionHandler(prompts.chooseFiles(allowsMultiple: parameters.allowsMultipleSelection, allowsDirectories: parameters.allowsDirectories))
    }
}

extension BrowserSession: WKDownloadDelegate {
    /// Downloads go to ~/Downloads under the suggested name, never over an existing file.
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping @MainActor (URL?) -> Void) {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let target = BrowserDownloads.freeURL(in: folder, suggestedName: suggestedFilename) { FileManager.default.fileExists(atPath: $0.path) }
        downloadTargets[ObjectIdentifier(download)] = target
        self.download = .running(target.lastPathComponent)
        completionHandler(target)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let target = downloadTargets.removeValue(forKey: ObjectIdentifier(download)) else { return }
        self.download = .finished(target)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let name = downloadTargets.removeValue(forKey: ObjectIdentifier(download))?.lastPathComponent ?? "the file"
        self.download = .failed("Could not download \(name): \(error.localizedDescription)")
    }
}
