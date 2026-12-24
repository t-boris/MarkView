import Foundation

// MARK: - External pages

/// A local stand-in for a page outside the application (REQ-010): an OAuth provider's sign-in, a checkout, any other site.
/// Nothing is sent to it. Continue as Test User returns to the address the request names, as if the person had signed in
/// or paid there, and goes back when it names none.
enum StudioExternalPage {
    /// The query parameters that name where a provider returns, in the order they are looked for.
    static let redirectParameters = ["redirect_uri", "redirect_to", "redirect_url", "return_to", "returnTo", "callbackUrl",
                                     "success_url", "next"]

    /// Where Continue goes: the address of the first redirect parameter (a path is the application's), with `code` and the
    /// original `state` added for an OAuth request (`response_type=code`); nil when the URL names none.
    static func returnURL(for url: URL, appOrigin: String?) -> URL? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 } }
        let wantsCode = (value("response_type") ?? "").split(separator: " ").contains("code")
        for name in redirectParameters {
            guard let raw = value(name), var components = redirectComponents(raw, appOrigin: appOrigin) else { continue }
            if wantsCode { addCode(to: &components, state: value("state")) }
            if let result = components.url { return result }
        }
        return nil
    }

    /// The parts of the web address a redirect parameter names; nil when it names none.
    private static func redirectComponents(_ raw: String, appOrigin: String?) -> URLComponents? {
        let target = raw.hasPrefix("/") && !raw.hasPrefix("//") ? appOrigin.flatMap { URL(string: $0 + raw) } : URL(string: raw)
        guard let target, let scheme = target.scheme?.lowercased(), ["http", "https"].contains(scheme), target.host != nil else { return nil }
        return URLComponents(url: target, resolvingAgainstBaseURL: false)
    }

    private static func addCode(to components: inout URLComponents, state: String?) {
        var added = ["code=" + StudioAuthMock.code]
        if let state { added.append("state=" + encodedValue(state)) }
        components.percentEncodedQuery = ([components.percentEncodedQuery ?? ""].filter { !$0.isEmpty } + added).joined(separator: "&")
    }

    private static func encodedValue(_ text: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+#?")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    /// The simulated page for `url`. `returnTo` nil: Continue goes back.
    static func html(for url: URL, returnTo: URL?, user: StudioJSON) -> String {
        let host = url.host ?? url.absoluteString
        let email = user["email"]?.stringValue ?? user["name"]?.stringValue ?? "the test user"
        let action: String
        if let returnTo {
            let shown = (returnTo.scheme.map { $0 + "://" } ?? "") + (returnTo.host ?? "") + (returnTo.port.map { ":\($0)" } ?? "") + returnTo.path
            action = "<p>Continue signs in as the scenario's test user <code>\(escape(email))</code> and returns to <code>\(escape(shown))</code>.</p>\n"
                + "<a id=\"continue\" class=\"button\" href=\"\(escape(returnTo.absoluteString))\">Continue as Test User</a>"
        } else {
            action = "<p>The request names no address to return to, so Continue goes back to the application.</p>\n"
                + "<a id=\"continue\" class=\"button\" href=\"#\" onclick=\"history.back(); return false;\">Continue as Test User</a>"
        }
        return page(title: "Simulated sign-in / external page — nothing is sent",
                    body: "<p>The application opened <code>\(escape(host))</code>. MarkView UI Studio is a mock-up: it does not contact that "
                        + "site, and this page stands in for it.</p>\n" + action)
    }

    /// A Studio page in the style of the simulated external page (also used to say why a navigation stopped).
    static func page(title: String, body: String) -> String {
        """
        <!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(title))</title>
        <style>
        :root { color-scheme: light dark; --bg: #f5f6f8; --card: #ffffff; --text: #1c2027; --dim: #5a6270; --accent: #2f6fde; --line: #dde1e8; }
        @media (prefers-color-scheme: dark) { :root { --bg: #17191d; --card: #22252b; --text: #e7e9ed; --dim: #a1a8b4; --accent: #5b93ff; --line: #353943; } }
        body { margin: 0; min-height: 100vh; box-sizing: border-box; padding: 16px; display: flex; align-items: center; justify-content: center;
               background: var(--bg); color: var(--text); font: 15px/1.5 -apple-system, BlinkMacSystemFont, system-ui, sans-serif; }
        main { width: 100%; max-width: 460px; background: var(--card); border: 1px solid var(--line); border-radius: 12px; padding: 28px; }
        .badge { font-size: 12px; font-weight: 600; letter-spacing: .04em; text-transform: uppercase; color: var(--dim); }
        h1 { font-size: 20px; line-height: 1.3; margin: 6px 0 14px; }
        p { margin: 0 0 12px; color: var(--dim); }
        code { font: 13px ui-monospace, Menlo, monospace; color: var(--text); word-break: break-all; }
        .button { display: inline-block; margin-top: 6px; padding: 10px 18px; border-radius: 8px; background: var(--accent); color: #fff;
                  font-weight: 600; text-decoration: none; }
        </style></head>
        <body><main>
        <div class="badge">MarkView UI Studio · mock-up</div>
        <h1>\(escape(title))</h1>
        \(body)
        </main></body></html>
        """
    }

    static func escape(_ text: String) -> String {
        var out = ""
        for character in text {
            switch character {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default: out.append(character)
            }
        }
        return out
    }
}

/// A session's navigations that leave the application (REQ-010).
struct StudioSimulatedNavigation {
    /// The simulated page being loaded, which the navigation policy allows once.
    var pending: URL?
    /// The page runtime is out while a simulated page is shown.
    var runtimePaused = false
    /// Bumped by every navigation that is followed, so an older one's late answer is dropped.
    var serial = 0
    /// The last navigation the policy cancelled to answer it: its "frame load interrupted" is no failure.
    var cancelled: URL?

    static func samePage(_ a: URL, _ b: URL) -> Bool {
        func path(_ url: URL) -> String { url.path.isEmpty ? "/" : url.path }
        return StudioBridge.Origin(url: a) == StudioBridge.Origin(url: b) && path(a) == path(b)
    }
}
