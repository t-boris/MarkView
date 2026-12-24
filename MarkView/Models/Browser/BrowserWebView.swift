import AppKit
import WebKit

@MainActor
protocol BrowserSaveDelegate: AnyObject {
    var suppressesFirstResponder: Bool { get }
    func requestMarkdownSave(_ mode: PageCapture.Mode)
    func requestPDFSave()
    func noteManualInteraction()
}

/// The page's context menu gets "Save Selection / Page as Markdown".
final class BrowserWebView: WKWebView {
    weak var saveDelegate: (any BrowserSaveDelegate)?

    override var acceptsFirstResponder: Bool {
        if saveDelegate?.suppressesFirstResponder == true, !isHandlingUserFocusEvent {
            return false
        }
        return super.acceptsFirstResponder
    }

    override func becomeFirstResponder() -> Bool {
        if saveDelegate?.suppressesFirstResponder == true, !isHandlingUserFocusEvent {
            return false
        }
        return super.becomeFirstResponder()
    }

    private var isHandlingUserFocusEvent: Bool {
        guard let event = NSApp.currentEvent else { return false }
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            guard window != nil else { return false }
            let point = convert(event.locationInWindow, from: nil)
            return bounds.contains(point)
        case .keyDown:
            return event.keyCode == 48
        default:
            return false
        }
    }

    override func mouseDown(with event: NSEvent) {
        saveDelegate?.noteManualInteraction()
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        saveDelegate?.noteManualInteraction()
        super.keyDown(with: event)
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        // WebKit offers Copy only when something is selected.
        let hasSelection = menu.items.contains { $0.identifier?.rawValue == "WKMenuItemIdentifierCopy" }
        var items: [NSMenuItem] = []
        if hasSelection {
            items.append(menuItem("Save Selection as Markdown…", action: #selector(saveSelection)))
        }
        items.append(menuItem("Save Page as Markdown…", action: #selector(savePage)))
        items.append(menuItem("Save Page as PDF…", action: #selector(savePageAsPDF)))
        items.append(.separator())
        for (index, item) in items.enumerated() { menu.insertItem(item, at: index) }
    }

    private func menuItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func saveSelection() { saveDelegate?.requestMarkdownSave(.selection) }
    @objc private func savePage() { saveDelegate?.requestMarkdownSave(.page) }
    @objc private func savePageAsPDF() { saveDelegate?.requestPDFSave() }
}
