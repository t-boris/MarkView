import Foundation
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Output on its way from the process to the page.
extension TerminalSession {
    // MARK: - Output

    /// Output to the page, batched per frame; the startup command goes in once the
    /// shell has printed its prompt.
    func deliver(_ data: Data) {
        pendingOutput.append(data)
        outputSubject.send(data)
        if operationCommand != nil && pendingOutput.count > 16_000_000 {
            pendingOutput.removeFirst(pendingOutput.count - 8_000_000)
            outputDropped = true
            if pageReady { callPage("window.mvDropped") }
        }
        lastOutputAt = Date()
        if !startupSent, let command = resumeCommand ?? startupCommand, !command.isEmpty {
            startupSent = true
            resumeCommand = nil
            // task: types the startup command 0.4 s after the shell is up; weak self, writes to this session only
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.write(command + "\r")
                self?.startupSentAt = Date()
            }
        }
        guard pageReady, !flushScheduled else { return }
        flushScheduled = true
        // task: coalesces output into one flush per frame; flushScheduled keeps it to one pending hop
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in self?.flush() }
    }

    func flush() {
        flushScheduled = false
        guard pageReady, !pendingOutput.isEmpty else {
            finishOutputDisplayIfReady()
            return
        }
        let count = min(pendingOutput.count, 32_768)
        let chunk = pendingOutput.prefix(count).base64EncodedString()
        pendingOutput.removeFirst(count)
        guard let script = JS.call("window.mvWrite", args: [chunk]) else { return }
        outputEvaluationsInFlight += 1
        webView.evaluateJavaScript(script) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.outputEvaluationsInFlight -= 1
                self.finishOutputDisplayIfReady()
            }
        }
        if !pendingOutput.isEmpty {
            flushScheduled = true
            // task: the next frame's flush; flushScheduled keeps it to one pending hop
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in self?.flush() }
        }
    }

    func finishOutputDisplayIfReady() {
        guard pageReady, pendingOutput.isEmpty, outputEvaluationsInFlight == 0,
              let code = exitMarkerPending else { return }
        exitMarkerPending = nil
        callPage("window.mvExited", [Int(code)])
    }
}
