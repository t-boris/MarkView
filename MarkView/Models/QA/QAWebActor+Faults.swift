import AppKit
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// End-to-End QA: the network faults a branch runs under, met inside the player's own page.

extension QAWebActor {
    func arm(_ fault: QAFault) async throws {
        rules.append(fault)
        // Each arming adds a script that carries every rule so far; they run in order, so the last list wins and the wrapper is installed once.
        guard let source = Self.faultScript(rules) else { throw QAWebError.failed("The fault rules could not be encoded.") }
        let controller = session.webView.configuration.userContentController
        controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        // The page that is open already meets the fault too.
        do {
            _ = try await session.webView.callAsyncJavaScript(source, arguments: [:], in: nil, contentWorld: .page)
        } catch {
            // The script is installed for every page that loads from now on; only the one already open goes without it.
            AppLog.app.warning("QA fault could not be armed on the open page: \(error.localizedDescription)")
        }
    }

    func faultHits() async -> Int { hits }

    // MARK: Faults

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

/// Receives the page's report that a fault was met.
final class QAFaultHandler: NSObject, WKScriptMessageHandler {
    static let name = "qaFault"
    weak var owner: QAWebActor?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { owner?.hits += 1 }
    }
}
