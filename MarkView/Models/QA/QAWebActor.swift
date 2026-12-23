import AppKit
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// End-to-End QA (feature end-to-end-qa, DEC-001, DEC-003, DEC-012): one player of a scenario in MarkView's own browser. Every player has a
// browser tab of its own with a cookie store of its own, so two players never share a sign-in. The tab sits in a window kept off every
// screen: the run view shows the player's pictures, and the page still gets real mouse and keyboard input, which needs a window.
// Everything the player does goes through the same page tools the agents' browser uses (`BrowserAgentExecutor`).

enum QAWebError: Error, LocalizedError {
    case failed(String)
    case outsideApp(String)
    case badAddress(String)

    var errorDescription: String? {
        switch self {
        case .failed(let message): return message
        case .outsideApp(let address): return "A request may only go to the application under test, not to \(address)."
        case .badAddress(let address): return "\(address) is not an address."
        }
    }
}

@MainActor
final class QAWebActor: QAActorDriver {
    static let viewport = NSSize(width: 1280, height: 800)

    let request: QADriverRequest
    let session: BrowserSession
    private let window: NSWindow
    let origin: URL?
    private let credentials: QACredentials
    var rules: [QAFault] = []
    private let faultHandler = QAFaultHandler()
    /// How many requests the armed faults have met.
    var hits = 0
    private(set) var closed = false

    /// `credentials` are read by the factory off the main thread (a Keychain read can wait for the system), and go no further than this
    /// player: the assistant writes {{password}} and the real value goes straight into the field.
    init(request: QADriverRequest, credentials: QACredentials) {
        self.request = request
        origin = URL(string: request.address)
        session = BrowserSession(url: nil, dataStore: .nonPersistent(), extraHandlers: [.message(QAFaultHandler.name, faultHandler)], prompts: QAPlayerPrompts())
        self.credentials = credentials
        let size = Self.viewport
        window = QAWebWindow(contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.transient, .ignoresCycle, .stationary]
        let web = session.webView
        web.frame = NSRect(origin: .zero, size: size)
        web.autoresizingMask = [.width, .height]
        window.contentView = web
        window.orderBack(nil)
        faultHandler.owner = self
    }

    // MARK: QAActorDriver

    func open(_ address: String) async throws {
        try await tool("browser_navigate", ["url": address])
    }

    func observe() async throws -> QAObservation {
        let text = try await tool("browser_snapshot", [:])
        let position = try await tool("browser_evaluate", ["script": """
        return JSON.stringify({x:Math.round(window.scrollX),y:Math.round(window.scrollY),width:window.innerWidth,height:window.innerHeight,
          maxY:Math.max(0,document.documentElement.scrollHeight-window.innerHeight),
          containers:[...document.querySelectorAll('*')].filter(el=>el.scrollHeight>el.clientHeight+1&&/auto|scroll/.test(getComputedStyle(el).overflowY)).slice(0,20)
            .map(el=>({x:Math.round(el.scrollLeft),y:Math.round(el.scrollTop),maxY:el.scrollHeight-el.clientHeight}))});
        """])
        var address = "", title = ""
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).prefix(5) {
            if line.hasPrefix("URL: ") { address = String(line.dropFirst(5)) }
            if line.hasPrefix("Title: ") { title = String(line.dropFirst(7)) }
        }
        return QAObservation(address: address, title: title, snapshot: "Viewport position (CSS pixels): \(position)\n\(scrub(text))", positionSignature: position)
    }

    func perform(_ action: QAAction) async throws -> String {
        switch action.kind {
        case .click:
            return scrub(try await tool("browser_click", ["ref": try reference(action)]))
        case .fill:
            return try await fill(action)
        case .select:
            return try await select(action)
        case .scroll:
            return try await scroll(action)
        case .navigate:
            return scrub(try await tool("browser_navigate", ["url": try resolved(action.url).absoluteString]))
        case .key:
            return try await tool("browser_press_key", ["key": action.text])
        case .wait:
            return try await tool("browser_wait_for", ["timeout_ms": action.amount])
        case .inspect:
            throw QAWebError.failed("Scoped native inspection is not available in a web page.")
        case .http:
            return scrub(try await send(action))
        }
    }

    private func fill(_ action: QAAction) async throws -> String {
        let value = credentials.fill(action.text)
        if let missing = credentials.unfilled(action.text).first {
            throw QAWebError.failed("This player has no saved sign-in, so \(missing) cannot be filled in. Type what the step itself says, or answer blocked: the person has to choose a login for this player in Setup.")
        }
        return scrub(try await tool("browser_type", ["ref": try reference(action), "value": value]))
    }

    private func select(_ action: QAAction) async throws -> String {
        let ref = try reference(action)
        let local = String(ref.split(separator: ":").last ?? Substring(ref))
        return scrub(try await tool("browser_evaluate", ["script": Self.selectScript(ref: local, option: action.text), "frame_ref": ref]))
    }

    private func scroll(_ action: QAAction) async throws -> String {
        let sign = action.direction.lowercased() == "up" ? "-" : ""
        return try await tool("browser_evaluate", ["script": "window.scrollBy(0, \(sign)Math.round(window.innerHeight * 0.8)); return 'scrolled';"])
    }

    func screenshot() async -> Data? {
        let reply = await BrowserAgentExecutor.run("browser_screenshot", [:], in: session)
        return reply.isError ? nil : reply.pngBase64.flatMap { Data(base64Encoded: $0) }
    }

    func inputMark(for action: QAAction) async -> QAInputMark {
        var mark = QAInputMark(kind: action.kind, direction: action.direction)
        guard !closed else { return mark }
        // Frame targets have their own viewport; never paint a main-frame mark
        // at a child coordinate. The trusted input still reaches that frame.
        if action.ref.hasPrefix("f") { return mark }
        let ref = action.ref.range(of: "^e[0-9]{1,6}$", options: .regularExpression) != nil ? action.ref : ""
        let usesTarget = [.click, .fill, .select].contains(action.kind)
        // A constant script: which element to measure and its ref are arguments, never script text (AR-04).
        let script = """
        let el = null;
        if (mode === 'target') el = document.querySelector('[data-mv-ref="' + CSS.escape(ref) + '"]');
        else if (mode === 'active') el = document.activeElement;
        if (!el || el === document.body || el === document.documentElement) return null;
        const parents = []; for (let p = el.parentElement; p; p = p.parentElement) parents.push([p, p.scrollTop, p.scrollLeft]);
        const before = el.getBoundingClientRect();
        if (mode === 'target') el.scrollIntoView({block:'center',inline:'center',behavior:'instant'});
        const r = el.getBoundingClientRect();
        return {x:r.x,y:r.y,width:r.width,height:r.height,vw:innerWidth,vh:innerHeight,
          scroll:parents.some(([p,y,x])=>p.scrollTop!==y||p.scrollLeft!==x) ? (before.y > r.y ? 'down' : 'up') : null};
        """
        let mode = usesTarget ? "target" : action.kind == .key ? "active" : "none"
        guard let value = try? await session.webView.callAsyncJavaScript(script, arguments: ["mode": mode, "ref": ref], in: nil, contentWorld: .page),
              let rect = value as? [String: Any], let x = rect["x"] as? Double, let y = rect["y"] as? Double,
              let width = rect["width"] as? Double, let height = rect["height"] as? Double,
              let vw = rect["vw"] as? Double, let vh = rect["vh"] as? Double else { return mark }
        mark.target = QAInputMark.normalized(CGRect(x: x, y: y, width: width, height: height), in: CGRect(x: 0, y: 0, width: vw, height: vh))
        mark.automaticScroll = rect["scroll"] as? String
        return mark
    }

    /// The page measured for the review. The script only reads layout and styles, never what a person typed.
    func measure() async -> QAPageEvidence? {
        guard !closed else { return nil }
        do {
            return QAPageEvidence.parse(try await session.webView.evaluateJavaScript(QAPageEvidence.script))
        } catch {
            AppLog.app.debug("QA page could not be measured: \(error.localizedDescription)")
            return nil
        }
    }

    func close() async {
        guard !closed else { return }
        closed = true
        let web = session.webView
        web.navigationDelegate = nil
        web.stopLoading()
        web.configuration.userContentController.removeScriptMessageHandler(forName: QAFaultHandler.name, contentWorld: .page)
        web.configuration.userContentController.removeScriptMessageHandler(forName: "markviewAgentFrame", contentWorld: .defaultClient)
        window.contentView = nil
        window.close()
    }

    // MARK: File chooser

    /// The picture as a file in a folder of its own, written whole (`AtomicFile`): a page that reads it while another player writes it
    /// never sees half of it. The folder is under the system temporary folder, which the system empties.
    static func testImageFile(in folder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("markview-qa-files", isDirectory: true)) throws -> URL {
        guard let data = QATestImage.pngData() else { throw CocoaError(.fileWriteUnknown) }
        let url = folder.appendingPathComponent(QATestImage.fileName)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try AtomicFile.write(data, to: url)
        return url
    }

    /// The answer to a page's file chooser: the picture, or nil (the chooser is cancelled, as a person would cancel it) when it cannot be
    /// written. One file is given even when the page allows several: the runner has one picture.
    static func testImageChooser() -> [URL]? {
        do {
            return [try testImageFile()]
        } catch {
            AppLog.app.error("QA test image could not be written: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: Placeholders, credentials

    /// Nothing that comes back from the page or from a request may carry the password to the assistant, the run record or a log.
    func scrub(_ text: String) -> String { credentials.scrub(text) }

    // MARK: Tools

    @discardableResult
    private func tool(_ name: String, _ arguments: [String: Any]) async throws -> String {
        if closed { throw CancellationError() }
        let reply = await BrowserAgentExecutor.run(name, arguments, in: session)
        if reply.isError { throw QAWebError.failed(scrub(reply.text)) }
        return reply.text
    }

    private func reference(_ action: QAAction) throws -> String {
        let ref = action.ref
        // A bounded frame namespace and element number cannot become script in a selector.
        guard ref.range(of: "^(?:f[0-9]{1,3}:)?e[0-9]{1,6}$", options: .regularExpression) != nil else { throw QAWebError.failed("\"\(ref)\" is not an element of the page.") }
        return ref
    }

    private static func selectScript(ref: String, option: String) -> String {
        let wanted = literal(option)
        return """
        const el = document.querySelector('[data-mv-ref="\(ref)"]');
        if (!el) throw new Error('The element is not on the page any more.');
        if (el.tagName !== 'SELECT') throw new Error('The element is not a list of choices.');
        const wanted = \(wanted).trim().toLowerCase();
        const options = [...el.options];
        const option = options.find(o => o.text.trim().toLowerCase() === wanted || o.value.toLowerCase() === wanted)
          || options.find(o => o.text.trim().toLowerCase().includes(wanted));
        if (!option) throw new Error('There is no such choice. The choices are: ' + options.map(o => o.text.trim()).join(', '));
        el.value = option.value;
        el.dispatchEvent(new Event('input', { bubbles: true }));
        el.dispatchEvent(new Event('change', { bubbles: true }));
        return 'Chose ' + option.text.trim();
        """
    }

    private static func literal(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [text], options: []), let json = String(data: data, encoding: .utf8) else { return "\"\"" }
        return String(json.dropFirst().dropLast())
    }
}

/// What a web player says when the page puts a question to a person: nobody is asked, so a notice is dismissed and a confirmation is refused
/// (`NoPrompts`), except a file chooser, which gets the built-in test image so that a step can attach a file as a person would.
struct QAPlayerPrompts: UserPrompts {
    func ask(_ prompt: UserPrompt) -> Int? { nil }
    func chooseFiles(allowsMultiple: Bool, allowsDirectories: Bool) -> [URL]? { QAWebActor.testImageChooser() }
}

/// Makes one browser player for every actor (and one for the session that prepares data).
@MainActor
final class QAWebDriverFactory: QADriverFactory {
    func makeDriver(_ request: QADriverRequest) async throws -> QAActorDriver {
        var credentials = QACredentials(username: request.login?.username, password: nil)
        if let login = request.login {
            // The Keychain answers over a system service and may wait for the person: never on the main thread.
            credentials.password = await Task.detached(priority: .userInitiated) {
                BrowserPasswordStore.shared.password(host: login.host, username: login.username)
            }.value
        }
        return QAWebActor(request: request, credentials: credentials)
    }
}
