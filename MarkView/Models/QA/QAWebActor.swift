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
    private let origin: URL?
    private let credentials: QACredentials
    private var rules: [QAFault] = []
    private let faultHandler = QAFaultHandler()
    private var closed = false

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
            let value = credentials.fill(action.text)
            if let missing = credentials.unfilled(action.text).first {
                throw QAWebError.failed("This player has no saved sign-in, so \(missing) cannot be filled in. Type what the step itself says, or answer blocked: the person has to choose a login for this player in Setup.")
            }
            return scrub(try await tool("browser_type", ["ref": try reference(action), "value": value]))
        case .select:
            let ref = try reference(action)
            let local = String(ref.split(separator: ":").last ?? Substring(ref))
            return scrub(try await tool("browser_evaluate", ["script": Self.selectScript(ref: local, option: action.text), "frame_ref": ref]))
        case .scroll:
            let sign = action.direction.lowercased() == "up" ? "-" : ""
            return try await tool("browser_evaluate", ["script": "window.scrollBy(0, \(sign)Math.round(window.innerHeight * 0.8)); return 'scrolled';"])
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

    func recordedTarget(for action: QAAction) async -> QARecordedTargetCapture? {
        guard !closed else { return nil }
        let topURL = QASecretGuard.scrubURL(session.webView.url?.absoluteString ?? "").url
        guard [.click, .fill, .select].contains(action.kind) else {
            return QARecordedTargetCapture(pageURL: topURL, locator: nil)
        }
        let ref = action.ref
        guard BrowserAgentExecutor.Frames.validRef(ref) else {
            return QARecordedTargetCapture(pageURL: topURL, locator: nil)
        }

        var frameInfo: WKFrameInfo?
        var frameSelector: String?
        if ref.hasPrefix("f") {
            guard let entry = session.agentFrames.entry(for: ref) else {
                return QARecordedTargetCapture(pageURL: topURL, locator: nil)
            }
            frameInfo = entry.info
            if entry.chain.count == 1, let hop = entry.chain.first {
                frameSelector = await recordedFrameSelector(for: hop)
            }
        }
        let localRef = BrowserAgentExecutor.Frames.localRef(ref)

        // Constant script: element ref is passed via arguments, never interpolated (AR-04).
        guard let raw = try? await session.webView.callAsyncJavaScript(
            Self.recordedTargetScript,
            arguments: ["ref": localRef],
            in: frameInfo,
            contentWorld: .page
        ) as? String,
              let data = raw.data(using: .utf8) else {
            return QARecordedTargetCapture(pageURL: topURL, locator: nil)
        }

        let payload: RecordedTargetPayload
        do {
            payload = try JSONDecoder().decode(RecordedTargetPayload.self, from: data)
        } catch {
            AppLog.app.debug("QA recordedTarget payload decode failed: \(error.localizedDescription)")
            return QARecordedTargetCapture(pageURL: topURL, locator: nil)
        }

        let rawPageURL: String
        if frameInfo == nil && !payload.pageURL.isEmpty {
            rawPageURL = payload.pageURL
        } else if !topURL.isEmpty {
            rawPageURL = topURL
        } else {
            rawPageURL = payload.pageURL
        }
        let scrubbedPageURL = QASecretGuard.scrubURL(rawPageURL).url

        let candidates: [QALocatorCandidate] = payload.candidates.compactMap { item in
            guard let strategy = QALocatorStrategy(rawValue: item.strategy) else { return nil }
            let trimmed = item.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if strategy == .css && (trimmed.contains("data-mv-ref") || trimmed.contains("data-mv-frame")) {
                return nil
            }
            return QALocatorCandidate(
                strategy: strategy,
                value: item.value,
                role: item.role,
                attribute: item.attribute,
                exact: item.exact ?? true,
                matchCount: max(1, item.matchCount),
                nth: nil,
                frameSelector: frameSelector
            )
        }

        let locator = QALocatorSpec.best(from: candidates)
        let fieldName = payload.fieldName.trimmingCharacters(in: .whitespacesAndNewlines)
        let tagName = payload.tagName.trimmingCharacters(in: .whitespacesAndNewlines)

        return QARecordedTargetCapture(
            pageURL: scrubbedPageURL,
            locator: locator,
            isSecretField: payload.isSecretField,
            isFileInput: payload.isFileInput,
            fieldName: fieldName.isEmpty ? nil : fieldName,
            tagName: tagName.isEmpty ? nil : tagName
        )
    }

    private func recordedFrameSelector(for hop: BrowserAgentExecutor.Frames.Hop) async -> String? {
        guard let raw = try? await session.webView.callAsyncJavaScript(
            Self.recordedFrameSelectorScript,
            arguments: ["token": hop.token],
            in: hop.parent,
            contentWorld: .page
        ) as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("data-mv-frame"),
              !trimmed.contains("data-mv-ref"),
              QASecretGuard.detectLeakedSecrets(in: trimmed).isEmpty else {
            return nil
        }
        return trimmed
    }

    private struct RecordedTargetCandidatePayload: Decodable {
        var strategy: String
        var value: String
        var role: String?
        var attribute: String?
        var exact: Bool?
        var matchCount: Int
    }

    private struct RecordedTargetPayload: Decodable {
        var pageURL: String
        var tagName: String
        var fieldName: String
        var isSecretField: Bool
        var isFileInput: Bool
        var candidates: [RecordedTargetCandidatePayload]
    }

    private static let recordedFrameSelectorScript = #"""
        const el = document.querySelector('[data-mv-frame="' + CSS.escape(String(token || '')) + '"]');
        if (!el) return null;
        const tag = el.tagName.toLowerCase();
        const esc = (v) => String(v).replace(/\\/g, '\\\\').replace(/"/g, '\\"');
        const isUnique = (sel) => {
          try { return document.querySelectorAll(sel).length === 1; } catch (e) { return false; }
        };
        const isAutoId = (id) => {
          if (!id) return true;
          if (/^\d+$/.test(id)) return true;
          if (/^:r[0-9a-z]+:$/i.test(id)) return true;
          if (/[0-9a-f]{8}-[0-9a-f]{4}/i.test(id) || /^[0-9a-f]{12,}$/i.test(id)) return true;
          if (/^(ember|mui|radix|headlessui|react-aria|chakra|mantine|downshift|el-id|ng-|cdk-|mat-input-|v-)[-_a-z0-9]*\d+/i.test(id)) return true;
          return /[_-]\d{5,}$/.test(id);
        };
        for (const attr of ['data-testid', 'data-test', 'data-qa', 'data-cy']) {
          const val = (el.getAttribute(attr) || '').trim();
          if (val) {
            const sel = tag + '[' + attr + '="' + esc(val) + '"]';
            if (isUnique(sel)) return sel;
          }
        }
        const title = (el.getAttribute('title') || '').trim();
        if (title) {
          const sel = tag + '[title="' + esc(title) + '"]';
          if (isUnique(sel)) return sel;
        }
        const name = (el.getAttribute('name') || '').trim();
        if (name) {
          const sel = tag + '[name="' + esc(name) + '"]';
          if (isUnique(sel)) return sel;
        }
        const id = (el.id || '').trim();
        if (id && !isAutoId(id)) {
          const sel = '#' + CSS.escape(id);
          if (isUnique(sel)) return sel;
        }
        if (title) return tag + '[title="' + esc(title) + '"]';
        if (name) return tag + '[name="' + esc(name) + '"]';
        return null;
        """#

    private static let recordedTargetScript = #"""
        const el = document.querySelector('[data-mv-ref="' + CSS.escape(String(ref || '')) + '"]');
        if (!el) return null;

        const norm = (s) => String(s || '').replace(/\s+/g, ' ').trim();
        const isVisible = (node) => {
          if (!node || node.nodeType !== 1) return false;
          if (node.hidden) return false;
          const style = getComputedStyle(node);
          if (!style || style.display === 'none' || style.visibility === 'hidden' || style.visibility === 'collapse') return false;
          const r = node.getBoundingClientRect();
          return r.width > 0 && r.height > 0;
        };
        const isMatchVisible = (node) => isVisible(node) || node === el;

        const tag = el.tagName.toLowerCase();
        const typeAttr = (el.getAttribute('type') || '').toLowerCase();
        const autocomplete = el.getAttribute('autocomplete') || el.autocomplete || '';
        const nameAndId = (el.getAttribute('name') || '') + ' ' + (el.id || '');
        const fieldName = norm(el.getAttribute('name') || el.id || el.getAttribute('aria-label') || el.getAttribute('placeholder') || '');
        const isSecretField =
          el.type === 'password'
          || typeAttr === 'password'
          || /password|cc-number|cc-csc/i.test(autocomplete)
          || /password|passwd|secret|token|cvv|cvc|cardnumber/i.test(nameAndId);
        const isFileInput =
          (el.tagName === 'INPUT' && el.type === 'file')
          || (el.tagName === 'LABEL' && ((!!el.control && el.control.type === 'file') || !!el.querySelector('input[type="file"]')));

        const candidates = [];
        const seen = new Set();
        const addCandidate = (strategy, value, role, attribute, exact, matchCount) => {
          const trimmed = norm(value);
          if (!trimmed || matchCount <= 0) return;
          if (strategy === 'css' && (trimmed.includes('data-mv-ref') || trimmed.includes('data-mv-frame'))) return;
          const key = strategy + '|' + (role || '') + '|' + (attribute || '') + '|' + value;
          if (seen.has(key)) return;
          seen.add(key);
          candidates.push({
            strategy,
            value,
            role: role || null,
            attribute: attribute || null,
            exact: exact !== false,
            matchCount
          });
        };

        // 1. Test ID attributes
        const testIdAttrs = ['data-testid', 'data-test', 'data-qa', 'data-cy'];
        for (const attr of testIdAttrs) {
          const rawVal = (el.getAttribute(attr) || '').trim();
          if (rawVal) {
            let count = 0;
            for (const node of document.querySelectorAll('[' + attr + ']')) {
              if (isMatchVisible(node) && (node.getAttribute(attr) || '').trim() === rawVal) count++;
            }
            addCandidate('testId', rawVal, null, attr, true, count);
          }
        }

        // Helpers for labels and accessible names
        const textOfLabel = (lbl) => {
          if (!lbl) return '';
          let out = '';
          const walk = (n) => {
            if (n.nodeType === 3) { out += n.nodeValue || ''; return; }
            if (n.nodeType !== 1) return;
            const t = n.tagName;
            if (t === 'INPUT' || t === 'SELECT' || t === 'TEXTAREA' || t === 'SCRIPT' || t === 'STYLE' || t === 'NOSCRIPT') return;
            if (n.hidden || n.getAttribute('aria-hidden') === 'true') return;
            for (const c of n.childNodes) walk(c);
          };
          walk(lbl);
          return norm(out);
        };

        const getAssociatedLabelText = (node) => {
          if (node.labels && node.labels.length > 0) {
            const parts = [];
            for (const lbl of node.labels) {
              const t = textOfLabel(lbl);
              if (t) parts.push(t);
            }
            if (parts.length > 0) return norm(parts.join(' '));
          }
          return '';
        };

        const getAriaLabelledBy = (node) => {
          const ids = norm(node.getAttribute('aria-labelledby'));
          if (!ids) return '';
          const parts = [];
          for (const id of ids.split(' ')) {
            const refEl = document.getElementById(id);
            if (refEl) {
              const t = norm(refEl.innerText || refEl.textContent);
              if (t) parts.push(t);
            }
          }
          return norm(parts.join(' '));
        };

        const getControlLabel = (node) => {
          const assoc = getAssociatedLabelText(node);
          if (assoc) return assoc;
          const t = node.tagName.toLowerCase();
          const r = norm(node.getAttribute('role')).toLowerCase().split(' ')[0];
          const acceptsAriaAsLabel = t === 'input' || t === 'textarea' || t === 'select'
            || r === 'textbox' || r === 'searchbox' || r === 'combobox' || r === 'listbox'
            || r === 'checkbox' || r === 'radio' || r === 'switch' || r === 'spinbutton';
          if (!acceptsAriaAsLabel) return '';
          const labelledBy = getAriaLabelledBy(node);
          if (labelledBy) return labelledBy;
          return norm(node.getAttribute('aria-label'));
        };

        const SUPPORTED_ROLES = new Set([
          'button', 'link', 'textbox', 'searchbox', 'checkbox', 'radio',
          'combobox', 'listbox', 'option', 'tab', 'menuitem', 'switch',
          'heading', 'spinbutton'
        ]);

        const getRole = (node) => {
          if (!node || node.nodeType !== 1) return '';
          const explicit = norm(node.getAttribute('role')).toLowerCase().split(' ')[0];
          if (explicit) return SUPPORTED_ROLES.has(explicit) ? explicit : '';
          const t = node.tagName.toLowerCase();
          if (t === 'button' || t === 'summary') return 'button';
          if (t === 'a' && node.hasAttribute('href')) return 'link';
          if (t === 'textarea') return 'textbox';
          if (t === 'select') return (node.multiple || (node.size && Number(node.size) > 1)) ? 'listbox' : 'combobox';
          if (t === 'option') return 'option';
          if (/^h[1-6]$/.test(t)) return 'heading';
          if (t === 'input') {
            const ty = (node.getAttribute('type') || 'text').toLowerCase();
            if (ty === 'button' || ty === 'submit' || ty === 'reset' || ty === 'image') return 'button';
            if (ty === 'checkbox') return 'checkbox';
            if (ty === 'radio') return 'radio';
            if (ty === 'search') return 'searchbox';
            if (ty === 'number') return 'spinbutton';
            if (ty === 'password' || ty === 'hidden' || ty === 'file' || ty === 'color' || ty === 'range'
                || ty === 'date' || ty === 'time' || ty === 'datetime-local' || ty === 'month' || ty === 'week') return '';
            if (node.hasAttribute('list')) return 'combobox';
            return 'textbox';
          }
          return '';
        };

        const getAccessibleName = (node, role) => {
          const labelledBy = getAriaLabelledBy(node);
          if (labelledBy) return labelledBy;
          const ariaLabel = norm(node.getAttribute('aria-label'));
          if (ariaLabel) return ariaLabel;
          const t = node.tagName.toLowerCase();
          if (t === 'input' || t === 'textarea' || t === 'select') {
            const lbl = getAssociatedLabelText(node);
            if (lbl) return lbl;
            if (t === 'input') {
              const ty = (node.getAttribute('type') || 'text').toLowerCase();
              if (ty === 'submit' || ty === 'button' || ty === 'reset') {
                const val = norm(node.value);
                if (val) return val;
                if (ty === 'submit') return 'Submit';
                if (ty === 'reset') return 'Reset';
              }
              if (ty === 'image') {
                const alt = norm(node.getAttribute('alt'));
                if (alt) return alt;
              }
            }
            const ph = norm(node.getAttribute('placeholder'));
            if (ph) return ph;
            return norm(node.getAttribute('title'));
          }
          const lbl = getAssociatedLabelText(node);
          if (lbl) return lbl;
          const txt = norm(node.innerText || node.textContent);
          if (txt) return txt;
          const img = node.querySelector('img[alt]');
          if (img) {
            const alt = norm(img.getAttribute('alt'));
            if (alt) return alt;
          }
          return norm(node.getAttribute('title'));
        };

        const roleQuerySelector = (role) => {
          switch (role) {
            case 'button': return 'button,summary,input,[role="button"]';
            case 'link': return 'a[href],[role="link"]';
            case 'textbox': return 'textarea,input,[role="textbox"]';
            case 'searchbox': return 'input,[role="searchbox"]';
            case 'checkbox': return 'input,[role="checkbox"]';
            case 'radio': return 'input,[role="radio"]';
            case 'combobox': return 'select,input,[role="combobox"]';
            case 'listbox': return 'select,[role="listbox"]';
            case 'option': return 'option,[role="option"]';
            case 'heading': return 'h1,h2,h3,h4,h5,h6,[role="heading"]';
            case 'spinbutton': return 'input,[role="spinbutton"]';
            default: return '[role="' + role + '"]';
          }
        };

        // 2. ARIA or implicit semantic role + computed accessible name
        const role = getRole(el);
        if (role) {
          const accName = getAccessibleName(el, role);
          if (accName && accName.length <= 160) {
            let count = 0;
            for (const node of document.querySelectorAll(roleQuerySelector(role))) {
              if (isMatchVisible(node) && getRole(node) === role && getAccessibleName(node, role) === accName) count++;
            }
            addCandidate('role', accName, role, null, true, count);
          }
        }

        // 3. Associated <label> text (and aria-label/aria-labelledby on form controls)
        const assocLabel = getAssociatedLabelText(el);
        const isFormControl = tag === 'input' || tag === 'textarea' || tag === 'select';
        const labelCandidate = assocLabel || (isFormControl ? getControlLabel(el) : '');
        if (labelCandidate && labelCandidate.length <= 120) {
          let count = 0;
          const controlSel = 'input,textarea,select,button,[contenteditable="true"],[role="textbox"],[role="searchbox"],[role="combobox"],[role="listbox"],[role="checkbox"],[role="radio"],[role="switch"],[role="spinbutton"]';
          for (const node of document.querySelectorAll(controlSel)) {
            if (!isMatchVisible(node)) continue;
            if (getControlLabel(node) === labelCandidate) count++;
          }
          addCandidate('label', labelCandidate, null, null, true, count);
        }

        // 4. Placeholder
        const placeholder = norm(el.getAttribute('placeholder'));
        if (placeholder && placeholder.length <= 120) {
          let count = 0;
          for (const node of document.querySelectorAll('[placeholder]')) {
            if (isMatchVisible(node) && norm(node.getAttribute('placeholder')) === placeholder) count++;
          }
          addCandidate('placeholder', placeholder, null, null, true, count);
        }

        // 5. Visible text for non-input elements when concise (<= 80 chars)
        if (tag !== 'input' && tag !== 'textarea' && tag !== 'select') {
          const visibleText = norm(el.innerText || '');
          if (visibleText && visibleText.length <= 80) {
            const root = document.body || document.documentElement;
            const matched = [];
            if (root) {
              const all = root.getElementsByTagName('*');
              const limit = Math.min(all.length, 5000);
              for (let i = 0; i < limit; i++) {
                const node = all[i];
                const t = node.tagName;
                if (t === 'SCRIPT' || t === 'STYLE' || t === 'NOSCRIPT' || t === 'TEMPLATE' || t === 'OPTION' || t === 'SVG' || t === 'PATH') continue;
                if (node.textContent && node.textContent.length > 2000) continue;
                if (!isMatchVisible(node)) continue;
                if (norm(node.innerText || '') === visibleText) matched.push(node);
              }
            }
            let count = 0;
            for (let i = 0; i < matched.length; i++) {
              let hasChildMatch = false;
              for (let j = 0; j < matched.length; j++) {
                if (i !== j && matched[i].contains(matched[j])) { hasChildMatch = true; break; }
              }
              if (!hasChildMatch) count++;
            }
            addCandidate('text', visibleText, null, null, true, Math.max(1, count));
          }
        }

        // 6. CSS fallback (never [data-mv-ref=...])
        const cssAttrEsc = (v) => String(v).replace(/\\/g, '\\\\').replace(/"/g, '\\"');
        const isAutoId = (id) => {
          if (!id) return true;
          if (/^\d+$/.test(id)) return true;
          if (/^:r[0-9a-z]+:$/i.test(id)) return true;
          if (/[0-9a-f]{8}-[0-9a-f]{4}/i.test(id) || /^[0-9a-f]{12,}$/i.test(id)) return true;
          if (/^(ember|mui|radix|headlessui|react-aria|chakra|mantine|downshift|el-id|ng-|cdk-|mat-input-|v-)[-_a-z0-9]*\d+/i.test(id)) return true;
          return /[_-]\d{5,}$/.test(id);
        };
        const countCssVisible = (sel) => {
          try {
            let count = 0;
            for (const node of document.querySelectorAll(sel)) {
              if (isMatchVisible(node)) count++;
            }
            return count;
          } catch (e) {
            return 0;
          }
        };

        const idAttr = (el.id || '').trim();
        if (idAttr && !isAutoId(idAttr)) {
          const sel = '#' + CSS.escape(idAttr);
          addCandidate('css', sel, null, null, true, countCssVisible(sel));
        }
        const nameAttr = (el.getAttribute('name') || '').trim();
        if (nameAttr) {
          const sel = tag + '[name="' + cssAttrEsc(nameAttr) + '"]';
          addCandidate('css', sel, null, null, true, countCssVisible(sel));
        }
        if (tag === 'label') {
          const forAttr = (el.getAttribute('for') || '').trim();
          if (forAttr && !isAutoId(forAttr)) {
            const sel = 'label[for="' + cssAttrEsc(forAttr) + '"]';
            addCandidate('css', sel, null, null, true, countCssVisible(sel));
          }
        }
        if ((tag === 'input' || tag === 'button') && typeAttr) {
          const sel = tag + '[type="' + cssAttrEsc(typeAttr) + '"]';
          addCandidate('css', sel, null, null, true, countCssVisible(sel));
        }

        return JSON.stringify({
          pageURL: location.href,
          tagName: tag,
          fieldName,
          isSecretField,
          isFileInput,
          candidates
        });
        """#

    func arm(_ fault: QAFault) async throws {
        rules.append(fault)
        // Each arming adds a script that carries every rule so far; they run in order, so the last list wins and the wrapper is installed once.
        guard let source = Self.faultScript(rules) else { throw QAWebError.failed("The fault rules could not be encoded.") }
        let controller = session.webView.configuration.userContentController
        controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        // The page that is open already meets the fault too.
        _ = try? await session.webView.callAsyncJavaScript(source, arguments: [:], in: nil, contentWorld: .page)
    }

    func faultHits() async -> Int { hits }

    /// The page measured for the review. The script only reads layout and styles, never what a person typed.
    func measure() async -> QAPageEvidence? {
        guard !closed else { return nil }
        let value = try? await session.webView.evaluateJavaScript(QAPageEvidence.script)
        return QAPageEvidence.parse(value)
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
    private func scrub(_ text: String) -> String { credentials.scrub(text) }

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

    // MARK: Requests of the runner's own (preparation only)

    /// An address inside the application under test: relative to it, or absolute on the same scheme, host and port.
    private func resolved(_ address: String) throws -> URL {
        guard let origin else { throw QAWebError.badAddress(request.address) }
        guard let url = URL(string: address, relativeTo: origin)?.absoluteURL else { throw QAWebError.badAddress(address) }
        guard url.scheme == origin.scheme, url.host == origin.host, (url.port ?? Self.defaultPort(url)) == (origin.port ?? Self.defaultPort(origin)) else {
            throw QAWebError.outsideApp(url.absoluteString)
        }
        return url
    }

    private static func defaultPort(_ url: URL) -> Int { url.scheme == "https" ? 443 : 80 }

    private func send(_ action: QAAction) async throws -> String {
        let url = try resolved(action.url)
        var urlRequest = URLRequest(url: url, timeoutInterval: 20)
        urlRequest.httpMethod = action.method.isEmpty ? "GET" : action.method
        if !action.text.isEmpty {
            urlRequest.httpBody = Data(action.text.utf8)
            let first = action.text.trimmingCharacters(in: .whitespacesAndNewlines).first
            urlRequest.setValue(first == "{" || first == "[" ? "application/json" : "application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: urlRequest)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let body = String(decoding: data.prefix(600), as: UTF8.self)
        return "HTTP \(status)" + (body.isEmpty ? "" : ": " + body)
    }

    // MARK: Faults

    fileprivate var hits = 0

    /// Wraps `fetch` and `XMLHttpRequest` in the page: a request whose address holds a rule's pattern is delayed, fails, or gets the
    /// status of the rule. Every such request is counted, so a fault that was never met is told apart from one that held.
    static func faultScript(_ faults: [QAFault]) -> String? {
        let list = faults.map { fault -> [String: Any] in
            var object: [String: Any] = ["pattern": fault.urlPattern, "mode": fault.mode.rawValue]
            object["status"] = fault.status ?? 500
            object["ms"] = fault.milliseconds ?? 0
            if let method = fault.method { object["method"] = method.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            return object
        }
        // The wrapper is a constant script; the rules reach it as the JSON arguments of one call (AR-04).
        guard let rules = JS.call("window.__qaSetRules", args: [list, QAFaultHandler.name]) else { return nil }
        return faultWrapper + "\n" + rules
    }

    private static let faultWrapper = """
        (function () {
          window.__qaSetRules = function (rules, handlerName) { window.__qaRules = rules; window.__qaHandler = handlerName; };
          if (window.__qaInstalled) return;
          window.__qaInstalled = true;
          function rule(url, method) {
            var text = String(url);
            method = String(method || 'GET').toUpperCase();
            for (var i = 0; i < window.__qaRules.length; i++) {
              var r = window.__qaRules[i];
              if (text.indexOf(r.pattern) >= 0 && (!r.method || r.method === method)) return r;
            }
            return null;
          }
          function hit(r) { try { window.webkit.messageHandlers[window.__qaHandler].postMessage(r.pattern); } catch (e) {} }
          var realFetch = window.fetch;
          if (realFetch) {
            window.fetch = function (input, init) {
              var url = typeof input === 'string' ? input : (input && input.url) || String(input);
              var method = (init && init.method) || (input && input.method) || 'GET';
              var r = rule(url, method), self = this, args = arguments;
              if (!r) return realFetch.apply(self, args);
              hit(r);
              if (r.mode === 'delay') return new Promise(function (go) { setTimeout(go, r.ms); }).then(function () { return realFetch.apply(self, args); });
              if (r.mode === 'fail') return Promise.reject(new TypeError('Failed to fetch'));
              return Promise.resolve(new Response('', { status: r.status }));
            };
          }
          var open = XMLHttpRequest.prototype.open, send = XMLHttpRequest.prototype.send;
          XMLHttpRequest.prototype.open = function (method, url) { this.__qaUrl = url; this.__qaMethod = method; return open.apply(this, arguments); };
          XMLHttpRequest.prototype.send = function () {
            var r = rule(this.__qaUrl || '', this.__qaMethod), self = this, args = arguments;
            if (!r) return send.apply(self, args);
            hit(r);
            if (r.mode === 'delay') { setTimeout(function () { send.apply(self, args); }, r.ms); return; }
            setTimeout(function () {
              if (r.mode === 'status') {
                Object.defineProperty(self, 'readyState', { value: 4 });
                Object.defineProperty(self, 'status', { value: r.status });
                Object.defineProperty(self, 'responseText', { value: '' });
                self.dispatchEvent(new Event('readystatechange'));
                self.dispatchEvent(new ProgressEvent('load'));
              } else {
                self.dispatchEvent(new ProgressEvent('error'));
              }
              self.dispatchEvent(new ProgressEvent('loadend'));
            }, 0);
          };
        })();
        """
}

/// What a web player says when the page puts a question to a person: nobody is asked, so a notice is dismissed and a confirmation is refused
/// (`NoPrompts`), except a file chooser, which gets the built-in test image so that a step can attach a file as a person would.
struct QAPlayerPrompts: UserPrompts {
    func ask(_ prompt: UserPrompt) -> Int? { nil }
    func chooseFiles(allowsMultiple: Bool, allowsDirectories: Bool) -> [URL]? { QAWebActor.testImageChooser() }
}

/// Receives the page's report that a fault was met.
private final class QAFaultHandler: NSObject, WKScriptMessageHandler {
    static let name = "qaFault"
    weak var owner: QAWebActor?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { owner?.hits += 1 }
    }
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
