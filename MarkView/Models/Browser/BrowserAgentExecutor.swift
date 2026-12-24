import AppKit
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif
import WebKit

/// Performs the agent tools on a browser tab's web view.
@MainActor
enum BrowserAgentExecutor {
    static func pendingPopupNotice(for session: BrowserSession, since sequence: Int) -> String? {
        guard session.deferredPopupSequence > sequence else { return nil }
        return "A sign-in popup was opened by tab \(session.agentName) and kept hidden to preserve focus. Ask the user to select tab \(session.agentName) in MarkView and click \"Open Sign-In Window\" (if the popup is no longer available, retry sign-in manually on that page)."
    }

    private static func appendingPopupNotice(_ reply: BrowserAgentTools.Reply, session: BrowserSession, since sequence: Int) -> BrowserAgentTools.Reply {
        guard let notice = pendingPopupNotice(for: session, since: sequence) else { return reply }
        var updated = reply
        updated.text = updated.text.isEmpty ? notice : updated.text + "\n" + notice
        return updated
    }

    static func automatedScript(_ body: String) -> String {
        "const __mvFn = () => {\n" + body + "\n}; return window.__mvRunAutomated ? window.__mvRunAutomated(__mvFn) : __mvFn();"
    }

    static func run(_ tool: String, _ args: [String: Any], in session: BrowserSession, background: Bool = false) async -> BrowserAgentTools.Reply {
        session.beginAutomation(background: background)
        defer { session.endAutomation(background: background) }
        session.ensureBackgroundLayoutFrame()
        let beforePopup = session.deferredPopupSequence
        switch tool {
        case "browser_snapshot":
            return await snapshot(session)
        case "browser_screenshot":
            return await screenshot(session)
        case "browser_console":
            return await console(args, in: session)
        case "browser_wait_for":
            return await waitFor(args, in: session, since: beforePopup)
        default:
            guard let reply = await act(tool, args, in: session, background: background) else { return .error("Unknown tool \(tool).") }
            return appendingPopupNotice(reply, session: session, since: beforePopup)
        }
    }

    /// The tools that act on the page, so their reply tells of a popup the action opened; nil for an unknown tool.
    private static func act(_ tool: String, _ args: [String: Any], in session: BrowserSession, background: Bool) async -> BrowserAgentTools.Reply? {
        switch tool {
        case "browser_navigate": return await navigate(args, in: session)
        case "browser_click": return await click(args, in: session, background: background)
        case "browser_type": return await type(args, in: session, background: background)
        case "browser_press_key": return await pressKey(args, in: session, background: background)
        case "browser_evaluate": return await evaluate(args, in: session)
        case "browser_back": return await goBack(session)
        case "browser_reload": return await reload(session)
        default: return nil
        }
    }

    private static func navigate(_ args: [String: Any], in session: BrowserSession) async -> BrowserAgentTools.Reply {
        guard let raw = args["url"] as? String, let url = BrowserAddress.url(from: raw) ?? URL(string: raw) else {
            return .error("A URL is required.")
        }
        session.load(url)
        await settle(session, started: true)
        return status(session)
    }

    private static func goBack(_ session: BrowserSession) async -> BrowserAgentTools.Reply {
        guard session.webView.canGoBack else { return .error("There is no previous page.") }
        session.webView.goBack()
        await settle(session, started: true)
        return status(session)
    }

    private static func reload(_ session: BrowserSession) async -> BrowserAgentTools.Reply {
        session.reload()
        await settle(session, started: true)
        return status(session)
    }

    private static func evaluate(_ args: [String: Any], in session: BrowserSession) async -> BrowserAgentTools.Reply {
        guard let body = args["script"] as? String, !body.isEmpty else { return .error("A script is required.") }
        guard let chosen = target(args, in: session) else { return .error("The frame is no longer on the page. Take a new browser_snapshot.") }
        let runner = "const __mvFn = async () => { " + body + "\n }; const __mvVal = await (window.__mvRunAutomated ? window.__mvRunAutomated(__mvFn) : __mvFn()); return JSON.stringify(__mvVal, null, 1) ?? 'undefined';"
        return await script(session.webView, runner, [:], in: chosen.entry?.info) {
            $0 as? String ?? "undefined"
        }
    }

    private static func console(_ args: [String: Any], in session: BrowserSession) async -> BrowserAgentTools.Reply {
        let clear = (args["clear"] as? Bool) == true
        let reply = await script(session.webView, Scripts.console, ["clear": clear]) { $0 as? String ?? "" }
        let dialogs = session.agentDialogs.map { "dialog: " + $0 }
        if clear { session.agentDialogs = [] }
        let text = ([reply.text] + dialogs).filter { !$0.isEmpty }.joined(separator: "\n")
        return BrowserAgentTools.Reply(text: text.isEmpty ? "(no console messages)" : text, isError: reply.isError)
    }

    private static func waitFor(_ args: [String: Any], in session: BrowserSession, since sequence: Int) async -> BrowserAgentTools.Reply {
        let web = session.webView
        let limit = min(max((args["timeout_ms"] as? Int) ?? 10_000, 0), 60_000)
        let deadline = Date().addingTimeInterval(Double(limit) / 1000)
        guard let text = args["text"] as? String, !text.isEmpty else {
            try? await Task.sleep(nanoseconds: UInt64(limit) * 1_000_000)
            return appendingPopupNotice(status(session), session: session, since: sequence)
        }
        while Date() < deadline {
            let found = try? await web.callAsyncJavaScript("return (document.body ? document.body.innerText : '').includes(t);",
                                                           arguments: ["t": text], in: nil, contentWorld: .page) as? Bool
            if found == true { return appendingPopupNotice(BrowserAgentTools.Reply(text: "Found “\(text)”."), session: session, since: sequence) }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return .error("“\(text)” did not appear within \(limit) ms.")
    }

    // MARK: Helpers

    /// Wait until the page has loaded (at most 30 s). `started`: a load was just asked for; else
    /// give an action a moment to start one.
    static func settle(_ session: BrowserSession, started: Bool) async {
        try? await Task.sleep(nanoseconds: started ? 150_000_000 : 350_000_000)
        let deadline = Date().addingTimeInterval(30)
        while session.webView.isLoading, Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    static func status(_ session: BrowserSession) -> BrowserAgentTools.Reply {
        if let error = session.loadError { return .error("Could not load \(session.url?.absoluteString ?? "the page"): \(error)") }
        return BrowserAgentTools.Reply(text: "Tab \(session.agentName): \(session.webView.url?.absoluteString ?? "") — \(session.webView.title ?? "")")
    }

    static func script(_ web: WKWebView, _ body: String, _ arguments: [String: Any], in frame: WKFrameInfo? = nil,
                               format: (Any?) -> String) async -> BrowserAgentTools.Reply {
        do {
            let value = try await web.callAsyncJavaScript(body, arguments: arguments, in: frame, contentWorld: .page)
            let text = format(value)
            if text.hasPrefix("ERROR: ") { return .error(String(text.dropFirst(7))) }
            return BrowserAgentTools.Reply(text: text)
        } catch {
            return .error("JavaScript error: \((error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription)")
        }
    }

    private static func screenshot(_ session: BrowserSession) async -> BrowserAgentTools.Reply {
        let web = session.webView
        guard web.window != nil, web.bounds.width > 0, web.bounds.height > 0, !web.isHiddenOrHasHiddenAncestor else {
            return .error("Tab \(session.agentName) is in the background, so a screenshot cannot be captured without bringing it forward. Select tab \(session.agentName) in MarkView and retry browser_screenshot if you need an image.")
        }
        guard let image = try? await web.takeSnapshot(configuration: nil),
              let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            return .error("The screenshot failed.")
        }
        return BrowserAgentTools.Reply(text: "Screenshot of \(web.url?.absoluteString ?? "the page")", pngBase64: png.base64EncodedString())
    }
}
