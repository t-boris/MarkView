import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension DeploymentDiscovery {
    /// Databases and caches that docs name on localhost; they are services, not the app.
    private static let serviceLocalPorts: Set<Int> = [5432, 3306, 6379, 27017, 9200, 5672]

    /// The ports a dev server takes when its script names none; the first tool the script mentions counts.
    private static let defaultScriptPorts: [(word: String, port: Int, title: String)] = [
        ("vite", 5173, "vite"), ("next ", 3000, "next"), ("react-scripts", 3000, "react-scripts")
    ]

    /// What the project's files say about starting it on this Mac.
    private struct LocalRunFindings {
        var commands: [(command: String, evidence: String)] = []
        var ports: [Int] = []
        var portEvidence: [String] = []

        mutating func addPort(_ port: Int, _ source: String) {
            guard (1024...65535).contains(port), !DeploymentDiscovery.serviceLocalPorts.contains(port), !ports.contains(port) else { return }
            ports.append(port)
            portEvidence.append("\(source): port \(port)")
        }
    }

    /// How the project runs on this Mac: the command that starts it (package.json scripts, console scripts of
    /// pyproject.toml, manage.py) and the localhost ports the docs and scripts name. It starts nothing: the person or
    /// an agent does, and the checks show whether it is up.
    static func localRun(docs: [(String, String)], packages: [(String, String)], pyprojects: [(String, String)], hasVenv: Bool) -> DeploymentSuggestion? {
        var findings = LocalRunFindings()
        for (path, text) in packages { readScripts(of: text, path: path, into: &findings) }
        let allDocs = docs.map { $0.1 }.joined(separator: "\n")
        for (path, text) in pyprojects {
            if text.hasPrefix("# django") {
                findings.commands.append(("python manage.py runserver", "`\(path)`"))
                findings.addPort(8000, "`\(path)` (Django default)")
                continue
            }
            findings.commands += consoleScripts(of: text, path: path, docs: allDocs, hasVenv: hasVenv)
        }
        for (path, text) in docs { readLocalPorts(in: text, path: path, into: &findings) }
        return localSuggestion(findings)
    }

    /// The dev, start and serve scripts of a package.json at the top or one folder down.
    private static func readScripts(of text: String, path: String, into findings: inout LocalRunFindings) {
        let depth = path.split(separator: "/").count
        guard depth <= 2, let data = text.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let scripts = json["scripts"] as? [String: String] else { return }
        let prefix = depth == 2 ? "--prefix \(path.split(separator: "/")[0]) " : ""
        for key in ["dev", "start", "serve"] {
            guard let body = scripts[key] else { continue }
            findings.commands.append(("npm \(prefix)run \(key)", "`\(path)`: script \(key)"))
            if let port = matches(#"(?:--port[= ]|-p |PORT=)(\d{4,5})"#, in: body).first.flatMap({ Int($0[1]) }) {
                findings.addPort(port, "`\(path)` script \(key)")
            } else if let tool = defaultScriptPorts.first(where: { body.contains($0.word) }) {
                findings.addPort(tool.port, "`\(path)` (\(tool.title) default)")
            }
        }
    }

    private static func consoleScripts(of text: String, path: String, docs: String, hasVenv: Bool) -> [(command: String, evidence: String)] {
        guard let section = text.range(of: "[project.scripts]") else { return [] }
        let tail = text[section.upperBound...]
        let body = tail.range(of: "\n[").map { String(tail[..<$0.lowerBound]) } ?? String(tail)
        let names = matches(#"^\s*([A-Za-z0-9_.-]+)\s*="#, in: body).map { $0[1] }.filter { !$0.lowercased().contains("mcp") }
        // The script the docs mention comes first.
        return names.sorted(by: { docs.contains($0) && !docs.contains($1) }).map { name in
            ((hasVenv ? ".venv/bin/" : "") + name, "`\(path)`: console script \(name)")
        }
    }

    private static func readLocalPorts(in text: String, path: String, into findings: inout LocalRunFindings) {
        let addresses = matches(#"(?:localhost|127\.0\.0\.1|0\.0\.0\.0):(\d{4,5})\b"#, in: text).prefix(6)
        let flags = matches(#"(?:uvicorn|flask run|http\.server|--port)[^\n]*?(?:--port[= ]|-p |--port |\s)(\d{4,5})\b"#, in: text).prefix(3)
        for m in Array(addresses) + Array(flags) {
            if let port = Int(m[1]) { findings.addPort(port, "`\(path)`") }
        }
    }

    private static func localSuggestion(_ findings: LocalRunFindings) -> DeploymentSuggestion? {
        let commands = findings.commands, ports = findings.ports
        guard !commands.isEmpty || !ports.isEmpty else { return nil }
        var s = DeploymentSuggestion(id: "this-mac", name: "This Mac (local run)", kind: .local, confidence: !commands.isEmpty && !ports.isEmpty ? 75 : 55)
        for port in ports.prefix(3) {
            s.checks.append(DeploymentCheck(id: "http-\(port)", title: "App answers on port \(port)", kind: .http, target: "http://127.0.0.1:\(port)/"))
            s.checks.append(DeploymentCheck(id: "port-\(port)", title: "Port \(port) is listening", kind: .port, target: "127.0.0.1:\(port)"))
        }
        s.evidence = Array((commands.map(\.evidence) + findings.portEvidence).prefix(8))
        s.missing.append(startAdvice(commands.map(\.command)))
        if ports.isEmpty { s.missing.append("No local port found: add a port check in Edit once you know it.") }
        return s
    }

    private static func startAdvice(_ commands: [String]) -> String {
        guard let first = commands.first else {
            return "No start command found in package.json or pyproject.toml: the docs name a local port, so check how the app is started."
        }
        let others = commands.dropFirst().prefix(3).map { "`\($0)`" }.joined(separator: ", ")
        return "Start it from the project folder with `\(first)`" + (commands.count > 1 ? " (other options: " + others + ")." : ".")
    }
}
