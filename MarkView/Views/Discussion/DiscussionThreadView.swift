import SwiftUI
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The conversation of a discussion as a web page (`Editor/discussion.html`): each answer drawn in the form that fits it.
/// Swift sends the turns and the live answer; the page requests drawing saves and Markdown copies.
struct DiscussionThreadView: NSViewRepresentable {
    var turns: [DiscussionTurn]
    var live: DiscussionStore.Live?
    var mediaFolder: URL?
    /// The project the discussion is about, and how a file of it is opened when a link to it is clicked.
    var root: URL?
    var openFile: (URL, Int?) -> Void = { _, _ in }
    @EnvironmentObject private var theme: WindowTheme

    static var pageURL: URL? { Bundle.main.url(forResource: "discussion", withExtension: "html", subdirectory: "Editor") }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WebHost.makeConfiguration(content: .init(
            handlers: [.message("discussion", context.coordinator.messages)],
            userScripts: [
                // `mvBridge.send` in the page validates every message against the contract (AR-28).
                context.coordinator.messages.contract.userScript,
                // The first paint already has this window's theme; later changes arrive through `mvSetTheme`.
                WKUserScript(source: theme.firstPaintScript, injectionTime: .atDocumentStart, forMainFrameOnly: true),
            ]))
        let view = WebHost.makeWebView(configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.setValue(false, forKey: "drawsBackground")
        context.coordinator.view = view
        if let page = Self.pageURL { view.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent()) }
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.root = root
        context.coordinator.openFile = openFile
        context.coordinator.update(turns: turns, live: live, mediaFolder: mediaFolder, theme: theme.webArguments)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        weak var view: WKWebView?
        var root: URL?
        var openFile: (URL, Int?) -> Void = { _, _ in }
        /// The page's messages (channel "discussion" of `bridge-contract.json`).
        let messages = TypedWebBridge(channel: "discussion")
        private var ready = false
        private var sentTurns: [DiscussionTurn]?
        private var sentLive: DiscussionStore.Live??
        private var sentTheme: WebThemeArguments?
        private var sentMediaFolder: URL?
        private var mediaDataCache: [String: String] = [:]
        private var wanted: (turns: [DiscussionTurn], live: DiscussionStore.Live?, mediaFolder: URL?, theme: WebThemeArguments)?

        func update(turns: [DiscussionTurn], live: DiscussionStore.Live?, mediaFolder: URL? = nil, theme: WebThemeArguments) {
            if mediaFolder != wanted?.mediaFolder { mediaDataCache.removeAll() }
            wanted = (turns, live, mediaFolder, theme)
            flush()
        }

        private func flush() {
            guard ready, let view, let wanted else { return }
            if sentTheme != wanted.theme { sentTheme = wanted.theme; call("window.mvSetTheme", wanted.theme.list, on: view) }
            if sentTurns != wanted.turns || sentMediaFolder != wanted.mediaFolder {
                sentTurns = wanted.turns
                sentMediaFolder = wanted.mediaFolder
                // The page takes the turns as one JSON text and parses it itself.
                let payload = wanted.turns.map { turn -> [String: Any] in
                    var item: [String: Any] = [
                        "question": turn.question,
                        "answer": hydrateImages(in: turn.answer, mediaFolder: wanted.mediaFolder)
                    ]
                    if !turn.replies.isEmpty {
                        item["replies"] = turn.replies.map { replyPayload($0, mediaFolder: wanted.mediaFolder) }
                    }
                    return item
                }
                call("window.mvSetTurns", [Self.json(payload)], on: view)
            }
            // Also true before anything was sent, when there is no live answer to compare with.
            if sentLive.map({ $0 != wanted.live }) ?? true {
                sentLive = .some(wanted.live)
                if let live = wanted.live {
                    var item: [String: Any] = [
                        "question": live.question,
                        "text": hydrateImages(in: live.text, mediaFolder: wanted.mediaFolder),
                        "status": live.status,
                        "stepIndex": live.stepIndex,
                        "stepCount": live.stepCount
                    ]
                    if let name = live.authorName { item["authorName"] = name }
                    if let role = live.authorRole { item["authorRole"] = role }
                    if let color = live.authorColor { item["authorColor"] = color }
                    if !live.completedReplies.isEmpty {
                        item["completedReplies"] = live.completedReplies.map { replyPayload($0, mediaFolder: wanted.mediaFolder) }
                    }
                    call("window.mvSetLive", [Self.json(item)], on: view)
                } else {
                    call("window.mvSetLive", [NSNull()], on: view)
                }
            }
        }

        private func replyPayload(_ reply: DiscussionReply, mediaFolder: URL?) -> [String: Any] {
            var dict: [String: Any] = [
                "id": reply.id,
                "authorName": reply.authorName,
                "answer": hydrateImages(in: reply.answer, mediaFolder: mediaFolder)
            ]
            if let role = reply.authorRole { dict["authorRole"] = role }
            if let color = reply.authorColor { dict["authorColor"] = color }
            return dict
        }

        /// Replaces local `file` references inside ````image` JSON blocks with cached `data:image/png;base64,...` URIs so
        /// `discussion.html` stays sandboxed under `img-src 'self' data:`.
        private func hydrateImages(in markdown: String, mediaFolder: URL?) -> String {
            guard let mediaFolder, markdown.contains("```image") else { return markdown }
            let pattern = #"```image\s*\n([\s\S]*?)\n```"#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return markdown }
            let ns = markdown as NSString
            let matches = regex.matches(in: markdown, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { return markdown }
            var result = markdown
            for match in matches.reversed() where match.numberOfRanges >= 2 {
                let rawJSON = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard let data = rawJSON.data(using: .utf8),
                      var obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let file = obj["file"] as? String, !file.contains("/"), !file.contains("..") else { continue }
                let dataURL: String
                if let cached = mediaDataCache[file] {
                    dataURL = cached
                } else {
                    let fileURL = mediaFolder.appendingPathComponent(file)
                    guard let png = try? Data(contentsOf: fileURL), !png.isEmpty else { continue }
                    let encoded = "data:image/png;base64," + png.base64EncodedString()
                    mediaDataCache[file] = encoded
                    dataURL = encoded
                }
                obj["dataUrl"] = dataURL
                guard let encodedData = try? JSONSerialization.data(withJSONObject: obj),
                      let encodedJSON = String(data: encodedData, encoding: .utf8),
                      let range = Range(match.range, in: result) else { continue }
                result.replaceSubrange(range, with: "```image\n\(encodedJSON)\n```")
            }
            return result
        }

        /// Calls a function of the discussion page (`JS.call`: the arguments are JSON, never script text).
        private func call(_ function: String, _ args: [Any], on view: WKWebView) {
            guard let script = JS.call(function, args: args) else { return }
            view.evaluateJavaScript(script)
        }

        /// A plain JSON value as text. Takes no `Any` downcasts: an empty array casts to every array type, which once recursed forever.
        private static func json(_ value: Any) -> String {
            guard JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value) else { return "[]" }
            return String(data: data, encoding: .utf8) ?? "[]"
        }

        override init() {
            super.init()
            messages.on(DiscussionMessage.Ready.self) { [weak self] _ in
                guard let self else { return }
                ready = true
                sentTurns = nil; sentLive = nil; sentTheme = nil
                flush()
            }
            messages.on(DiscussionMessage.Copy.self) { message in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(message.payload.text, forType: .string)
            }
            messages.on(DiscussionMessage.Save.self) { message in
                let save = message.payload
                let bytes = save.base64 == true ? Data(base64Encoded: save.data) : save.data.data(using: .utf8)
                guard let bytes else { return }
                DispatchQueue.main.async { Self.save(bytes, suggested: save.name) }
            }
        }

        private static func save(_ data: Data, suggested: String) {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = suggested
            panel.begin { response in
                guard response == .OK, let url = panel.url else { return }
                do {
                    try data.write(to: url, options: .atomic)
                } catch {
                    AppLog.store.error("Could not save the file of a discussion answer: \(error.localizedDescription)")
                }
            }
        }

        /// A web address opens in the browser; anything else names a file of the project.
        private func follow(_ url: URL) {
            if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
                return
            }
            guard let root, case .file(let file, let line) = TerminalLink.resolve(
                Self.written(url, page: DiscussionThreadView.pageURL), directory: root) else {
                NSSound.beep()
                return
            }
            openFile(file, line)
        }

        /// The link as the answer wrote it: the page resolved a relative one against its own folder.
        nonisolated static func written(_ url: URL, page: URL?) -> String {
            let fragment = url.fragment.map { "#" + $0 } ?? ""
            guard url.isFileURL else { return url.absoluteString.removingPercentEncoding ?? url.absoluteString }
            let folder = (page?.deletingLastPathComponent().standardizedFileURL.path ?? "") + "/"
            let path = url.standardizedFileURL.path
            return (path.hasPrefix(folder) ? String(path.dropFirst(folder.count)) : path) + fragment
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                follow(url)
                decisionHandler(.cancel)
            } else if action.targetFrame == nil {
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}
