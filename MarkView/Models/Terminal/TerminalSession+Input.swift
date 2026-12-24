import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What goes into the terminal (keys, pastes, its size) and what is read off its screen.
extension TerminalSession {
    // MARK: - Input and output

    /// Keystrokes or text into the terminal, as if typed. Text longer than the PTY takes at
    /// once is sent as the program reads it (`PTYWriter`), never cut off.
    func write(_ text: String) {
        if let connection { connection.write(text); return }
        input?.write(Data(text.utf8))
    }

    /// A line the person sends while the assistant here waits for an answer is that answer (DEC-008).
    func answerQuestion(typing input: String) {
        guard let line = typedLine.take(input), let question = AssistantQuestions.shared.pending(of: askerID) else { return }
        AssistantQuestions.shared.answer(question.id, with: line.text, in: .conversation)
    }

    /// Insert text as a paste: full-screen programs (claude, codex) take it as one block,
    /// newlines included, without running it. `submit` presses Enter afterwards.
    func paste(_ text: String, submit: Bool = false) {
        pasteInBackground(text, submit: submit)
        focus()
    }

    /// The same paste without taking the keyboard: for a line MarkView types on its own while the person works elsewhere
    /// (Cockpit's request for a report, DEC-041).
    func pasteInBackground(_ text: String, submit: Bool = false) {
        write("\u{1b}[200~" + text + "\u{1b}[201~")
        if submit {
            // Give the program a moment to take the paste before Enter.
            // task: Enter 0.25 s after a paste so the program takes it first; weak self, writes to this session only
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.write("\r") }
        }
    }

    /// Paste of something that is not text: files copied in Finder are typed as their paths;
    /// an image (a screenshot) is saved as a PNG and its path typed. Claude Code and Codex
    /// attach an image given by its path.
    func pasteClipboardFiles(from pasteboard: NSPasteboard = .general) {
        let paths = clipboardPaths(on: pasteboard)
        guard !paths.isEmpty else { return }
        // Escaped the way Terminal does for a dropped file.
        let escaped = paths.map { path in
            path.reduce(into: "") { out, character in
                if " '\"()[]{}&;$`!*?<>|#~\\".contains(character) { out.append("\\") }
                out.append(character)
            }
        }
        paste(escaped.joined(separator: " "))
    }

    private func clipboardPaths(on pasteboard: NSPasteboard) -> [String] {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            return urls.map(\.path)
        }
        guard let image = NSImage(pasteboard: pasteboard), let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return [] }
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MarkView/pasted-images", isDirectory: true)
        let file = folder.appendingPathComponent("image-\(Int(Date().timeIntervalSince1970 * 1000)).png")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try AtomicFile.write(png, to: file)
        } catch {
            AppLog.app.error("Pasted image not saved: \(error.localizedDescription, privacy: .private)")
            return []
        }
        return [file.path]
    }

    /// Like `paste`, but only once the terminal is ready for it: the shell is running, the
    /// startup command (the assistant; Claude updates itself first) has been typed, and the
    /// output has been quiet for 2 s — the assistant waits at its prompt. After 45 s it is
    /// pasted anyway. A session that is already up gets it at once.
    func pasteWhenReady(_ text: String, submit: Bool) {
        pendingPastes.append((text, submit, Date()))
        deliverPendingPastes()
        guard !pendingPastes.isEmpty, !PollingScheduler.app.keys.contains(pasteKey) else { return }
        let key = pasteKey
        PollingScheduler.app.every(0.5, key: key, pausesWhenHidden: false) { [weak self] in
            guard let self else { PollingScheduler.app.stop(key: key); return }
            self.deliverPendingPastes()
        }
    }

    /// A prompt is waiting for the terminal to be ready for it.
    var hasPendingPaste: Bool { !pendingPastes.isEmpty }

    /// The terminal is back at its shell: no program started from it is in the foreground. nil while that says nothing:
    /// a terminal without a local PTY, a start command not typed yet, a prompt still waiting to be pasted.
    var shellInForeground: Bool? {
        guard masterFD >= 0, childPID > 0, !hasPendingPaste, startupSentAt != nil || (startupCommand?.isEmpty ?? true) else { return nil }
        let group = tcgetpgrp(masterFD)
        return group > 0 ? group == childPID : nil
    }

    /// The last `lines` rows of what the terminal shows, scrollback included; nil until its page has loaded
    /// (a terminal that was never shown has no screen yet).
    func screenTail(lines: Int) async -> String? {
        guard pageReady else { return nil }
        guard let script = JS.call("window.mvTail", args: [max(1, min(lines, 400))], ifDefined: true) else { return nil }
        let value = try? await webView.evaluateJavaScript(script)
        return value as? String
    }

    /// The terminal printed something in the last `seconds` (the program in it is working).
    func printed(within seconds: TimeInterval) -> Bool {
        lastOutputAt.map { Date().timeIntervalSince($0) < seconds } ?? false
    }

    private var readyForPaste: Bool {
        guard (masterFD >= 0 || (connection != nil && isRunning)), let startedAt else { return false }
        let now = Date()
        let settled = startupCommand?.isEmpty ?? true
            ? now.timeIntervalSince(startedAt) > 1
            : startupSentAt.map { now.timeIntervalSince($0) > 2 } ?? false
        let quiet = lastOutputAt.map { now.timeIntervalSince($0) > 2 } ?? true
        return settled && quiet
    }

    private func deliverPendingPastes() {
        guard let first = pendingPastes.first else {
            PollingScheduler.app.stop(key: pasteKey)
            return
        }
        guard readyForPaste || Date().timeIntervalSince(first.queued) > 45 else { return }
        let pastes = pendingPastes
        pendingPastes = []
        PollingScheduler.app.stop(key: pasteKey)
        // A batch goes out one prompt every 0.6 s, and a later batch waits for this one.
        let previous = pasteDelivery
        pasteDelivery = Task { [weak self] in
            await previous?.value
            for (index, item) in pastes.enumerated() {
                if index > 0 { try? await Task.sleep(nanoseconds: 600_000_000) }
                guard !Task.isCancelled, let self else { return }
                self.paste(item.text, submit: item.submit)
            }
        }
    }

    func resize(cols: Int, rows: Int) {
        size.ws_col = UInt16(max(2, min(1000, cols)))
        size.ws_row = UInt16(max(2, min(1000, rows)))
        if let connection { connection.resize(cols: Int(size.ws_col), rows: Int(size.ws_row)); return }
        guard masterFD >= 0 else { return }
        var windowSize = size
        _ = ioctl(masterFD, TIOCSWINSZ, &windowSize)
    }

    /// The host uses the same PTY resizing path as its web view; validate network dimensions here.
    func resizeForConnection(cols: Int, rows: Int) { resize(cols: cols, rows: rows) }

    /// Preserve UTF-8 and terminal escape bytes across network chunk boundaries.
    func writeBytesForConnection(_ data: Data) { input?.write(data) }
}
