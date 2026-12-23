import AppKit
import Foundation
import WebKit

extension BrowserAgentExecutor {
    // MARK: Real input (trusted events)

    /// Native events need a visible web view and are skipped in background automation so keyboard focus never leaves Copilot or the editor.
    private static func canUseNativeInput(_ web: WKWebView, background: Bool) -> Bool {
        guard !background else { return false }
        return web.window != nil && web.bounds.width > 0 && web.bounds.height > 0 && !web.isHiddenOrHasHiddenAncestor
    }

    /// The element a click is aimed at, as `Scripts.locate` reports it.
    private struct ClickTarget {
        let description: String
        let disabled: Bool
        let fileInput: Bool
        /// Whether a click at the element's centre reaches it; nil when the page did not say.
        let hit: Bool?
        let centre: CGPoint

        init?(json: String) {
            guard let data = json.data(using: .utf8),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
            description = object["describe"] as? String ?? "the element"
            disabled = (object["disabled"] as? Bool) == true
            fileInput = (object["fileInput"] as? Bool) == true
            hit = object["hit"] as? Bool
            centre = CGPoint(x: object["x"] as? Double ?? 0, y: object["y"] as? Double ?? 0)
        }
    }

    /// How an input action went: how it was done, or the reply that reports why it was not.
    private enum InputOutcome {
        case done(how: String)
        case failed(BrowserAgentTools.Reply)
    }

    private static func fileChooserNeedsForeground(_ description: String, in session: BrowserSession) -> BrowserAgentTools.Reply {
        .error("Choosing a file with \(description) requires foreground interaction in tab \(session.agentName). Select tab \(session.agentName) in MarkView and choose the file manually.")
    }

    /// A mouse click on the element's centre as the user's own (`isTrusted`) click in offscreen QA windows,
    /// or a focus-preserving script click in background automation.
    static func click(_ args: [String: Any], in session: BrowserSession, background: Bool) async -> BrowserAgentTools.Reply {
        let web = session.webView
        guard let chosen = target(args, in: session), await frameGeometry(chosen, web: web, scroll: true) != nil else {
            return .error("The frame is no longer on the page. Take a new browser_snapshot.")
        }
        let located = await script(web, Scripts.find + Scripts.locate, ["a": chosen.arguments], in: chosen.entry?.info) { $0 as? String ?? "" }
        guard !located.isError, let element = ClickTarget(json: located.text) else { return located }
        if element.disabled { return .error("\(element.description) is disabled.") }
        if background && element.fileInput { return fileChooserNeedsForeground(element.description, in: session) }
        guard let geometry = await frameGeometry(chosen, web: web, scroll: false) else { return .error("The embedding frame moved. Take a new browser_snapshot.") }
        let point = CGPoint(x: geometry.x + element.centre.x * geometry.sx, y: geometry.y + element.centre.y * geometry.sy)
        switch await press(element, at: point, chosen: chosen, web: web, background: background) {
        case .failed(let reply):
            return reply
        case .done(let how):
            await settle(session, started: false)
            if session.consumeBlockedOpenPanel() { return fileChooserNeedsForeground(element.description, in: session) }
            return BrowserAgentTools.Reply(text: "Clicked \(element.description) \(how).\n" + status(session).text)
        }
    }

    /// Clicks with the mouse where the tab is on screen and the element is not covered, else by script.
    private static func press(_ element: ClickTarget, at point: CGPoint, chosen: Target, web: WKWebView, background: Bool) async -> InputOutcome {
        if canUseNativeInput(web, background: background), element.hit == true, let window = web.window {
            sendMouseClick(to: web, at: windowPoint(point, in: web), windowNumber: window.windowNumber)
            return .done(how: "with a mouse click")
        }
        let clickScript = background ? Scripts.backgroundClick : Scripts.click
        let reply = await script(web, automatedScript(Scripts.find + clickScript), ["a": chosen.arguments], in: chosen.entry?.info) { $0 as? String ?? "" }
        guard !reply.isError else { return .failed(reply) }
        if background { return .done(how: "in the background") }
        return .done(how: element.hit == false ? "by script (another element covers it)" : "by script (the tab is not on screen)")
    }

    private static func sendMouseClick(to web: WKWebView, at location: CGPoint, windowNumber: Int) {
        for type in [NSEvent.EventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: windowNumber, context: nil, eventNumber: 0,
                                                 clickCount: type == .mouseMoved ? 0 : 1, pressure: type == .leftMouseDown ? 1 : 0) else { continue }
            switch type {
            case .mouseMoved: web.mouseMoved(with: event)
            case .leftMouseDown: web.mouseDown(with: event)
            default: web.mouseUp(with: event)
            }
        }
    }

    /// Focus the field, select what it holds (unless appending), and type the text through the web
    /// view's text input as real keystrokes in QA windows, or via script in background automation without stealing focus.
    static func type(_ args: [String: Any], in session: BrowserSession, background: Bool) async -> BrowserAgentTools.Reply {
        let web = session.webView
        guard let chosen = target(args, in: session), await frameGeometry(chosen, web: web, scroll: true) != nil else {
            return .error("The frame is no longer on the page. Take a new browser_snapshot.")
        }
        let prepareScript = background ? Scripts.prepareBackgroundTyping : Scripts.prepareTyping
        let prepared = await script(web, Scripts.find + prepareScript, ["a": chosen.arguments], in: chosen.entry?.info) { $0 as? String ?? "" }
        guard !prepared.isError else { return prepared }
        let how: String
        switch await enter(args["value"] as? String ?? "", chosen: chosen, web: web, background: background) {
        case .failed(let reply): return reply
        case .done(let way): how = way
        }
        guard (args["submit"] as? Bool) == true else { return BrowserAgentTools.Reply(text: "Typed into \(prepared.text) \(how).") }
        if !sendNativeKey("Enter", to: web, background: background) {
            _ = await script(web, automatedScript(Scripts.pressKey), ["key": "Enter"]) { $0 as? String ?? "" }
        }
        await settle(session, started: false)
        return BrowserAgentTools.Reply(text: "Typed into \(prepared.text) \(how) and pressed Enter.\n" + status(session).text)
    }

    /// Puts `value` into the prepared field: as keystrokes where possible and they arrive, else by script.
    private static func enter(_ value: String, chosen: Target, web: WKWebView, background: Bool) async -> InputOutcome {
        if canUseNativeInput(web, background: background), let client = web as? NSTextInputClient {
            withFocus(web) { client.insertText(value, replacementRange: NSRange(location: NSNotFound, length: 0)) }
            let current = await script(web, Scripts.typedValue, ["expected": value], in: chosen.entry?.info) { ($0 as? Bool) == true ? "yes" : "no" }
            if value.isEmpty || current.text == "yes" { return .done(how: "as keystrokes") }
        }
        let typeScript = background ? Scripts.backgroundType : Scripts.type
        let reply = await script(web, automatedScript(Scripts.find + typeScript), ["a": chosen.arguments.merging(["submit": false]) { $1 }], in: chosen.entry?.info) { $0 as? String ?? "" }
        guard !reply.isError else { return .failed(reply) }
        return .done(how: background ? "in the background" : "by script")
    }

    static func pressKey(_ args: [String: Any], in session: BrowserSession, background: Bool) async -> BrowserAgentTools.Reply {
        let web = session.webView
        let key = args["key"] as? String ?? ""
        guard !key.isEmpty else { return .error("A key is required.") }
        let reply: BrowserAgentTools.Reply
        if sendNativeKey(key, to: web, background: background) {
            reply = BrowserAgentTools.Reply(text: "Pressed \(key).")
        } else {
            reply = await script(web, automatedScript(Scripts.pressKey), ["key": key]) { $0 as? String ?? "" }
        }
        await settle(session, started: false)
        return reply
    }

    /// Presses `key` as a real keystroke; false when the tab cannot take native input or the key is unknown.
    private static func sendNativeKey(_ key: String, to web: WKWebView, background: Bool) -> Bool {
        guard canUseNativeInput(web, background: background), let events = keyEvents(key, in: web) else { return false }
        withFocus(web) {
            web.keyDown(with: events.down)
            web.keyUp(with: events.up)
        }
        return true
    }

    /// Run `body` with the web view as its window's first responder (key events and text input go
    /// to the first responder), then give the focus back to where it was.
    private static func withFocus(_ web: WKWebView, _ body: () -> Void) {
        guard let window = web.window else { return body() }
        let previous = window.firstResponder
        if previous !== web { window.makeFirstResponder(web) }
        body()
        if let previous, previous !== web { window.makeFirstResponder(previous) }
    }

    /// A point in page (CSS) pixels of the visible viewport → the window's coordinates.
    private static func windowPoint(_ point: CGPoint, in web: WKWebView) -> CGPoint {
        let scale = web.pageZoom * web.magnification
        var local = CGPoint(x: point.x * scale, y: point.y * scale)
        if !web.isFlipped { local.y = web.bounds.height - local.y }
        return web.convert(local, to: nil)
    }

    private static func keyEvents(_ key: String, in web: WKWebView) -> (down: NSEvent, up: NSEvent)? {
        func function(_ code: Int) -> String { String(utf16CodeUnits: [unichar(code)], count: 1) }
        let named: [String: (code: UInt16, characters: String)] = [
            "Enter": (36, "\r"), "Return": (36, "\r"), "Tab": (48, "\t"), "Escape": (53, "\u{1b}"),
            "Backspace": (51, "\u{7f}"), "Delete": (117, function(NSDeleteFunctionKey)), "Space": (49, " "),
            "ArrowUp": (126, function(NSUpArrowFunctionKey)), "ArrowDown": (125, function(NSDownArrowFunctionKey)),
            "ArrowLeft": (123, function(NSLeftArrowFunctionKey)), "ArrowRight": (124, function(NSRightArrowFunctionKey)),
            "Home": (115, function(NSHomeFunctionKey)), "End": (119, function(NSEndFunctionKey)),
            "PageUp": (116, function(NSPageUpFunctionKey)), "PageDown": (121, function(NSPageDownFunctionKey)),
        ]
        guard let window = web.window else { return nil }
        guard let spec = named[key] ?? (key.count == 1 ? (0, key) : nil) else { return nil }
        func make(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                             windowNumber: window.windowNumber, context: nil, characters: spec.characters,
                             charactersIgnoringModifiers: spec.characters, isARepeat: false, keyCode: spec.code)
        }
        guard let down = make(.keyDown), let up = make(.keyUp) else { return nil }
        return (down, up)
    }
}
