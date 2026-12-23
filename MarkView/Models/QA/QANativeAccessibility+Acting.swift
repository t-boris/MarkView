import ApplicationServices
import CoreGraphics
import Foundation

// End-to-End QA (feature end-to-end-qa, DEC-008, DEC-012, DEC-023): operating the application: press, type, choose, scroll and the events posted to it.

extension QANativeAccessibility {
    // MARK: Acting

    /// Read geometry from the same live handles used for input, never from field values.
    func inputFrame(ref: String, kind: QAActionKind) async -> (CGRect, CGRect)? {
        await runOnQueue {
            guard let window = self.targetWindow(), let viewport = self.frame(of: window) else { return nil }
            let element: AXUIElement?
            if kind == .scroll { element = self.inspectionRoot ?? self.mainScrollArea(in: window) }
            else if kind == .key { element = self.copy(self.application, "AXFocusedUIElement").map { unsafeBitCast($0, to: AXUIElement.self) } }
            else { element = try? self.lookup(ref).0 }
            guard let element, let frame = self.frame(of: element) else { return nil }
            return (frame, viewport)
        }
    }

    /// Presses the element; text fields and text areas get the focus instead; what answers to no press is clicked with the mouse at its centre.
    func click(_ ref: String) async throws -> String {
        try await run {
            let (element, target) = try self.lookup(ref)
            try self.requireEnabled(element, target)
            let role = self.string(self.copy(element, "AXRole"))
            if ["AXTextField", "AXTextArea", "AXComboBox"].contains(role),
               AXUIElementSetAttributeValue(element, "AXFocused" as CFString, kCFBooleanTrue) == .success {
                return "Focused \(target.summary)"
            }
            let pressed = AXUIElementPerformAction(element, "AXPress" as CFString)
            if pressed == .success { return "Pressed \(target.summary)" }
            if pressed == .invalidUIElement { throw QANativeError.failed(Self.gone(target)) }
            // AXSelected alone can leave a web row's click handler untouched.
            _ = AXUIElementPerformAction(element, "AXScrollToVisible" as CFString)
            guard let frame = self.frame(of: element), frame.width > 0, frame.height > 0 else {
                throw QANativeError.failed("\(target.summary) does not answer to a press and has no place on the screen to click.")
            }
            guard let window = self.targetWindow(), let viewport = self.frame(of: window),
                  viewport.contains(CGPoint(x: frame.midX, y: frame.midY)) else {
                throw QANativeError.failed("The target is outside the visible window. Inspect and scroll its region before clicking.")
            }
            self.postClick(at: CGPoint(x: frame.midX, y: frame.midY))
            return "Clicked \(target.summary)"
        }
    }

    /// Puts the text in the field: the focus first, then the value. When the field does not take the value (or shows something else after),
    /// the text is typed with key events. A secure field's value is never read back, and the answer never repeats the text.
    func fill(_ ref: String, text: String) async throws -> String {
        try await run {
            let (element, target) = try self.lookup(ref)
            try self.requireEnabled(element, target)
            guard ["AXTextField", "AXTextArea", "AXComboBox"].contains(self.string(self.copy(element, "AXRole"))) else {
                throw QANativeError.failed("\(target.summary) is not a field that takes text.")
            }
            AXUIElementSetAttributeValue(element, "AXFocused" as CFString, kCFBooleanTrue)
            let set = AXUIElementSetAttributeValue(element, "AXValue" as CFString, text as CFString)
            if set == .invalidUIElement { throw QANativeError.failed(Self.gone(target)) }
            let shown = set == .success && (target.secure || self.string(self.copy(element, "AXValue")) == text)
            if shown { return "Typed into \(target.summary)" }
            self.postKey(QANativeKey(code: 0, modifiers: .command))   // select all, so that the typing replaces what is there
            self.postText(text)
            return "Typed into \(target.summary)"
        }
    }

    /// Chooses an item of a pop-up (or a pop-up menu button) by its title: exactly, ignoring case, else by a part of it. The pop-up is opened
    /// first, because an item of a closed menu answers to a press and does nothing; a menu that is still open after a failure is cancelled.
    func select(_ ref: String, option: String) async throws -> String {
        try await run {
            let (element, target) = try self.lookup(ref)
            try self.requireEnabled(element, target)
            let role = self.string(self.copy(element, "AXRole"))
            if role == "AXComboBox" {
                guard AXUIElementSetAttributeValue(element, "AXValue" as CFString, option as CFString) == .success else {
                    throw QANativeError.failed("\(target.summary) did not take \"\(option)\".")
                }
                return "Chose \(option) in \(target.summary)"
            }
            guard role == "AXPopUpButton" || role == "AXMenuButton" else { throw QANativeError.failed("\(target.summary) is not a list of choices.") }
            return try self.chooseFromMenu(of: element, option: option, target: target, closesSilently: role == "AXMenuButton")
        }
    }

    /// The menu takes a moment to appear, and one that is closing from the last choice ignores the press: a choice that did not take is
    /// tried once more.
    private func chooseFromMenu(of element: AXUIElement, option: String, target: QANativeSnapshot.Target, closesSilently: Bool) throws -> String {
        let wanted = option.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for _ in 0..<2 {
            let items = openMenu(of: element)
            let chosen = items.first { $0.title.lowercased() == wanted } ?? items.first { $0.title.lowercased().contains(wanted) }
            guard let chosen else {
                cancelMenu(of: element)
                let titles = items.map(\.title).joined(separator: ", ")
                throw QANativeError.failed("There is no such choice in \(target.summary). The choices are: \(titles.isEmpty ? "(none could be read)" : titles)")
            }
            if press(chosen, in: element, closesSilently: closesSilently) { return "Chose \(chosen.title) in \(target.summary)" }
            cancelMenu(of: element)
        }
        throw QANativeError.failed("\(target.summary) did not take the choice \"\(option)\".")
    }

    private func openMenu(of popup: AXUIElement) -> [(element: AXUIElement, title: String)] {
        AXUIElementPerformAction(popup, "AXPress" as CFString)
        var items: [(element: AXUIElement, title: String)] = []
        for _ in 0..<6 where items.isEmpty {
            Thread.sleep(forTimeInterval: 0.1)
            items = menuItems(of: popup)
        }
        return items
    }

    /// Presses the item; true when the choice was taken. A pop-up shows the choice that was made once its menu has closed (a fifth of a
    /// second); a menu button shows none.
    private func press(_ item: (element: AXUIElement, title: String), in popup: AXUIElement, closesSilently: Bool) -> Bool {
        let pressed = AXUIElementPerformAction(item.element, "AXPress" as CFString) == .success
        var shown = pressed && closesSilently
        for _ in 0..<20 where pressed && !shown {
            shown = string(copy(popup, "AXValue")) == item.title
            if !shown { Thread.sleep(forTimeInterval: 0.05) }
        }
        return shown
    }

    private func menuItems(of popup: AXUIElement) -> [(element: AXUIElement, title: String)] {
        var found: [(AXUIElement, String)] = []
        for menu in children(of: popup) where string(copy(menu, "AXRole")) == "AXMenu" {
            for item in children(of: menu) {
                let title = string(copy(item, "AXTitle"))
                if !title.isEmpty { found.append((item, title)) }
            }
        }
        return found
    }

    private func cancelMenu(of popup: AXUIElement) {
        for menu in children(of: popup) where string(copy(menu, "AXRole")) == "AXMenu" { AXUIElementPerformAction(menu, "AXCancel" as CFString) }
    }

    /// Scrolls the biggest scroll area of the window by about a page: by its scroll bar, else by its page action, else with a wheel event
    /// over it. Says what happened, including that the view was already at the end.
    func scroll(up: Bool) async throws -> String {
        try await run {
            guard let window = self.targetWindow(), let area = self.inspectionRoot ?? self.mainScrollArea(in: window) else {
                throw QANativeError.failed("There is nothing to scroll in this window.")
            }
            let bar = self.copy(area, "AXVerticalScrollBar").map { unsafeBitCast($0, to: AXUIElement.self) }
            let before = bar.flatMap { self.number(self.copy($0, "AXValue")) }
            if let bar, let before, let said = self.scroll(area, by: bar, from: before, up: up) { return said }
            if self.scrollsByPage(area, bar: bar, before: before, up: up) { return "Scrolled \(up ? "up" : "down")" }
            return try self.scrollByWheel(area, in: window, up: up)
        }
    }

    /// Moves the scroll bar by about a page. Says what happened; nil when the bar did not move.
    private func scroll(_ area: AXUIElement, by bar: AXUIElement, from before: Double, up: Bool) -> String? {
        // One page is the visible part of the content, a little less: the share of the way the scroll bar has to go.
        var step = 0.25
        if let visible = frame(of: area)?.height, let content = size(copy(area, "AXContentSize"))?.height, content > visible {
            step = min(max(0.8 * visible / (content - visible), 0.02), 1)
        }
        let target = min(max(before + (up ? -step : step), 0), 1)
        if target == before { return "The view is already at the \(up ? "top" : "bottom")." }
        if AXUIElementSetAttributeValue(bar, "AXValue" as CFString, NSNumber(value: target)) == .success,
           let after = number(copy(bar, "AXValue")), after != before { return "Scrolled \(up ? "up" : "down")" }
        return nil
    }

    private func scrollsByPage(_ area: AXUIElement, bar: AXUIElement?, before: Double?, up: Bool) -> Bool {
        let action = up ? "AXScrollUpByPage" : "AXScrollDownByPage"
        guard AXUIElementPerformAction(area, action as CFString) == .success else { return false }
        guard let bar else { return true }
        return number(copy(bar, "AXValue")) != before
    }

    private func scrollByWheel(_ area: AXUIElement, in window: AXUIElement, up: Bool) throws -> String {
        guard let frame = self.frame(of: area), let viewport = self.frame(of: window) else { throw QANativeError.failed("The view could not be scrolled.") }
        let visible = frame.intersection(viewport)
        guard !visible.isNull, visible.width > 0, visible.height > 0 else { throw QANativeError.failed("The inspected region is outside the visible window.") }
        postWheel(at: CGPoint(x: visible.midX, y: visible.midY), up: up)
        return "Scrolled \(up ? "up" : "down") with the mouse wheel"
    }

    private func mainScrollArea(in window: AXUIElement) -> AXUIElement? {
        let search = ScrollAreaSearch(deadline: Date().addingTimeInterval(Self.readBudget))
        searchScrollAreas(under: window, depth: 1, search)
        return search.best?.area
    }

    /// The bounded walk for the biggest scroll area.
    private final class ScrollAreaSearch {
        let deadline: Date
        var count = 0
        var best: (area: AXUIElement, size: CGFloat)?
        init(deadline: Date) { self.deadline = deadline }
        var exhausted: Bool { count >= QANativeAccessibility.maxElementsRead || Date() >= deadline }
    }

    private func searchScrollAreas(under element: AXUIElement, depth: Int, _ search: ScrollAreaSearch) {
        guard depth <= Self.maxPhysicalDepth, !search.exhausted else { return }
        for child in children(of: element) where !search.exhausted {
            search.count += 1
            let role = string(copy(child, "AXRole"))
            if role == "AXScrollArea" { consider(child, search) }
            if !QANativeRoles.leaves.contains(role) { searchScrollAreas(under: child, depth: depth + 1, search) }
        }
    }

    private func consider(_ area: AXUIElement, _ search: ScrollAreaSearch) {
        let size = frame(of: area).map { $0.width * $0.height } ?? 0
        if let best = search.best, size <= best.size { return }
        search.best = (area, size)
    }

    /// Presses the key (with its modifiers) in the application.
    func press(_ key: QANativeKey) async throws {
        try await run { self.postKey(key) }
    }

    private func requireEnabled(_ element: AXUIElement, _ target: QANativeSnapshot.Target) throws {
        if bool(element, "AXEnabled") == false { throw QANativeError.failed("\(target.summary) is disabled.") }
    }

    private static func gone(_ target: QANativeSnapshot.Target) -> String { "\(target.summary) is not there any more. Look again." }

    // MARK: Events

    private func postKey(_ key: QANativeKey) {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key.code), keyDown: down) else { continue }
            event.flags = CGEventFlags(rawValue: key.modifiers.rawValue)
            event.postToPid(pid)
        }
    }

    /// Types text as Unicode key events, a few characters per event, never splitting a surrogate pair.
    private func postText(_ text: String) {
        let source = CGEventSource(stateID: .privateState)
        let units = Array(text.utf16)
        var start = 0
        while start < units.count {
            var end = min(start + 16, units.count)
            if end < units.count, end - start > 1, UTF16.isLeadSurrogate(units[end - 1]) { end -= 1 }
            var chunk = Array(units[start..<end])
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                event.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                event.postToPid(pid)
            }
            Thread.sleep(forTimeInterval: 0.005)
            start = end
        }
    }

    private func postClick(at point: CGPoint) {
        let source = CGEventSource(stateID: .privateState)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else { continue }
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.postToPid(pid)
            Thread.sleep(forTimeInterval: 0.04)
        }
    }

    private func postWheel(at point: CGPoint, up: Bool) {
        guard let event = CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .line, wheelCount: 1, wheel1: up ? 5 : -5, wheel2: 0, wheel3: 0) else { return }
        event.location = point
        event.postToPid(pid)
    }
}
