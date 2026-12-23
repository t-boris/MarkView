import Foundation

/// The defect of a screen that clears the element its own loading container sits in (BUG-062, BUG-064).
extension PrototypeAudit {
    // MARK: - The loader defect (BUG-062, narrowed by BUG-064)

    /// Why the screen `content` ends up empty although it renders. The element a loading container sits in (`root.append(App.load(...))`)
    /// is cleared by code that runs before the callback of `App.load` returns (`root.replaceChildren(...)`, `root.innerHTML = ...`, in the
    /// callback or in a function it calls), and the callback then returns the host or takes its children (`root.childNodes`) into what it
    /// returns. Clearing takes the container out of the page; `App.load` then puts the returned element into that detached container, so the
    /// content that was in the host leaves the page with it and nothing is shown, with no JavaScript error (strikedesk's trade.js).
    ///
    /// Clearing alone is not the defect: a callback that draws into the host itself and returns nothing, or a retry handler that redraws the
    /// host later (a function literal inside the callback, which does not run before it returns), leaves a working screen (BUG-064: such
    /// shapes made seven screens of the vivaa client-web-app look broken, one of them the gallery). Nil when the file has no such pattern.
    /// A text scan, not a parser: it follows calls to functions the file defines, up to `loadCallDepth` levels, and reads nothing inside
    /// function literals; what it misses the preview check finds when the screen renders blank.
    static func loadProblem(id: String, content: String) -> String? {
        let code = withoutComments(content)
        guard code.contains("App") && code.contains("load") else { return nil }
        let hosts = loadHosts(in: code)
        guard !hosts.isEmpty else { return nil }
        let functions = functionBodies(in: code)
        for host in hosts {
            guard let body = callbackBody(of: host.callback, functions: functions) else { continue }
            let own = withoutFunctionLiterals(body)
            guard takesHost(host.name, in: own) else { continue }
            if let hit = clearingCall(of: host.name, in: own, functions: functions) {
                return loadMessage(id: id, host: host.name, how: hit.how, through: hit.through)
            }
        }
        return nil
    }

    /// How the callback's body `own` clears `host`: itself (`through` nil), or in a function of the file it calls before it
    /// returns, followed breadth first.
    private static func clearingCall(of host: String, in own: String,
                                     functions: [String: String]) -> (how: String, through: String?)? {
        let clearing = clearsChildren(of: host)
        if let hit = firstMatch(clearing, in: own) { return (hit, nil) }
        var seen = Set<String>(), queue = calledNames(in: own).filter { functions[$0] != nil }.map { ($0, 1) }
        while !queue.isEmpty {
            let (name, depth) = queue.removeFirst()
            guard seen.insert(name).inserted, let function = functions[name] else { continue }
            let inner = withoutFunctionLiterals(function)
            if let hit = firstMatch(clearing, in: inner) { return (hit, name) }
            if depth < loadCallDepth { queue += calledNames(in: inner).filter { functions[$0] != nil }.map { ($0, depth + 1) } }
        }
        return nil
    }

    private static let loadCallDepth = 4

    private static func loadMessage(id: String, host: String, how: String, through function: String?) -> String {
        let via = function.map { " (through \($0)())" } ?? ""
        return "screens/\(id).js: the callback of App.load runs `\(how)`\(via) on `\(host)`, the element the loading container is appended " +
            "to, and then returns `\(host)` or its child nodes. Clearing the host takes the container out of the page, so what the callback " +
            "returns goes into a detached element and the screen stays empty. Build the content in a new element and return that from the " +
            "callback; leave the children of `\(host)` alone."
    }

    /// The text of the callback's own body: a function literal's block or expression, or the body of the named function it refers to.
    /// `arguments` is the text of the call's arguments, starting at its "(".
    private static func callbackBody(of arguments: String, functions: [String: String]) -> String? {
        let inner = String(arguments.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        let heads = [#"^(?:async\s+)?function\s*[\w$]*\s*\([^)]*\)\s*\{"#,
                     #"^(?:async\s*)?(?:\([^)]*\)|[A-Za-z_$][\w$]*)\s*=>\s*\{"#]
        for pattern in heads {
            guard let regex = try? NSRegularExpression(pattern: pattern), let match = regex.firstMatch(in: inner, range: NSRange(location: 0, length: (inner as NSString).length)) else { continue }
            let open = match.range.location + match.range.length - 1
            guard let close = closing(of: Array(inner.utf16), open: open) else { return nil }
            return (inner as NSString).substring(with: NSRange(location: open, length: close - open))
        }
        if let regex = try? NSRegularExpression(pattern: #"^(?:async\s*)?(?:\([^)]*\)|[A-Za-z_$][\w$]*)\s*=>\s*"#),
           let match = regex.firstMatch(in: inner, range: NSRange(location: 0, length: (inner as NSString).length)) {
            // An expression body: up to the end of the argument.
            let rest = (inner as NSString).substring(from: match.range.location + match.range.length)
            return "{ return " + rest + " }"
        }
        if let regex = try? NSRegularExpression(pattern: #"^[A-Za-z_$][\w$]*$"#),
           regex.firstMatch(in: inner, range: NSRange(location: 0, length: (inner as NSString).length)) != nil { return functions[inner] }
        return nil
    }

    /// Whether `text` returns the host or reads its child nodes: what lets the cleared host's content end up in the returned element.
    private static func takesHost(_ name: String, in text: String) -> Bool {
        let n = NSRegularExpression.escapedPattern(for: name)
        // `[...root.children]` has the dots of the spread before the name; `a.root.children` is another object.
        let patterns = [#"(?:(?<![\w$.])|(?<=\.\.\.))"# + n + #"\s*\.\s*(?:childNodes|children|firstChild|firstElementChild|lastChild|lastElementChild)\b"#,
                        #"\breturn\s+"# + n + #"(?![\w$]|\s*[.(\[=])"#]
        let ns = text as NSString
        return patterns.contains { pattern in
            (try? NSRegularExpression(pattern: pattern))?.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil
        }
    }

    /// One `host.append(App.load(...))`: the host's name and the text of the call's arguments (the callback).
    private struct LoadHost { var name: String; var callback: String }

    private static func loadHosts(in code: String) -> [LoadHost] {
        let pattern = #"([A-Za-z_$][\w$]*)\s*\.\s*(?:append|appendChild|prepend|replaceChildren)\s*\(\s*App\s*\.\s*load\s*\("#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let text = code as NSString
        var out: [LoadHost] = []
        for match in regex.matches(in: code, range: NSRange(location: 0, length: text.length)) {
            let name = text.substring(with: match.range(at: 1))
            let open = match.range.location + match.range.length - 1   // the "(" of App.load(
            guard let close = closing(of: Array(code.utf16), open: open) else { continue }
            out.append(LoadHost(name: name, callback: text.substring(with: NSRange(location: open, length: close - open))))
        }
        return out
    }

    /// A regular expression for the ways `name` loses its children.
    private static func clearsChildren(of name: String) -> NSRegularExpression? {
        let n = NSRegularExpression.escapedPattern(for: name)
        return try? NSRegularExpression(pattern: #"(?<![\w$.])"# + n + #"\s*\.\s*(?:replaceChildren\s*\(|(?:innerHTML|textContent|innerText)\s*=(?!=))"#)
    }

    private static func firstMatch(_ regex: NSRegularExpression?, in text: String) -> String? {
        guard let regex else { return nil }
        let ns = text as NSString
        guard let found = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: found.range).trimmingCharacters(in: .whitespaces)
    }

    /// Names followed by "(" in `text`: candidates for the calls the code makes.
    private static func calledNames(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"(?<![\w$.])([A-Za-z_$][\w$]*)\s*\("#) else { return [] }
        let ns = text as NSString
        var names: [String] = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: match.range(at: 1))
            if !names.contains(name) { names.append(name) }
        }
        return names
    }

    /// The bodies of the functions a file defines by name (`function f() {}`, `const f = function () {}`, `const f = (a) => {}`).
    private static func functionBodies(in code: String) -> [String: String] {
        let patterns = [#"function\s+([A-Za-z_$][\w$]*)\s*\([^)]*\)\s*\{"#,
                        #"(?:const|let|var)\s+([A-Za-z_$][\w$]*)\s*=\s*(?:async\s*)?(?:function\s*[A-Za-z_$]*\s*\([^)]*\)|\([^)]*\)\s*=>|[A-Za-z_$][\w$]*\s*=>)\s*\{"#]
        let text = code as NSString
        let units = Array(code.utf16)
        var out: [String: String] = [:]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: code, range: NSRange(location: 0, length: text.length)) {
                let name = text.substring(with: match.range(at: 1))
                let open = match.range.location + match.range.length - 1   // the "{"
                guard out[name] == nil, let close = closing(of: units, open: open) else { continue }
                out[name] = text.substring(with: NSRange(location: open, length: close - open))
            }
        }
        return out
    }
}
