import AppKit
import PDFKit

enum PDFReaderLinks {
    static func allows(_ url: URL) -> Bool {
        guard url.baseURL == nil,
              !(url.absoluteString.removingPercentEncoding ?? url.absoluteString).unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              }),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil else { return false }
        switch parts.scheme?.lowercased() {
        case "http", "https":
            guard let host = parts.host, !host.isEmpty else { return false }
            return !host.unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.contains($0) }
        case "mailto":
            return !parts.path.isEmpty
        default:
            return false
        }
    }
}

/// Handles the reader’s Find command.
@MainActor
protocol PDFReaderFindDelegate: AnyObject {
    func requestPDFFind()
}

/// Handles the reader’s Citation command.
@MainActor
protocol PDFReaderCitationDelegate: AnyObject {
    var canCiteCurrentSelection: Bool { get }
    func requestPDFCite()
}

/// PDFKit provides rendering and text selection, but not a route to edit or execute PDF actions.
final class PDFReaderPDFView: PDFView {
    enum FitMode { case page, width, manual }
    var fitMode: FitMode = .page
    weak var findDelegate: (any PDFReaderFindDelegate)?
    weak var citationDelegate: (any PDFReaderCitationDelegate)?
    let openExternal: (URL) -> Void
    private var fittedSize = CGSize.zero

    override init(frame: NSRect) {
        openExternal = { NSWorkspace.shared.open($0) }
        super.init(frame: frame)
        configure()
    }

    init(frame: NSRect, openExternal: @escaping (URL) -> Void) {
        self.openExternal = openExternal
        super.init(frame: frame)
        configure()
    }

    private func configure() {
        displayMode = .singlePageContinuous
        displayDirection = .vertical
        autoScales = false
        minScaleFactor = 0.1
        maxScaleFactor = 10
        if #unavailable(macOS 15) { enableDataDetectors = false }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        if fittedSize != bounds.size {
            let hadZeroSize = fittedSize == .zero
            fittedSize = bounds.size
            applyFit()
            if hadZeroSize, bounds.width > 40, bounds.height > 40,
               let highlight = highlightedSelections?.first {
                go(to: highlight)
            }
        }
    }

    func applyFit() {
        guard fitMode != .manual, bounds.width > 40, bounds.height > 40,
              let page = currentPage ?? document?.page(at: 0) else { return }
        let box = page.bounds(for: displayBox)
        let rotated = page.rotation % 180 != 0
        let width = rotated ? box.height : box.width
        let height = rotated ? box.width : box.height
        guard width > 0, height > 0 else { return }
        let horizontal = (bounds.width - 24) / width
        let vertical = (bounds.height - 16) / height
        let target = fitMode == .width ? horizontal : min(horizontal, vertical)
        if abs(scaleFactor - target) > 0.001 {
            scaleFactor = min(maxScaleFactor, max(minScaleFactor, target))
        }
    }

    override func perform(_ action: PDFAction) {
        if let link = action as? PDFActionURL {
            if let url = link.url, PDFReaderLinks.allows(url) { openExternal(url) }
        } else if let go = action as? PDFActionGoTo {
            if go.destination.page?.document === document { super.perform(action) }
        } else if let named = action as? PDFActionNamed {
            switch named.name {
            case .firstPage, .lastPage, .nextPage, .previousPage, .goBack, .goForward:
                super.perform(action)
            case .zoomIn: scaleFactor *= 1.25; fitMode = .manual
            case .zoomOut: scaleFactor /= 1.25; fitMode = .manual
            case .find: findDelegate?.requestPDFFind()
            default: break
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let page = page(for: point, nearest: false),
           let annotation = page.annotation(at: convert(point, to: page)), annotation.type != "Link" {
            return
        }
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "f" {
            findDelegate?.requestPDFFind()
            return
        }
        super.keyDown(with: event)
    }

    override func magnify(with event: NSEvent) {
        fitMode = .manual
        super.magnify(with: event)
    }

    override func copy(_ sender: Any?) {
        guard document?.allowsCopying == true else { return }
        super.copy(sender)
    }

    @objc private func citeSelection(_ sender: Any?) {
        guard citationDelegate?.canCiteCurrentSelection == true else { return }
        citationDelegate?.requestPDFCite()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let copyItem = menu.addItem(withTitle: "Copy", action: #selector(copy(_:)), keyEquivalent: "")
        copyItem.target = self
        copyItem.isEnabled = document?.allowsCopying == true && currentSelection?.string?.isEmpty == false
        let citeItem = menu.addItem(withTitle: "Cite Selection…", action: #selector(citeSelection(_:)), keyEquivalent: "")
        citeItem.target = self
        citeItem.isEnabled = citationDelegate?.canCiteCurrentSelection == true
        menu.autoenablesItems = false
        return menu
    }
}
