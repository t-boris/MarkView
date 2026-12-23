import SwiftUI
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The window's notifications the editor answers. NotificationCenter delivers these callbacks on the main queue. Extract
/// value data before entering the main actor; no Notification or mutable userInfo crosses the boundary.
extension EditorView.Coordinator {
    func observeWindowNotifications() {
        observePDFExport()
        observeScrollToHeading()
        observeRevealCodeLine()
        observeRevealStructure()
        observeCodeNavigation()
        observeScrollToText()
    }

    /// Whether a notification scoped to `scope` is meant for this editor's window.
    private func isAddressed(to scope: ObjectIdentifier?) -> Bool {
        parent.window.map({ scope == ObjectIdentifier($0) }) == true
    }

    private func observePDFExport() {
        notificationObservers.observe(.performPDFExport) { [weak self] notification in
            let scope = notification.userInfo?[Notification.workspaceKey] as? ObjectIdentifier
            let fileName = notification.object as? String ?? "document.pdf"
            MainActor.assumeIsolated {
                guard let self, self.isAddressed(to: scope) else { return }
                self.exportPDF(fileName: fileName)
            }
        }
    }

    private func observeScrollToHeading() {
        notificationObservers.observe(.scrollToHeading) { [weak self] notification in
            let scope = notification.userInfo?[Notification.workspaceKey] as? ObjectIdentifier
            let headingID = notification.object as? String
            MainActor.assumeIsolated {
                guard let self, self.isAddressed(to: scope),
                      let headingID else { return }
                self.scrollToHeading(headingID)
            }
        }
    }

    private func observeRevealCodeLine() {
        notificationObservers.observe(.revealCodeLine) { [weak self] notification in
            let scope = notification.userInfo?[Notification.workspaceKey] as? ObjectIdentifier
            let url = notification.userInfo?["url"] as? URL
            let line = notification.userInfo?["line"] as? Int
            let endLine = notification.userInfo?["endLine"] as? Int
            MainActor.assumeIsolated {
                guard let self, self.isAddressed(to: scope),
                      let url, let line else { return }
                self.pendingCodeReveal = (url.standardizedFileURL, line, endLine)
                self.applyPendingCodeReveal()
            }
        }
    }

    private func observeRevealStructure() {
        notificationObservers.observe(.revealStructure) { [weak self] notification in
            let scope = notification.userInfo?[Notification.workspaceKey] as? ObjectIdentifier
            let url = (notification.userInfo?["url"] as? URL)?.standardizedFileURL
            let path = notification.userInfo?["path"] as? String
            let line = notification.userInfo?["line"] as? Int
            MainActor.assumeIsolated {
                guard let self, self.isAddressed(to: scope),
                      let webView = self.webView, let url, url == self.currentLineRevealURL,
                      let path, let line else { return }
                self.bridge.revealStructure(pathJSON: path, line: line, in: webView)
            }
        }
    }

    private func observeCodeNavigation() {
        notificationObservers.observe(.codeNavEvent) { [weak self] notification in
            let source = notification.object.map { ObjectIdentifier($0 as AnyObject) }
            let url = notification.userInfo?["url"] as? URL
            let json = notification.userInfo?["json"] as? String
            MainActor.assumeIsolated {
                guard let self, source == ObjectIdentifier(self.parent.codeXRay.codeNav),
                      let webView = self.webView, let url, url == self.currentCodeURL,
                      let json else { return }
                self.bridge.sendCodeNavEvent(json, in: webView)
            }
        }
    }

    private func observeScrollToText() {
        notificationObservers.observe(.scrollToText) { [weak self] notification in
            let scope = notification.userInfo?[Notification.workspaceKey] as? ObjectIdentifier
            let text = notification.object as? String
            let heading = notification.userInfo?["heading"] as? Bool ?? false
            MainActor.assumeIsolated {
                guard let self, self.isAddressed(to: scope),
                      let text else { return }
                self.scrollToText(text, heading: heading)
            }
        }
    }
}
