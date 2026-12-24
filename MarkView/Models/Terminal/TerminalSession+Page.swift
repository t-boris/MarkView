import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The terminal's web view: its messages, links, dictation and appearance.
extension TerminalSession {
    typealias LinkDirectoryProbe = (foreground: pid_t, shell: pid_t, fallback: URL)

    // MARK: - Web view

    func makeWebView() -> WKWebView {
        let configuration = WebHost.makeConfiguration(content: .init(
            handlers: [.message("terminal", messages)],
            userScripts: [
                // `mvBridge.send` in the page validates every message against the contract (AR-28).
                messages.contract.userScript,
                // The first fit already uses the current scale, so the PTY starts with the final grid.
                // The first paint already has the window's theme (the page is created lazily, after the host applied it).
                WKUserScript(
                    source: "window.mvFontScale = \(Double(fontScale)); window.mvOperation = \(operationCommand != nil); \(themeFirstPaint)",
                    injectionTime: .atDocumentStart, forMainFrameOnly: true),
            ]))
        let view = WebHost.makeWebView(configuration: configuration)
        if let page = Self.pageURL {
            view.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }
        return view
    }

    func registerMessageHandlers() {
        messages.on(TerminalMessage.Ready.self) { [weak self] message in
            guard let self else { return }
            pageReady = true
            resize(cols: message.payload.cols, rows: message.payload.rows)
            if let themeArguments { callPage("window.mvSetTheme", themeArguments.list) }
            applyFontScale()
            if masterFD < 0 && (operationCommand == nil || !operationStartedOnce) { start() }
            else { flush() }
            if outputDropped { callPage("window.mvDropped") }
        }
        messages.on(TerminalMessage.Input.self) { [weak self] message in
            guard let self, isRunning else { return }
            write(message.payload.data)
            answerQuestion(typing: message.payload.data)
        }
        messages.on(TerminalMessage.Resize.self) { [weak self] message in
            self?.resize(cols: message.payload.cols, rows: message.payload.rows)
        }
        messages.on(TerminalMessage.PasteFiles.self) { [weak self] _ in
            self?.pasteClipboardFiles()
        }
        messages.on(TerminalMessage.Link.self) { [weak self] message in
            self?.activateLink(message.payload.url)
        }
        messages.on(TerminalMessage.ResolveLinks.self) { [weak self] message in
            self?.resolveLinks(message.payload.paths, request: message.payload.request)
        }
    }

    private var linkDirectoryProbe: LinkDirectoryProbe {
        (masterFD >= 0 ? tcgetpgrp(masterFD) : 0, childPID, directory)
    }

    private func resolveLinks(_ paths: [String], request: Int) {
        let probe = linkDirectoryProbe
        tasks.store(Task {
            let valid = await Task.detached(priority: .userInitiated) { Self.filePaths(among: paths, probe: probe) }.value
            guard !Task.isCancelled, let script = JS.call("window.mvResolvedLinks", args: [request, valid], ifDefined: true) else { return }
            do {
                _ = try await webView.evaluateJavaScript(script)
            } catch {
                // The page keeps those paths as plain text.
                AppLog.bridge.debug("terminal links not marked: \(error.localizedDescription, privacy: .private)")
            }
        }, for: "resolve-links:\(request)")
    }

    /// The candidates that name an existing file, seen from the terminal's working directory.
    private nonisolated static func filePaths(among paths: [String], probe: LinkDirectoryProbe) -> [String] {
        let cwd = TerminalLink.workingDirectory(foregroundPID: probe.foreground, shellPID: probe.shell, fallback: probe.fallback)
        return paths.filter {
            if case .file = TerminalLink.resolve($0, directory: cwd) { return true }
            return false
        }
    }

    /// Shared by regex URLs, OSC 8 hyperlinks and detected local paths.
    func activateLink(_ text: String) {
        let probe = linkDirectoryProbe
        // Every followed link has a key of its own: two clicks are two links.
        tasks.store(Task {
            let target = await Task.detached(priority: .userInitiated) {
                let cwd = TerminalLink.workingDirectory(foregroundPID: probe.foreground, shellPID: probe.shell, fallback: probe.fallback)
                return TerminalLink.resolve(text, directory: cwd)
            }.value
            switch target {
            case .web(let url):
                if let links, TerminalBrowserBridge.isEnabled,
                   ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                    links.openInAppBrowser(url)
                } else {
                    openExternalURL(url)
                }
            case .file(let url, let line):
                if FileType.isOpenable(url), let links { links.openFile(url, line: line, endLine: nil) }
                else { openExternalURL(url) }
            case nil: break
            }
        }, for: "open-link:\(UUID().uuidString)")
    }

    /// The person stopped the dictation: the recording is transcribed and the text typed at the prompt. A failure stays in
    /// `dictation.error`; a transcript without words calls `nothingHeard`, so the view can tell the person why that may be.
    func startFinishingDictation(nothingHeard: @escaping () -> Void) {
        transcribing = true
        tasks.store(Task { [weak self] in
            guard let self else { return }
            let text = await dictation.stopRecording()
            transcribing = false
            guard let text else { return }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { nothingHeard() } else { paste(text) }
        }, for: "dictation")
    }

    /// `arguments` and `firstPaint` are `WindowTheme.webArguments` and `WindowTheme.firstPaintScript`.
    func applyTheme(arguments: WebThemeArguments, firstPaint: String) {
        themeArguments = arguments
        themeFirstPaint = firstPaint
        guard pageReady else { return }
        callPage("window.mvSetTheme", arguments.list)
    }

    /// Calls a function of the terminal page when it has defined it (`JS.call`: the arguments are JSON, never script text).
    func callPage(_ function: String, _ args: [Any] = []) {
        guard let script = JS.call(function, args: args, ifDefined: true) else { return }
        webView.evaluateJavaScript(script)
    }

    func setFontScale(_ scale: CGFloat) {
        guard scale != fontScale else { return }
        fontScale = scale
        applyFontScale()
    }

    /// The page refits and posts `resize` when the grid changes, which resizes the PTY.
    func applyFontScale() {
        guard pageReady else { return }
        callPage("window.mvSetFontScale", [Double(fontScale)])
    }

    func refit() {
        // The page may finish loading while its web view is still offscreen. Refitting
        // after attachment must also bootstrap the first `ready` message.
        callPage("window.mvRefit")
    }

    func focus() {
        webView.window?.makeFirstResponder(webView)
        callPage("window.mvFocus")
    }
}
