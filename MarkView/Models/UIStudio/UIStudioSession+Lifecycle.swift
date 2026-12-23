import AppKit
import Foundation
import WebKit

/// The session's state, and closing it (REQ-006).
extension StudioSession {
    /// Closes the session (REQ-006, AC-18): cancels the work in progress, removes the page, its handlers and storage, and
    /// stops the development server only when the session started it.
    func close() async {
        guard !closed else { return }
        closed = true
        workStore.cancelPartTasks()
        startTask?.cancel()
        screenTask?.cancel()
        reviewTask?.cancel()
        preparation.cancelEverything()
        mapping.close()
        resumeLoadWaiters(false)
        webView.stopLoading()
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.removeAllScriptMessageHandlers()
        controller.removeAllContentRuleLists()
        if let ruleListID { StudioConnectionPolicy.remove(identifier: ruleListID) }
        webView.loadHTMLString("", baseURL: nil)
        await webView.configuration.websiteDataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        await stopOwnedServer()
        server = nil
        gateway?.close()
        gateway = nil
        gatewayStreams?.cancel()
        requestPath.channels.closeAll()
        if let folder = clockFile?.deletingLastPathComponent() {
            await Task.detached { try? FileManager.default.removeItem(at: folder) }.value
        }
        set(.stopped, ownsServer ? "The development server MarkView started was stopped." : "Closed. The development server was already running and was left running.")
        sessionLog.seal()
    }

    private static var terminationObserver: NSObjectProtocol?

    /// Development servers a session started do not outlive MarkView.
    static func registerTermination() {
        guard terminationObserver == nil else { return }
        terminationObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                                                     queue: nil) { _ in StudioDevServer.stopAllNow() }
    }

    func set(_ state: StudioSessionState, _ detail: String) {
        // The log gets a failure each time it is different, a degradation when it begins, and the way back to ready.
        if (state == .failed && (self.state != .failed || detail != stateDetail)) || (state == .degraded && self.state != .degraded) {
            sessionLog.add(.notice, problem: true, "\(state.title): \(detail)")
        } else if state == .ready, [.failed, .degraded].contains(self.state) {
            sessionLog.add(.notice, "\(state.title): \(detail)")
        }
        self.state = state
        stateDetail = detail
    }
}
