import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif
import WebKit

extension BrowserAgentExecutor {
    /// WebKit supplies each frame handle. Page messages can identify a visible
    /// child element, but cannot manufacture a native handle for another tab.
    final class Frames: NSObject, WKScriptMessageHandler {
        static let handler = "markviewAgentFrame"
        struct Hop { var parent: WKFrameInfo?; var token: String }
        struct Entry { var number: Int; var info: WKFrameInfo; var chain: [Hop] = [] }
        private var entries: [String: Entry] = [:]
        private var active: Set<Int> = []
        private var next = 0

        /// What a browser web view needs so each child frame is registered: the handler that receives its token and the script
        /// that sends it (`WebHost.makeConfiguration`).
        var webHostHandler: WebHost.Handler { .message(Self.handler, self, in: .defaultClient) }
        var webHostScript: WKUserScript {
            WKUserScript(source: Self.registration, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient)
        }
        func reset() { entries = [:]; active = []; next = 0 }
        func beginSnapshot() { active = [] }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !message.frameInfo.isMainFrame, let token = message.body as? String,
                  token.range(of: "^[a-zA-Z0-9-]{8,80}$", options: .regularExpression) != nil,
                  entries[token] == nil, entries.count < 128 else { return }
            next += 1
            entries[token] = Entry(number: next, info: message.frameInfo)
        }
        func activate(_ token: String, chain: [Hop]) -> Entry? {
            guard var entry = entries[token] else { return nil }
            entry.chain = chain; entries[token] = entry; active.insert(entry.number)
            return entry
        }
        func entry(for ref: String) -> Entry? {
            guard let colon = ref.firstIndex(of: ":"), ref.hasPrefix("f"),
                  let number = Int(ref[ref.index(after: ref.startIndex)..<colon]), active.contains(number) else { return nil }
            return entries.values.first { $0.number == number }
        }
        static func localRef(_ ref: String) -> String { String(ref.split(separator: ":").last ?? Substring(ref)) }
        static func validRef(_ ref: String) -> Bool {
            ref.range(of: "^(?:f[0-9]{1,3}:)?e[0-9]{1,6}$", options: .regularExpression) != nil
        }
        private static let registration = #"""
        addEventListener('message', event => {
          const token = event.data && event.data.__markviewAgentFrame;
          if (typeof token !== 'string' || !/^[a-zA-Z0-9-]{8,80}$/.test(token)) return;
          for (const el of document.querySelectorAll('iframe,frame')) {
            if (el.contentWindow === event.source) { el.setAttribute('data-mv-frame', token); break; }
          }
        });
        if (window !== window.top) {
          const token = 'mv-' + Date.now().toString(36) + '-' + Math.random().toString(36).slice(2);
          window.webkit.messageHandlers.markviewAgentFrame.postMessage(token);
          window.parent.postMessage({__markviewAgentFrame:token}, '*');
        }
        """#
    }

    struct Target {
        var arguments: [String: Any]
        var entry: Frames.Entry?
    }
    static func target(_ args: [String: Any], in session: BrowserSession) -> Target? {
        guard let ref = (args["ref"] ?? args["frame_ref"]) as? String, ref.hasPrefix("f") else {
            return Target(arguments: args)
        }
        guard Frames.validRef(ref), let entry = session.agentFrames.entry(for: ref) else { return nil }
        var local = args
        local["ref"] = Frames.localRef(ref)
        return Target(arguments: local, entry: entry)
    }

    /// Bring the embedding frames into view and project child CSS coordinates
    /// through their borders and any CSS scaling into the main viewport.
    static func frameGeometry(_ target: Target, web: WKWebView, scroll: Bool) async -> (x: Double, y: Double, sx: Double, sy: Double)? {
        var result = (x: 0.0, y: 0.0, sx: 1.0, sy: 1.0)
        for hop in target.entry?.chain ?? [] {
            let reply = await script(web, #"""
            const el = document.querySelector('[data-mv-frame="'+token+'"]');
            if (!el) return null;
            if (scroll) el.scrollIntoView({block:'center',inline:'center',behavior:'instant'});
            const r = el.getBoundingClientRect();
            const sx = r.width / (el.offsetWidth || r.width), sy = r.height / (el.offsetHeight || r.height);
            return JSON.stringify({x:r.x+el.clientLeft*sx,y:r.y+el.clientTop*sy,sx,sy});
            """#, ["token": hop.token, "scroll": scroll], in: hop.parent) { $0 as? String ?? "" }
            guard !reply.isError, let data = reply.text.data(using: .utf8),
                  let r = (try? JSONSerialization.jsonObject(with: data)) as? [String: Double],
                  let x = r["x"], let y = r["y"], let sx = r["sx"], let sy = r["sy"] else { return nil }
            result.x += x * result.sx; result.y += y * result.sy
            result.sx *= sx; result.sy *= sy
        }
        return result
    }
}
