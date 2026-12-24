import Foundation
import AppKit
import Darwin
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// The agent's view of the window's browser tabs: the tabs it opens stay in the background.
@MainActor private func backgroundAgentTabs(of window: WorkspaceManager) -> BrowserAgentTabs {
    let host = window.browser
    let browserTabs = BrowserAgentTabs(
        tabs: { [weak host] in host?.sessions ?? [] },
        active: { [weak window] in
            guard let window, window.tabs.openTabs.indices.contains(window.tabs.activeTabIndex),
                  case .browser(let s) = window.tabs.openTabs[window.tabs.activeTabIndex].kind else { return nil }
            return s
        },
        open: { [weak host] url, name in
            guard let host else { return BrowserSession(url: url, prompts: NoPrompts()) }
            let session = host.open(url, activate: false)
            if let name { session.agentName = name }
            return session
        })
    return browserTabs
}

/// A window of its own with a text field, standing for the person typing beside the browser.
@MainActor private func typingWindow() -> (window: NSWindow, container: NSView, input: NSTextField) {
    let nsWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
    nsWindow.isReleasedWhenClosed = false
    let container = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    let userInput = NSTextField(frame: NSRect(x: 20, y: 20, width: 300, height: 24))
    container.addSubview(userInput)
    nsWindow.contentView = container
    return (nsWindow, container, userInput)
}

/// Waits up to five seconds for the tab's page to have `title`.
@MainActor private func waitForTitle(_ title: String, of session: BrowserSession) async throws {
    for _ in 0..<500 where session.webView.title != title {
        try await Task.sleep(nanoseconds: 10_000_000)
    }
}

/// Waits up to six seconds for the host to have a second tab.
@MainActor private func waitForSecondTab(of host: BrowserHost) async throws {
    for _ in 0..<300 where host.sessions.count < 2 {
        try await Task.sleep(nanoseconds: 20_000_000)
    }
}

/// A real mouse click in the middle of the element, as a person makes it.
@MainActor private func clickByMouse(elementID: String, in webView: WKWebView, window nsWindow: NSWindow) async throws {
    let rawRect = try await webView.callAsyncJavaScript(
        "const r = document.getElementById('\(elementID)').getBoundingClientRect(); return JSON.stringify({x: r.left + r.width/2, y: r.top + r.height/2});",
        arguments: [:], in: nil, contentWorld: .page) as? String
    let rectJSON = try XCTUnwrap(rawRect)
    let coords = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(rectJSON.utf8)) as? [String: Double])
    let cssPoint = CGPoint(x: coords["x"] ?? 100, y: coords["y"] ?? 60)
    let localPoint = CGPoint(x: cssPoint.x, y: webView.isFlipped ? cssPoint.y : webView.bounds.height - cssPoint.y)
    let winPoint = webView.convert(localPoint, to: nil)
    let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: winPoint, modifierFlags: [],
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: nsWindow.windowNumber,
                                                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: winPoint, modifierFlags: [],
                                              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: nsWindow.windowNumber,
                                              context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
    webView.mouseDown(with: down)
    webView.mouseUp(with: up)
}

extension EditorHostTests {
    /// AC1, AC2, AC3, AC4 (foreground errors): Background browser tools interact with named tabs while
    /// preserving active tab selection, workspace area, panel visibility, and keyboard focus (even when
    /// the targeted browser tab is mounted in the same window beside the user's focused text input).
    @MainActor func testBackgroundAutomationPreservesFocusAndExplainsForegroundOps() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-bg-focus-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pageURL = root.appendingPathComponent("bg-app.html")
        try """
        <!doctype html><html><head><title>BG App</title></head><body>
          <input id="note" type="text" placeholder="Note">
          <button id="apply" onclick="document.getElementById('out').textContent='Applied:' + document.getElementById('note').value">Apply</button>
          <input id="picker" type="file">
          <p id="out">Waiting</p>
        </body></html>
        """.write(to: pageURL, atomically: true, encoding: .utf8)

        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let host = window.browser
        let browserTabs = backgroundAgentTabs(of: window)
        defer { window.composition.close() }

        // User has a document tab open and focused in a real NSWindow text field (simulating Copilot/editor typing).
        let docURL = root.appendingPathComponent("README.md")
        try "# Doc\n".write(to: docURL, atomically: true, encoding: .utf8)
        window.tabs.appendTab(OpenTab(url: docURL, content: "# Doc\n", originalContent: "# Doc\n"), activate: true)
        window.layout.workspaceArea = .work
        window.chrome.showCenter = false

        let (nsWindow, container, userInput) = typingWindow()
        nsWindow.makeFirstResponder(userInput)
        let editorResponder = nsWindow.firstResponder
        defer { nsWindow.close() }

        // AC1: open_tab with URL keeps document tab selected, layout/chrome unchanged, and focus untouched.
        let opened = await browserTabs.run("browser_open_tab", ["url": pageURL.absoluteString, "name": "WorkBg"])
        XCTAssertFalse(opened.isError, opened.text)
        XCTAssertTrue(opened.text.contains("WorkBg"))
        XCTAssertEqual(window.tabs.activeTabIndex, 0)
        XCTAssertEqual(window.layout.workspaceArea, .work)
        XCTAssertFalse(window.chrome.showCenter)
        XCTAssertTrue(nsWindow.firstResponder === editorResponder)

        let bgSession = try XCTUnwrap(host.sessions.first { $0.agentName == "WorkBg" })
        try await waitForTitle("BG App", of: bgSession)

        await assertUnmountedTabIsUsable(browserTabs)
        await assertForegroundOnlyToolsExplain(browserTabs, window: window, nsWindow: nsWindow, responder: editorResponder)

        // AC2/AC3: Even when WorkBg IS mounted in the same window alongside the user's focused input (e.g. Copilot),
        // background browser_click/browser_type/browser_press_key MUST NOT steal firstResponder.
        bgSession.webView.frame = NSRect(x: 20, y: 80, width: 760, height: 480)
        container.addSubview(bgSession.webView)
        await assertMountedTabKeepsTheFocus(browserTabs, nsWindow: nsWindow, userInput: userInput)

        // Pending tool call never overrides a later user tab selection.
        let waitTask = Task { await browserTabs.run("browser_wait_for", ["tab": "WorkBg", "timeout_ms": 300]) }
        try await Task.sleep(nanoseconds: 50_000_000)
        window.tabs.activeTabIndex = 0
        _ = await waitTask.value
        XCTAssertEqual(window.tabs.activeTabIndex, 0, "Completing a pending tool call must preserve the user's later tab selection")
    }

    // AC2: snapshot, type, click, press_key work in unmounted background tab with full visible text and elements.
    @MainActor private func assertUnmountedTabIsUsable(_ browserTabs: BrowserAgentTabs) async {
        let snap = await browserTabs.run("browser_snapshot", ["tab": "WorkBg"])
        XCTAssertFalse(snap.isError, snap.text)
        XCTAssertTrue(snap.text.contains("BG App"))
        XCTAssertTrue(snap.text.contains("Waiting"), "Unmounted background tab must report visible text")
        XCTAssertTrue(snap.text.contains("Apply"), "Unmounted background tab must report interactive elements")

        let typed = await browserTabs.run("browser_type", ["tab": "WorkBg", "selector": "#note", "value": "hello"])
        XCTAssertFalse(typed.isError, typed.text)
        let clicked = await browserTabs.run("browser_click", ["tab": "WorkBg", "selector": "#apply"])
        XCTAssertFalse(clicked.isError, clicked.text)
        let afterSnap = await browserTabs.run("browser_snapshot", ["tab": "WorkBg"])
        XCTAssertTrue(afterSnap.text.contains("Applied:hello"), afterSnap.text)
    }

    // AC4: foreground-only screenshot & file input return actionable guidance without changing tab or focus.
    @MainActor private func assertForegroundOnlyToolsExplain(_ browserTabs: BrowserAgentTabs, window: WorkspaceManager, nsWindow: NSWindow,
                                                             responder editorResponder: NSResponder?) async {
        let shot = await browserTabs.run("browser_screenshot", ["tab": "WorkBg"])
        XCTAssertTrue(shot.isError)
        XCTAssertTrue(shot.text.contains("WorkBg") && shot.text.contains("Select tab WorkBg"), shot.text)
        let fileClick = await browserTabs.run("browser_click", ["tab": "WorkBg", "selector": "#picker"])
        XCTAssertTrue(fileClick.isError)
        XCTAssertTrue(fileClick.text.contains("WorkBg") && fileClick.text.contains("manually"), fileClick.text)
        XCTAssertEqual(window.tabs.activeTabIndex, 0)
        XCTAssertTrue(nsWindow.firstResponder === editorResponder)
    }

    @MainActor private func assertMountedTabKeepsTheFocus(_ browserTabs: BrowserAgentTabs, nsWindow: NSWindow, userInput: NSTextField) async {
        nsWindow.makeFirstResponder(userInput)
        let focusedBefore = nsWindow.firstResponder
        _ = await browserTabs.run("browser_type", ["tab": "WorkBg", "selector": "#note", "value": "mounted"])
        _ = await browserTabs.run("browser_click", ["tab": "WorkBg", "selector": "#apply"])
        _ = await browserTabs.run("browser_press_key", ["tab": "WorkBg", "key": "Tab"])
        XCTAssertTrue(nsWindow.firstResponder === focusedBefore, "Automated actions on a visible tab must not steal keyboard focus: \(type(of: focusedBefore as Any)) -> \(type(of: nsWindow.firstResponder as Any))")
    }

    /// AC4 + DEC-001: A delayed new-tab request caused by an automated page action opens in the background
    /// even after the initiating tool returns and the user selects the originating tab, preserving selection and focus.
    @MainActor func testDelayedAutomatedNewTabOpensInBackgroundAfterUserSelectsOriginatingTab() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-bg-delayed-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let originURL = try writeDelayedOpenPages(in: root)

        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let host = window.browser
        let browserTabs = backgroundAgentTabs(of: window)
        defer { window.composition.close() }

        let opened = await browserTabs.run("browser_open_tab", ["url": originURL.absoluteString, "name": "Origin"])
        XCTAssertFalse(opened.isError, opened.text)
        let origin = try XCTUnwrap(host.sessions.first)
        try await waitForTitle("Origin Page", of: origin)

        // Mount originating tab alongside a focused input and fire the automated click.
        let (nsWindow, container, userInput) = typingWindow()
        origin.webView.frame = NSRect(x: 20, y: 60, width: 760, height: 500)
        container.addSubview(origin.webView)
        nsWindow.makeFirstResponder(userInput)
        let focusedBefore = nsWindow.firstResponder
        defer { nsWindow.close() }

        // User selects the originating tab BEFORE the delayed automated new-tab request arrives.
        window.tabs.activeTabIndex = 0
        let clickReply = await browserTabs.run("browser_click", ["tab": "Origin", "selector": "#delayed-open"])
        XCTAssertFalse(clickReply.isError, clickReply.text)
        // Tool has returned; ensure the user's originating tab is still selected and userInput stays focused.
        window.tabs.activeTabIndex = 0
        XCTAssertTrue(nsWindow.firstResponder === focusedBefore, "after click: \(type(of: focusedBefore as Any)) -> \(type(of: nsWindow.firstResponder as Any))")

        try await waitForSecondTab(of: host)
        XCTAssertEqual(host.sessions.count, 2, "Delayed automated window.open must create a new tab")
        XCTAssertEqual(host.sessions.last?.url?.lastPathComponent, "delayed-target.html")
        XCTAssertEqual(window.tabs.activeTabIndex, 0, "Delayed automated new tab must open in the background even after the tool returns and the user selected the originating tab")
        XCTAssertTrue(nsWindow.firstResponder === focusedBefore, "Delayed automated new tab must preserve keyboard focus")
    }

    private func writeDelayedOpenPages(in root: URL) throws -> URL {
        let targetURL = root.appendingPathComponent("delayed-target.html")
        try "<!doctype html><html><head><title>Delayed Destination</title></head><body>Opened later</body></html>".write(to: targetURL, atomically: true, encoding: .utf8)
        let originURL = root.appendingPathComponent("origin.html")
        try """
        <!doctype html><html><head><title>Origin Page</title></head><body>
          <button id="delayed-open">Open Delayed</button>
          <script>
            document.getElementById('delayed-open').addEventListener('click', function () {
              setTimeout(function () { window.open('\(targetURL.absoluteString)', '_blank'); }, 450);
            });
          </script>
        </body></html>
        """.write(to: originURL, atomically: true, encoding: .utf8)
        return originURL
    }

    /// AC6 + DEC-001 (separate test): After automation has used a page, a subsequent manual click on the same page
    /// that opens a new tab follows ordinary foreground browsing behavior and clears agentControlled.
    @MainActor func testManualClickOnSamePageOpensNewTabInForeground() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-bg-manual-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let originURL = try writeManualClickPages(in: root)

        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let host = window.browser
        let browserTabs = backgroundAgentTabs(of: window)
        defer { window.composition.close() }

        _ = await browserTabs.run("browser_open_tab", ["url": originURL.absoluteString, "name": "SharedTab"])
        let origin = try XCTUnwrap(host.sessions.first)
        try await waitForTitle("Manual Origin", of: origin)
        // First, automation runs on this page.
        let autoClick = await browserTabs.run("browser_click", ["tab": "SharedTab", "selector": "#auto-noop"])
        XCTAssertFalse(autoClick.isError, autoClick.text)
        XCTAssertTrue(origin.agentControlled)

        // Now the user selects the tab and manually clicks the target=_blank link on the same page.
        window.tabs.activeTabIndex = 0
        let nsWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                                styleMask: [.titled, .closable], backing: .buffered, defer: false)
        nsWindow.isReleasedWhenClosed = false
        origin.webView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        nsWindow.contentView = origin.webView
        defer { nsWindow.close() }

        try await clickByMouse(elementID: "manual-link", in: origin.webView, window: nsWindow)

        try await waitForSecondTab(of: host)
        XCTAssertEqual(host.sessions.count, 2, "Manual click must open the new tab")
        XCTAssertEqual(host.sessions.last?.url?.lastPathComponent, "manual-target.html")
        XCTAssertEqual(window.tabs.activeTabIndex, 1, "Subsequent manual click on the same page must open in the foreground")
        XCTAssertFalse(origin.agentControlled, "Manual interaction restores ordinary browsing mode on an automation-created tab")
    }

    private func writeManualClickPages(in root: URL) throws -> URL {
        let manualTargetURL = root.appendingPathComponent("manual-target.html")
        try "<!doctype html><html><head><title>Manual Destination</title></head><body>Opened manually</body></html>".write(to: manualTargetURL, atomically: true, encoding: .utf8)
        let originURL = root.appendingPathComponent("manual-origin.html")
        try """
        <!doctype html><html><head><title>Manual Origin</title></head><body style="margin:0;padding:0;">
          <button id="auto-noop" onclick="document.body.dataset.auto='1'">Auto</button>
          <a id="manual-link" href="\(manualTargetURL.absoluteString)" target="_blank" style="display:block;width:300px;height:120px;background:#ccc;">Open Manual Tab</a>
        </body></html>
        """.write(to: originURL, atomically: true, encoding: .utf8)
        return originURL
    }

    /// AC5 + DEC-002: Automated sign-in popups stay hidden while preserving window.opener; the tool names the
    /// originating tab and explains how to open the popup; explicit open shows it; unavailable popup explains manual retry.
    @MainActor func testBackgroundSignInPopupStaysHiddenUntilUserOpensIt() async throws {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-bg-popup-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let originURL = try writeSignInPage(in: root)

        let window = WorkspaceManager(prompts: QAPlayerPrompts(), recentFilesURL: root.appendingPathComponent("recent.json"))
        window.project.fileTree.rootNode = FileNode(url: root, isDirectory: true)
        let host = window.browser
        let browserTabs = backgroundAgentTabs(of: window)
        defer { window.composition.close() }

        _ = await browserTabs.run("browser_open_tab", ["url": originURL.absoluteString, "name": "AuthTab"])
        let authSession = try XCTUnwrap(host.sessions.first)
        try await waitForTitle("Sign In Host", of: authSession)

        try await assertPopupWaitsForTheUser(browserTabs, authSession: authSession)
        try await assertClosedPopupAsksForManualRetry(browserTabs, authSession: authSession)
    }

    private func writeSignInPage(in root: URL) throws -> URL {
        let originURL = root.appendingPathComponent("signin.html")
        try """
        <!doctype html><html><head><title>Sign In Host</title></head><body>
          <button id="sso">Sign in with SSO</button>
          <p id="status">signed-out</p>
          <script>
            window.addEventListener('message', function (e) {
              document.getElementById('status').textContent = 'msg:' + e.data;
            });
            document.getElementById('sso').addEventListener('click', function () {
              var p = window.open('about:blank', 'sso-popup-' + Date.now(), 'width=480,height=600');
              if (p) {
                p.document.write('<title>SSO Provider</title><p>Enter credentials</p>');
                p.document.close();
              }
            });
          </script>
        </body></html>
        """.write(to: originURL, atomically: true, encoding: .utf8)
        return originURL
    }

    @MainActor private func assertPopupWaitsForTheUser(_ browserTabs: BrowserAgentTabs, authSession: BrowserSession) async throws {
        // Trigger sign-in popup via automated click in the background.
        let reply = await browserTabs.run("browser_click", ["tab": "AuthTab", "selector": "#sso"])
        XCTAssertFalse(reply.isError, reply.text)
        XCTAssertTrue(reply.text.contains("AuthTab"), "Tool reply must name the originating tab: \(reply.text)")
        XCTAssertTrue(reply.text.contains("Open Sign-In Window"), "Tool reply must explain the explicit open action: \(reply.text)")
        XCTAssertEqual(authSession.pendingPopups.count, 1)
        XCTAssertTrue(authSession.pendingPopups[0].isAvailable)
        XCTAssertEqual(authSession.openPopupCount, 1)
        XCTAssertEqual(authSession.visiblePopupCount, 0, "Sign-in popup must stay hidden until the user explicitly opens it")
        let tabList = await browserTabs.run("browser_tabs", [:])
        XCTAssertTrue(tabList.text.contains("[pending sign-in window]"), tabList.text)

        // Verify window.opener connection is preserved while hidden.
        let firstPopupID = authSession.pendingPopups[0].id
        let livePopup = try XCTUnwrap(authSession.livePopup(id: firstPopupID))
        _ = try await livePopup.webView.evaluateJavaScript("window.opener.postMessage('oauth-token-ok', '*');")
        for _ in 0..<200 {
            let status = (try? await authSession.webView.evaluateJavaScript("document.getElementById('status').textContent") as? String) ?? ""
            if status == "msg:oauth-token-ok" { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let openerStatus = try await authSession.webView.evaluateJavaScript("document.getElementById('status').textContent") as? String
        XCTAssertEqual(openerStatus, "msg:oauth-token-ok", "Hidden popup must keep its window.opener link to the originating page")

        // Explicit user action opens the popup.
        XCTAssertTrue(authSession.openPendingPopup(firstPopupID))
        XCTAssertTrue(authSession.pendingPopups.isEmpty)
        XCTAssertTrue(livePopup.isVisible, "Explicit user action must display the pending sign-in popup")
        livePopup.close()
    }

    // Second case: popup closes/becomes unavailable before user invokes the open action.
    @MainActor private func assertClosedPopupAsksForManualRetry(_ browserTabs: BrowserAgentTabs, authSession: BrowserSession) async throws {
        _ = await browserTabs.run("browser_click", ["tab": "AuthTab", "selector": "#sso"])
        XCTAssertEqual(authSession.pendingPopups.count, 1)
        let secondPopupID = authSession.pendingPopups[0].id
        let secondPopup = try XCTUnwrap(authSession.livePopup(id: secondPopupID))
        secondPopup.close()
        XCTAssertEqual(authSession.pendingPopups.count, 1)
        XCTAssertFalse(authSession.pendingPopups[0].isAvailable, "Closed pending popup must be marked unavailable")
        XCTAssertFalse(authSession.openPendingPopup(secondPopupID))
        let notice = try XCTUnwrap(authSession.unavailablePopupNotice)
        XCTAssertTrue(notice.contains("no longer available") && notice.contains("manually"), notice)
    }
}
