import SwiftUI
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Preview web view

/// Shows `site/index.html`. A user script marks the element under the pointer while `pickMode` is on and
/// reports the click; another reports JavaScript errors so the assistant can fix them.
struct PrototypePreview: NSViewRepresentable {
    @ObservedObject var session: PrototypeSession

    fileprivate static let pickScript = """
    (function () {
      var on = false, box = document.createElement('div');
      box.style.cssText = 'position:fixed;pointer-events:none;border:2px solid #0a84ff;background:rgba(10,132,255,.14);z-index:2147483647;display:none';
      function path(el) {
        var parts = [];
        while (el && el.nodeType === 1 && el !== document.body) {
          var s = el.tagName.toLowerCase();
          if (el.id) { parts.unshift(s + '#' + el.id); break; }
          var cls = (typeof el.className === 'string' && el.className.trim()) ? el.className.trim().split(/\\s+/).slice(0, 2).join('.') : '';
          if (cls) s += '.' + cls;
          var i = 1, sib = el;
          while ((sib = sib.previousElementSibling)) if (sib.tagName === el.tagName) i++;
          parts.unshift(s + ':nth-of-type(' + i + ')');
          el = el.parentElement;
        }
        return parts.join(' > ');
      }
      document.addEventListener('DOMContentLoaded', function () { document.documentElement.appendChild(box); });
      document.addEventListener('mouseover', function (e) {
        if (!on) return;
        var r = e.target.getBoundingClientRect();
        box.style.display = 'block'; box.style.left = r.left + 'px'; box.style.top = r.top + 'px';
        box.style.width = r.width + 'px'; box.style.height = r.height + 'px';
      }, true);
      ['click', 'mousedown', 'mouseup', 'submit'].forEach(function (type) {
        document.addEventListener(type, function (e) {
          if (!on) return;
          e.preventDefault(); e.stopPropagation();
          if (type !== 'click') return;
          var el = e.target, r = el.getBoundingClientRect();
          box.style.display = 'none';  // the highlight must not be in the screenshot
          var marked = el.closest ? el.closest('[data-mv-component]') : null;
          window.webkit.messageHandlers.mvPick.postMessage({
            selector: path(el), tag: el.tagName.toLowerCase(),
            text: (el.innerText || el.value || '').trim().slice(0, 200),
            html: el.outerHTML.slice(0, 800), screen: location.hash || '',
            component: marked ? (marked.getAttribute('data-mv-component') || '') : '',
            rect: { x: r.left, y: r.top, w: r.width, h: r.height }
          });
        }, true);
      });
      window.__mvPick = function (v) {
        on = v; if (!v) box.style.display = 'none';
        document.documentElement.style.cursor = v ? 'crosshair' : '';
      };
      // Outlines every element of one source component (the Components list); returns how many there are.
      var highlight = document.createElement('style');
      highlight.id = 'mv-highlight';
      window.__mvHighlight = function (component) {
        if (!highlight.parentNode) document.documentElement.appendChild(highlight);
        if (!component) { highlight.textContent = ''; return 0; }
        var selector = '[data-mv-component="' + (window.CSS && CSS.escape ? CSS.escape(component) : component.replace(/["\\\\]/g, '\\\\$&')) + '"]';
        highlight.textContent = selector + '{outline:2px solid #0a84ff !important;outline-offset:-2px;box-shadow:0 0 0 4px rgba(10,132,255,.18) !important}';
        return document.querySelectorAll(selector).length;
      };
      window.addEventListener('error', function (e) {
        window.webkit.messageHandlers.mvError.postMessage((e.message || 'Error') + (e.lineno ? ' (' + (e.filename || '').replace(/^[a-z]+:\\/\\/[^\\/]*\\//, '') + ':' + e.lineno + ')' : ''));
      });
      window.addEventListener('unhandledrejection', function (e) {
        window.webkit.messageHandlers.mvError.postMessage('Unhandled promise rejection: ' + (e.reason && e.reason.message || e.reason));
      });
    })();
    """

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeNSView(context: Context) -> WKWebView {
        context.coordinator.theme = Coordinator.ThemeKey(session.manifest.themes)
        let configuration = WebHost.makeConfiguration(content: .init(
            handlers: ["mvPick", "mvError", "mvAudit"].map { .message($0, context.coordinator) },
            userScripts: context.coordinator.scripts(pickScript: Self.pickScript),
            // One origin for all files of the site: errors in app.js and screens/*.js keep their text (BUG-047).
            urlSchemeHandlers: [(PrototypeSchemeHandler.scheme, context.coordinator.files)]))
        let webView = WebHost.makeWebView(configuration: configuration)
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
        context.coordinator.load(session: session, keepingScreen: false)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.session = session
        coordinator.files.root = session.siteFolder
        if coordinator.loadedToken != session.reloadToken {
            coordinator.load(session: session, keepingScreen: true)
        }
        coordinator.applyPickMode(session.pickMode)
        coordinator.applyHighlight(session.selectedComponent)
        coordinator.set(theme: Coordinator.ThemeKey(session.manifest.themes))
        if coordinator.auditToken != session.auditToken {
            coordinator.auditToken = session.auditToken
            coordinator.runAudit()
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var session: PrototypeSession
        weak var webView: WKWebView?
        var loadedToken = -1
        /// The theme attribute the preview sets on every page, as last installed (themes feature, REQ-002).
        struct ThemeKey: Equatable {
            var attribute: String?
            var id: String?
            init(_ record: PrototypeFiles.ThemeRecord?) { attribute = record?.attribute; id = record?.effective }
        }
        var theme = ThemeKey(nil)

        /// The scripts every page of the preview starts with: the pick overlay, the screen audit and the theme attribute. They are
        /// installed again when the theme changes so the next page already paints with it.
        func scripts(pickScript: String) -> [WKUserScript] {
            var scripts = [WKUserScript(source: pickScript, injectionTime: .atDocumentStart, forMainFrameOnly: true),
                           WKUserScript(source: PrototypeAudit.script, injectionTime: .atDocumentStart, forMainFrameOnly: true)]
            if let attribute = theme.attribute, let id = theme.id {
                scripts.append(WKUserScript(source: PrototypeThemes.startScript(attribute: attribute, id: id),
                                            injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
            return scripts
        }

        /// Applies a change of theme to the open page at once, without a reload, and to the pages that follow.
        func set(theme new: ThemeKey) {
            guard new != theme, let webView else { return }
            let old = theme
            theme = new
            let controller = webView.configuration.userContentController
            controller.removeAllUserScripts()
            scripts(pickScript: PrototypePreview.pickScript).forEach(controller.addUserScript)
            if let previous = old.attribute, previous != new.attribute { setThemeAttribute(previous, to: nil) }
            if let attribute = new.attribute { setThemeAttribute(attribute, to: new.id) }
        }

        /// Sets (or, with no id, removes) the theme attribute of the page that is open. The names come from the prototype's
        /// stylesheets, so they travel as `JS.call` arguments, never as script text.
        private func setThemeAttribute(_ attribute: String, to id: String?) {
            let script = id.flatMap { JS.call("document.documentElement.setAttribute", args: [attribute, $0]) }
                ?? JS.call("document.documentElement.removeAttribute", args: [attribute])
            if let script { webView?.evaluateJavaScript(script) }
        }

        /// The last audit request of the session this preview took up (BUG-053).
        var auditToken = 0
        /// An audit asked for while the page was still loading; it starts when the page finished.
        private var auditWaiting = false
        private var pickMode = false
        /// The component whose instances are outlined, as last sent to the page.
        private var highlighted: String?
        /// The page the last load showed, so a switch between the screens and an isolated view starts afresh.
        private var loadedPage: String?

        /// Serves the files of the session's `site/` folder to the page.
        let files: PrototypeSchemeHandler

        init(session: PrototypeSession) {
            self.session = session
            files = PrototypeSchemeHandler(root: session.siteFolder)
        }

        /// Loads index.html (or the isolated page the session shows); after a change the screen the reviewer was
        /// on stays selected.
        func load(session: PrototypeSession, keepingScreen: Bool) {
            guard let webView else { return }
            loadedToken = session.reloadToken
            let samePage = loadedPage == session.shownPage
            loadedPage = session.shownPage
            files.root = session.siteFolder
            let page = session.shownPage ?? "index.html"
            let reload = { (hash: String) in
                guard let url = PrototypeSchemeHandler.address(of: page, fragment: hash) else { return }
                webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
            }
            if keepingScreen && samePage {
                webView.evaluateJavaScript("location.hash") { value, _ in reload(value as? String ?? "") }
            } else {
                reload("")
            }
        }

        /// Opens every screen of the loaded prototype in turn and sends what `PrototypeAudit.script` found back to the session.
        func runAudit() {
            guard let webView else { return }
            if webView.isLoading { auditWaiting = true; return }
            auditWaiting = false
            session.auditStarted()
            webView.evaluateJavaScript("""
            window.__mvAudit ? window.__mvAudit().then(
              function (report) { window.webkit.messageHandlers.mvAudit.postMessage(report); },
              function (error) { window.webkit.messageHandlers.mvAudit.postMessage({ error: String(error) }); }
            ) : window.webkit.messageHandlers.mvAudit.postMessage({ error: 'no audit' });
            """)
        }

        func applyPickMode(_ on: Bool) {
            pickMode = on
            if let script = JS.call("window.__mvPick", args: [on], ifDefined: true) { webView?.evaluateJavaScript(script) }
        }

        /// Outlines the instances of `component` in the page (none with nil) and reports how many it holds.
        func applyHighlight(_ component: String?, force: Bool = false) {
            guard force || component != highlighted, let webView else { return }
            highlighted = component
            guard let script = JS.call("window.__mvHighlight", args: [component as Any], ifDefined: true) else { return }
            webView.evaluateJavaScript(script) { [weak self] result, _ in
                guard let self, self.highlighted == component else { return }
                self.session.highlightedInstances = component == nil ? nil : (result as? NSNumber)?.intValue
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            applyPickMode(pickMode)
            applyHighlight(highlighted, force: true)
            if auditWaiting { runAudit() }
        }

        /// A screenshot of the pointed-at element, kept with the pick; sent only if the reviewer chose HTML + screenshot.
        private func snapshot(of pick: PrototypeAI.Pick) {
            // task: waits 80 ms for the page to settle before a snapshot; weak self
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self, let webView = self.webView else { return }
                let config = WKSnapshotConfiguration()
                config.rect = pick.rect.intersection(webView.bounds)
                guard config.rect.width > 1, config.rect.height > 1 else { return }
                config.snapshotWidth = NSNumber(value: Double(min(config.rect.width * 2, 1600)))
                webView.takeSnapshot(with: config) { image, _ in
                    guard let image, let png = ImageAttachments.pngData(from: image) else { return }
                    Task { @MainActor in self.keep(shot: png, of: pick) }
                }
            }
        }

        /// The screenshot is dropped when the reviewer has pointed at something else meanwhile.
        private func keep(shot png: Data, of pick: PrototypeAI.Pick) {
            if session.pick?.selector == pick.selector { session.pickShot = png }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            let name = message.name, body = message.body
            if name == "mvError", let text = body as? String {
                session.report(error: String(text.prefix(300)))
            } else if name == "mvAudit" {
                session.finishAudit(PrototypeAudit.report(from: body))
            } else if name == "mvPick", let info = body as? [String: Any] {
                func field(_ key: String) -> String { info[key] as? String ?? "" }
                let box = info["rect"] as? [String: Any] ?? [:]
                func number(_ key: String) -> CGFloat { CGFloat((box[key] as? NSNumber)?.doubleValue ?? 0) }
                let rect = CGRect(x: number("x"), y: number("y"), width: number("w"), height: number("h"))
                let component = PrototypeFiles.componentPath(field("component"))
                let pick = PrototypeAI.Pick(selector: field("selector"), tag: field("tag"), text: field("text"),
                                            html: field("html"), screen: field("screen"), rect: rect, component: component)
                session.pick = pick
                session.pickMode = false
                snapshot(of: pick)
            }
        }
    }
}
