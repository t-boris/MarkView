import AppKit
import Foundation
import os
#if canImport(MarkViewCore)
import MarkViewCore
#endif
import WebKit

// MarkView's own WebKit view as the replay browser: an off-screen window with a non-persistent session.

@MainActor
final class QARegressionWebKitDriver: QARegressionBrowserDriver {
    nonisolated var backendName: String { "MarkView WebKit" }

    var actionTimeout: TimeInterval = 3.0
    var assertionTimeout: TimeInterval = 1.0


    let session: BrowserSession
    private let window: NSWindow
    private var animationsDisabledInstalled = false
    private(set) var closed = false

    init() {
        session = BrowserSession(url: nil, dataStore: .nonPersistent(), extraHandlers: [], prompts: QAPlayerPrompts())
        let size = NSSize(width: 1280, height: 800)
        window = QAWebWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.transient, .ignoresCycle, .stationary]
        let web = session.webView
        web.frame = NSRect(origin: .zero, size: size)
        web.autoresizingMask = [.width, .height]
        window.contentView = web
        window.orderBack(nil)
    }

    func configure(rendering: QARenderingSettings, faults: [QAFault]) async throws {
        guard !closed else { throw QARegressionReplayError.driverClosed }

        let size = NSSize(width: max(100, rendering.viewportWidth), height: max(100, rendering.viewportHeight))
        window.setFrame(NSRect(x: -30000, y: -30000, width: size.width, height: size.height), display: false)
        session.webView.frame = NSRect(origin: .zero, size: size)
        window.appearance = NSAppearance(named: rendering.colorScheme == "dark" ? .darkAqua : .aqua)


        if rendering.animations == "disabled" && !animationsDisabledInstalled {
            animationsDisabledInstalled = true
            await install(QARegressionDriverScript.disableAnimations, mainFrameOnly: false)
        }

        if !faults.isEmpty {
            guard let source = QAWebActor.faultScript(faults) else {
                throw QARegressionReplayError.driverError("Network fault rules could not be encoded.")
            }
            await install(source, mainFrameOnly: true)
        }
    }

    /// Adds `source` to every page loaded from now on and runs it in the page already shown.
    private func install(_ source: String, mainFrameOnly: Bool) async {
        session.webView.configuration.userContentController.addUserScript(WKUserScript(
            source: source,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: mainFrameOnly,
            in: .page
        ))
        guard session.webView.url != nil else { return }
        do {
            _ = try await session.webView.callAsyncJavaScript(source, arguments: [:], in: nil, contentWorld: .page)
        } catch {
            // The replay goes on: the user script added above applies to the pages the steps load.
            AppLog.browser.error("Could not run a replay script in the loaded page: \(error.localizedDescription)")
        }
    }

    func close() async {
        guard !closed else { return }
        closed = true
        session.close()
        let web = session.webView
        web.navigationDelegate = nil
        web.uiDelegate = nil
        window.contentView = nil
        window.close()
    }
}

struct QARegressionWebKitDriverFactory: QARegressionBrowserDriverFactory {
    func makeDriver() async throws -> any QARegressionBrowserDriver {
        await MainActor.run {
            QARegressionWebKitDriver()
        }
    }
}
