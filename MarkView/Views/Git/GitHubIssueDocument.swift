import SwiftUI
import AppKit
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: Issue text (GitHub's HTML)

/// The page of an issue: its text and comments in GitHub's own rendering, styled like the app.
enum GitHubIssueDocument {
    /// `textSize` is the editor slider's document size (body text); `uiScale` the interface
    /// scale (card headers).
    struct Typography {
        var textSize: Double = EditorTextSize.defaultSize
        var uiScale: CGFloat = 1
    }

    static func html(issue: GHIssue, rendered: GHIssueHTML, palette: ThemePalette, typography: Typography = Typography()) -> String {
        html(author: issue.author?.login, createdAt: issue.createdAt, rendered: rendered, palette: palette, typography: typography)
    }

    /// What a review entry says it did.
    static func verb(for label: String?) -> String {
        switch label?.uppercased() {
        case nil: return "commented"
        case "APPROVED": return "approved"
        case "CHANGES_REQUESTED": return "requested changes"
        case "DISMISSED": return "had a review dismissed"
        case "COMMENTED": return "reviewed"
        default: return "commented on <code>\(label ?? "")</code>"
        }
    }

    static func html(author: String?, createdAt: String?, rendered: GHIssueHTML, palette: ThemePalette,
                     typography: Typography = Typography()) -> String {
        let opening = GHIssueHTML.Comment(author: author, avatar: nil, createdAt: createdAt, html: rendered.body, label: nil)
        var cards = card(opening, first: true)
        for comment in rendered.comments {
            cards += card(comment, first: false)
        }
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <style>
        \(styleSheet(palette: palette, typography: typography))
        </style></head><body><main>\(cards)</main></body></html>
        """
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// One entry of the conversation; the first one is the text that opened it.
    private static func card(_ entry: GHIssueHTML.Comment, first: Bool) -> String {
        let who = escape(entry.author ?? "someone")
        let picture = entry.avatar.flatMap { URL(string: $0) }.map { "<img class=\"avatar\" src=\"\(escape($0.absoluteString))&s=48\" alt=\"\">" } ?? ""
        let body = entry.html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "<p class=\"muted\"><em>No description provided.</em></p>" : entry.html
        return """
        <section class="card\(first ? " first" : "")">
          <header>\(picture)<b>\(who)</b> <span class="muted">\(first ? "opened" : verb(for: entry.label.map { $0.contains(":") ? escape($0) : $0 })) \(escape(GHDate.ago(entry.createdAt)))</span></header>
          <div class="markdown-body">\(body)</div>
        </section>
        """
    }

    private static func styleSheet(palette: ThemePalette, typography: Typography) -> String {
        let bodySize = 14 * EditorTextSize.validated(typography.textSize) / EditorTextSize.defaultSize
        let headerSize = 13 * Double(typography.uiScale)
        let dark = palette.isDark
        let c = (bg: palette.bg.hex, card: palette.bgSidebar.hex, text: palette.text.hex, muted: palette.textDim.hex,
                 border: palette.border.hex, link: palette.blue.hex, code: palette.bgHover.hex)
        return """
        :root { color-scheme: \(dark ? "dark" : "light"); }
        body { margin: 0; padding: 16px 20px 24px; background: \(c.bg); color: \(c.text);
               font: \(bodySize)px/1.6 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; }
        main { max-width: 860px; }
        .card { border: 1px solid \(c.border); border-radius: 8px; margin: 0 0 16px; overflow: hidden; }
        .card header { display: flex; align-items: center; gap: 8px; padding: 8px 14px; background: \(c.card);
                       border-bottom: 1px solid \(c.border); font-size: \(headerSize)px; }
        .avatar { width: 22px; height: 22px; border-radius: 50%; }
        .muted { color: \(c.muted); }
        .markdown-body { padding: 12px 16px; word-wrap: break-word; }
        .markdown-body > :first-child { margin-top: 0; }
        .markdown-body > :last-child { margin-bottom: 0; }
        a { color: \(c.link); text-decoration: none; } a:hover { text-decoration: underline; }
        h1, h2, h3, h4, h5, h6 { margin: 20px 0 10px; line-height: 1.25; font-weight: 600; }
        h1 { font-size: 1.6em; } h2 { font-size: 1.35em; } h3 { font-size: 1.15em; }
        h1, h2 { padding-bottom: .3em; border-bottom: 1px solid \(c.border); }
        p, ul, ol, blockquote, table, pre, details { margin: 0 0 12px; }
        ul, ol { padding-left: 2em; }
        li + li { margin-top: .25em; }
        ul.contains-task-list { list-style: none; padding-left: 1.2em; }
        .task-list-item input { margin: 0 .4em 0 -1.2em; vertical-align: middle; }
        blockquote { padding: 0 1em; color: \(c.muted); border-left: .25em solid \(c.border); }
        code, tt { font: 12px "SF Mono", Menlo, monospace; background: \(c.code); padding: .15em .35em; border-radius: 5px; }
        pre { background: \(c.code); padding: 12px 14px; border-radius: 6px; overflow: auto; }
        pre code { background: none; padding: 0; font-size: 12px; line-height: 1.45; }
        table { border-collapse: collapse; display: block; overflow: auto; }
        th, td { border: 1px solid \(c.border); padding: 6px 12px; }
        tr:nth-child(2n) { background: \(c.card); }
        img { max-width: 100%; height: auto; border-radius: 4px; }
        hr { border: 0; height: 1px; background: \(c.border); margin: 20px 0; }
        details summary { cursor: pointer; }
        .user-mention, .issue-link { font-weight: 600; }
        """
    }
}

/// Shows HTML from GitHub: scripts off, links open in the browser, images load from GitHub.
struct GitHubHTMLView: NSViewRepresentable {
    let document: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let view = WebHost.makeWebView(configuration: WebHost.makeConfiguration(
            dataStore: .nonPersistent, permissions: .init(javaScript: false)))
        view.navigationDelegate = context.coordinator
        view.setValue(false, forKey: "drawsBackground")
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        guard context.coordinator.shown != document else { return }
        context.coordinator.shown = document
        view.loadHTMLString(document, baseURL: URL(string: "https://github.com/"))
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var shown: String?

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            // Only the page itself loads here; a clicked link opens in the browser.
            if action.navigationType == .linkActivated, let url = action.request.url {
                if url.scheme == "https" || url.scheme == "http" || url.scheme == "mailto" { NSWorkspace.shared.open(url) }
                decisionHandler(.cancel)
                return
            }
            decisionHandler(action.navigationType == .other ? .allow : .cancel)
        }
    }
}
