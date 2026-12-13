import Foundation

extension OrganismSystemSites {
    /// A conditional exit from one local body. The classification comes from
    /// the predicate spelling. The exit and continuation require control evidence.
    public struct Check: Codable, Equatable, Sendable {
        public let kind: String
        public let rule: String
        public let condition: String
        public let source: OrganismSourceLocation
        public let rejection: Site
        public let continuation: Site?
        public let functionId: String?
        public let entry: OrganismSourceLocation
    }

    private static func category(_ rule: String) -> String? {
        switch rule.split(separator: ".").last?.lowercased() {
        case "validate", "validatepayload", "validateschema", "isvalid", "isvalidpayload", "validateinput",
             "validaterequest", "validateshape", "isvalidmessage":
            return "Shape validation"
        case "authenticate", "verifyidentity", "verifytoken", "verifyjwt", "requireauth", "isauthenticated",
             "verify_token", "checkidentity", "checkauth":
            return "Authentication"
        case "authorize", "isauthorized", "haspermission", "hasrole", "canaccess", "checkpermission",
             "requirerole", "isallowed", "checkaccess":
            return "Authorization"
        default: return nil
        }
    }

    static func inlineEnd(_ doc: Document, after start: Int) -> Int? {
        var depth = 1
        for i in start..<min(doc.code.count, start + 512) {
            for byte in doc.code[i].utf8 where byte == 123 || byte == 125 {
                depth += byte == 123 ? 1 : -1
                if depth == 0 { return i + 1 }
            }
        }
        return nil
    }

    /// Follow only a straight-line prefix and explicit, unconditional exits.
    /// Stop at an unsupported branch, nested body or possible transfer of control.
    static func checks(in doc: Document, entry: OrganismSourceLocation, end: Int, id: String?) -> [Check] {
        let limit = min(end, doc.code.count)
        guard entry.line > 0, entry.line < limit else { return [] }
        let header = doc.code[entry.line - 1]
        guard header.utf8.count <= 2048, header.contains(#/\{\s*(?:\w+\s+in\s*)?$/#) else { return [] }
        var result: [Check] = []
        func line(_ i: Int) -> String { doc.code[i].trimmingCharacters(in: .whitespaces) }
        func next(_ start: Int) -> Int {
            var i = start
            while i < limit, line(i).isEmpty { i += 1 }
            return i
        }
        var i = next(entry.line)
        while i < limit {
            let test = line(i)
            guard test.utf8.count <= 512 else { break }
            if test.contains(#/^(?:const|let|var)\s+\w+\s*=\s*[\w.]+;?$/#) {
                i = next(i + 1)
                continue
            }
            // Parenthesized JS, Go and Swift guard. Never classify an untested helper call.
            guard let head = test.firstMatch(of: #/^(if\s*\(?\s*!\s*|guard\s+)((?:\w+\.)*\w+)\s*\(([\w.,\s]*)\)\s*(\)?|else)\s*\{\s*(.*)$/#),
                  let kind = category(String(head.2)),
                  head.1.hasPrefix("guard") == (head.4 == "else") else { break }
            let start = i
            var body = String(head.5)
            if body.isEmpty {
                i = next(i + 1)
                guard i < limit else { break }
                body = line(i)
            }
            let rejectionIndex = i
            guard body.utf8.count <= 512, let exit = body.wholeMatch(of: #/(return|throw)\b([^{};]*)\s*;?\s*(\})?;?/#) else { break }
            if exit.3 == nil {
                i = next(i + 1)
                guard i < limit, line(i) == "}" else { break }
            }
            let outcome: String
            if let status = exit.2.firstMatch(of: #/\.(?:sendStatus|status)\(\s*([1-5]\d\d)\s*\)/#) {
                outcome = "HTTP " + status.1
            } else {
                outcome = String(exit.1) + (exit.2.firstMatch(of: #/^\s+([\w.]+)/#).map { " " + $0.1 } ?? "")
            }
            i = next(i + 1)
            let continuation: Site?
            if i < limit, !line(i).hasPrefix("}") {
                let op = line(i).firstMatch(of: #/(?:^|=\s*|return\s+)(?:await\s+)?([\w.]+)\(/#)
                continuation = Site(role: op.map { String($0.1) } ?? "Next statement", source: doc.address(i))
            } else { continuation = nil }
            // A stripped literal can leave an apparently empty argument.
            let predicate = head.3.contains("  ") ? head.2 + "(…)" : head.2 + "(" + head.3 + ")"
            result.append(Check(kind: kind, rule: String(head.2), condition: String(predicate),
                                source: doc.address(start), rejection: Site(role: outcome, source: doc.address(rejectionIndex)),
                                continuation: continuation, functionId: id, entry: entry))
        }
        return result
    }

    /// Additional receptors and exits. Keep only operation names, routing
    /// identifiers and formats. Arguments and document contents are private.
    static func localPort(_ code: String, raw: String, at site: OrganismSourceLocation) -> Port? {
        guard OrganismTextScan.containsAny(code, [
            "addEventListener", "Button(", "arguments", "Args", "argv", "flag.", "process.", "sys.", "os.",
            "Subprocess.", "subprocess.", "posix_spawn(", "forkpty(", "fs.", "AtomicFile."
        ]) else { return nil }
        func port(_ kind: String, _ op: String, _ direction: String, _ peer: String, _ format: String) -> Port {
            Port(mechanism: kind, operation: op, direction: direction, source: site, destination: peer, format: format)
        }
        if code.contains(".addEventListener("),
           let action = raw.firstMatch(of: #/\.addEventListener\(\s*["']([\w-]+)["']\s*,\s*(\w+)\s*\)/#) {
            var p = port("UI", String(action.1), "inbound", "Browser user", "DOM event")
            p.handler = String(action.2)
            return p
        }
        if let action = code.firstMatch(of: #/\bButton\(\s*,\s*action:\s*(\w+)\s*\)/#) {
            var p = port("UI", "Button", "inbound", "User", "SwiftUI action")
            p.handler = String(action.1)
            return p
        }
        if code.contains(#/\bButton\(\s*\)\s*\{\s*$/#) {
            var p = port("UI", "Button", "inbound", "User", "SwiftUI action")
            p.inlineHandler = true
            return p
        }
        if let args = code.firstMatch(of: #/\b(CommandLine\.arguments|os\.Args|process\.argv|sys\.argv|flag\.Parse)\b/#) {
            return port("CLI", String(args.1), "inbound", "Command line", "Arguments")
        }
        if let stream = code.firstMatch(of: #/\b((?:process|sys)\.(stdin|stdout|stderr)\.(?:read|write)|(?:os\.(Stdin|Stdout|Stderr))\.(?:Read|Write))\(/#) {
            let name = String(stream.2 ?? stream.3 ?? "").lowercased()
            return port("Stream", String(stream.1), name == "stdin" ? "inbound" : "outbound", name, "Byte stream")
        }
        if let launch = code.firstMatch(of: #/\b(Subprocess\.(?:runBlocking|run|start)|child_process\.(?:spawn|execFile)|subprocess\.(?:Popen|run)|posix_spawn|forkpty)\(/#) {
            let tool = raw.firstMatch(of: #/\.(?:spawn|execFile)\(\s*["']([\w./-]+)["']/#)
            return port("Process", String(launch.1), "outbound", tool.map { String($0.1) } ?? "Child process", "Launch arguments")
        }
        if let event = code.firstMatch(of: #/\b(fs\.watch)\(\s*\w*\s*,\s*(\w+)\s*\)/#) {
            var p = port("File", String(event.1), "inbound", "Filesystem", "Change event")
            p.handler = String(event.2)
            return p
        }
        if let file = code.firstMatch(of: #/\b(fs\.(?:readFile|writeFile)(?:Sync)?|os\.(?:ReadFile|WriteFile)|AtomicFile\.write)\(/#) {
            return port("File", String(file.1), file.1.lowercased().contains("read") ? "inbound" : "outbound",
                        "Filesystem", "File bytes")
        }
        return nil
    }
}
