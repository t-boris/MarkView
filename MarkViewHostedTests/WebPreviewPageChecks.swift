// The page converter in WebKit, and the dialogs a page raises.
import AppKit
import WebKit
import XCTest

@testable import MarkView

/// Converter in WebKit.
@MainActor
struct WebPreviewPageChecks: WebPreviewChecking {
    let report: WebPreviewReport

    private static let html = """
    <html><head><title>Sample Page</title></head><body>
    <nav><a href="/">Home</a> <a href="/blog">Blog</a></nav>
    <header><h1>Site name</h1></header>
    <article>
    <h1>Main title</h1>
    <p>Intro with <strong>bold</strong>, <em>italic</em>, <code>x = 1</code> and a <a href="/docs/a b">link</a>.</p>
    <h2>List</h2>
    <ul><li>One</li><li>Two<ul><li>Two A</li></ul></li><li><input type="checkbox" checked> Done</li></ul>
    <ol start="3"><li>Third</li><li>Fourth</li></ol>
    <pre><code class="language-swift">let a = 1
    print(a)</code></pre>
    <blockquote><p>Quoted line</p></blockquote>
    <table><tr><th>Name</th><th>Value</th></tr><tr><td>a|b</td><td>2</td></tr></table>
    <p id="sel">Selected <b>words</b> here.</p>
    <img src="/img/logo.png" alt="Logo">
    <div style="display:none">hidden text</div>
    <script>var secret = 1;</script>
    </article>
    <footer>Copyright</footer>
    </body></html>
    """

    func run() {
        BrowserSession.captureScriptURL = Bundle.main.url(forResource: "markview-page-markdown", withExtension: "js", subdirectory: "Editor/js")
        let prompts = ScriptedPrompts()
        let session = BrowserSession(url: nil, prompts: prompts)
        _ = session.webView.perform(NSSelectorFromString("saveSelection"))
        check("selection save reaches its browser session", session.saveRequest == .selection)
        session.saveRequest = nil
        _ = session.webView.perform(NSSelectorFromString("savePageAsPDF"))
        check("PDF save reaches its browser session", session.saveRequest == .page && session.saveFormat == .pdf)
        session.saveRequest = nil
        session.saveFormat = .markdown
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { session.close(); window.close() }
        window.contentView = session.webView
        session.webView.loadHTMLString(Self.html, baseURL: URL(string: "https://example.com/post/")!)
        spin(until: { !session.webView.isLoading && session.title == "Sample Page" })
        guard capturedPage(of: session) else { return }
        selection(of: session)
        dialogs(of: session, answeredBy: prompts)
    }

    func spin(until done: () -> Bool, timeout: TimeInterval = 15) {
        let end = Date().addingTimeInterval(timeout)
        while !done() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
    }

    func capture(_ mode: PageCapture.Mode, of session: BrowserSession) -> PageCapture? {
        var result: PageCapture?
        var done = false
        Task { @MainActor in
            result = try? await session.capture(mode)
            done = true
        }
        spin(until: { done })
        return result
    }

    /// Returns false when the page could not be captured.
    func capturedPage(of session: BrowserSession) -> Bool {
        guard let page = capture(.page, of: session) else { check("page captured", false); return false }
        let md = page.markdown
        check("page title", page.title == "Sample Page")
        check("article chosen, chrome dropped", md.hasPrefix("# Main title") && !md.contains("Home") && !md.contains("Copyright") && !md.contains("Site name"), md)
        check("inline marks", md.contains("Intro with **bold**, *italic*, `x = 1` and a [link](https://example.com/docs/a%20b)."), md)
        check("nested list", md.contains("- One\n- Two\n  - Two A\n- [x] Done"), md)
        check("ordered list start", md.contains("3. Third\n4. Fourth"), md)
        check("fenced code with language", md.contains("```swift\nlet a = 1\nprint(a)\n```"), md)
        check("blockquote", md.contains("> Quoted line"), md)
        check("table", md.contains("| Name | Value |\n| --- | --- |\n| a\\|b | 2 |"), md)
        check("image absolute", md.contains("![Logo](https://example.com/img/logo.png)"), md)
        check("hidden and script dropped", !md.contains("hidden text") && !md.contains("secret"), md)
        return true
    }

    func selection(of session: BrowserSession) {
        var selected = false
        session.webView.evaluateJavaScript("""
            var r = document.createRange(); r.selectNodeContents(document.getElementById('sel'));
            var s = getSelection(); s.removeAllRanges(); s.addRange(r); true
            """) { _, _ in selected = true }
        spin(until: { selected })
        let excerpt = capture(.selection, of: session)
        check("selection", excerpt?.hasSelection == true && excerpt?.markdown == "Selected **words** here.", excerpt?.markdown ?? "nil")
        // The page cannot reach the converter: it lives in the client content world.
        var pageSees: Any?
        var asked = false
        session.webView.evaluateJavaScript("typeof window.markviewPageMarkdown") { value, _ in pageSees = value; asked = true }
        spin(until: { asked })
        check("isolated from the page", (pageSees as? String) == "undefined", "\(String(describing: pageSees))")
    }

    func pageAnswer(_ script: String, in session: BrowserSession) -> Any? {
        var value: Any?
        var answered = false
        session.webView.evaluateJavaScript(script) { result, _ in value = result; answered = true }
        spin(until: { answered })
        return value
    }

    /// The page's own alert and confirm reach the person through the prompter the tab was given (AR-22), under the page's host.
    func dialogs(of session: BrowserSession, answeredBy prompts: ScriptedPrompts) {
        prompts.script = [.press("OK")]
        let accepted = pageAnswer("confirm('Delete the draft?')", in: session) as? Bool
        check("page confirm: OK answers true", accepted == true, "\(String(describing: accepted))")
        check("page confirm: asked under the page's host, with its text and OK first",
              prompts.asked.last == UserPrompt(title: "example.com", detail: "Delete the draft?", buttons: ["OK", "Cancel"]),
              "\(String(describing: prompts.asked.last))")
        prompts.script = [.press("Cancel")]
        let declined = pageAnswer("confirm('Delete the draft?')", in: session) as? Bool
        check("page confirm: Cancel answers false", declined == false, "\(String(describing: declined))")
        prompts.script = [.dismiss]
        let unanswered = pageAnswer("confirm('Delete the draft?')", in: session) as? Bool
        check("page confirm: no answer is a refusal, and the page is not left waiting", unanswered == false, "\(String(describing: unanswered))")
        prompts.script = [.press("OK")]
        _ = pageAnswer("alert('Saved'); 1", in: session)
        check("page alert: shown as a notice with the page's text",
              prompts.asked.last == UserPrompt(title: "example.com", detail: "Saved", buttons: []), "\(String(describing: prompts.asked.last))")
        prompts.script = []
        check("page alert: a notice nobody answers does not hold the page", pageAnswer("alert('Again'); 2", in: session) as? Int == 2)
    }
}
