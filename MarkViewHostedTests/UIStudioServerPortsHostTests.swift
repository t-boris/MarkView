// Where the started server is, read from its processes and not from what it prints or what the project's files name (BUG-185).
import AppKit
import XCTest
@testable import MarkView

extension UIStudioLifetimeHostTests {
    /// A project started by `sh start.sh`, whose files name a port (`named`) nothing will listen on.
    private struct PortsProject {
        let root: URL
        let named: Int
        var target: WebAppTarget { WebAppTarget(folder: root, label: "app", command: "sh start.sh", ports: [named]) }
        var starts: Int {
            ((try? String(contentsOf: root.appendingPathComponent("starts.log"), encoding: .utf8)) ?? "").split(separator: "\n").count
        }
    }

    private func makePortsProject(_ name: String, start script: String) -> PortsProject {
        let fixture = makeFixture("ports-\(name)", page: "<!doctype html><html><body><h1>Started</h1></body></html>", autoRepair: false)
        try? ("echo started >> starts.log\n" + script + "\n").write(to: fixture.root.appendingPathComponent("start.sh"), atomically: true, encoding: .utf8)
        return PortsProject(root: fixture.root, named: fixture.port)
    }

    /// A process that only listens on `port`, started with the flag a runtime's debugger is asked for.
    private static func debugger(on port: Int) -> String {
        "python3 -c \"import socket,time; s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); "
            + "s.bind(('127.0.0.1', \(port))); s.listen(); time.sleep(600)\" --inspect=127.0.0.1:\(port)"
    }

    /// A server that answers every request on `port` with JSON, as an API beside the pages does.
    private static func api(on port: Int) -> String {
        "python3 -c \"import http.server\nclass H(http.server.BaseHTTPRequestHandler):\n"
            + "    def do_GET(self):\n        self.send_response(200); self.send_header('Content-Type', 'application/json'); self.end_headers(); self.wfile.write(b'{}')\n"
            + "    def log_message(self, *a): pass\n"
            + "http.server.HTTPServer(('127.0.0.1', \(port)), H).serve_forever()\""
    }

    /// The pages on `port`, with everything the server prints hidden, as a start script that swallows its child's output does.
    private static func pages(on port: Int) -> String { "python3 -m http.server \(port) --bind 127.0.0.1 > /dev/null 2>&1" }

    /// Opens a session on the project, waits until it is up or failed, and returns what the person sees.
    @MainActor private func open(_ project: PortsProject) async -> (port: Int?, owned: Bool, detail: String, log: [String]) {
        let session = StudioSession(root: project.root)
        let window = hostPageInvisibly(session)
        session.start(project.target)
        _ = await waitUntil(90) { session.appURL != nil || session.state == .failed }
        let seen = (session.appURL?.port, session.ownsServer, session.stateDetail, session.sessionLog.entries.map(\.text))
        await session.close()
        window.close()
        return seen
    }

    @MainActor func testTheAddressOfTheServerIsReadFromItsProcesses() async {
        defer { AIAssistantRunner.setTestRunner(nil) }
        let assistant = UIStudioAssistantFixture()
        assistant.answer = { _ in try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0) }
        AIAssistantRunner.setTestRunner(assistant.run)

        // The reported start: the script prints a note and hides the output of the server it runs; the runtime opens its
        // debugger first; the pages are on a port no file of the project names.
        var page = freePort(), other = freePort()
        var project = makePortsProject("silent", start: "echo 'DEBUG MODE'\n\(Self.debugger(on: other)) &\nsleep 2\nexec \(Self.pages(on: page))")
        var seen = await open(project)
        check("a server that prints no address is found on the port its processes listen on", seen.port == page && seen.owned,
              "page \(page) debugger \(other) named \(project.named) got \(seen.port ?? 0): \(seen.detail)")
        check("the log says the address was read from the processes", seen.log.contains { $0.contains("listens on port \(page)") && $0.contains("read from its processes") },
              seen.log.suffix(6).joined(separator: "\n"))
        check("the output of the start was not handed to the assistant", !assistant.requests.contains { $0.label == "ui-studio:start" })
        try? FileManager.default.removeItem(at: project.root)

        // Two ports and nothing of the processes chooses: the one that answers with a page.
        page = freePort(); other = freePort()
        project = makePortsProject("two", start: "\(Self.api(on: other)) &\nexec \(Self.pages(on: page))")
        seen = await open(project)
        check("of an API and the pages, the pages are opened", seen.port == page, "page \(page) api \(other) got \(seen.port ?? 0): \(seen.detail)")
        try? FileManager.default.removeItem(at: project.root)

        // The project's server already runs, on a port no file names: it is used and nothing is started.
        page = freePort()
        project = makePortsProject("running", start: "exec \(Self.pages(on: freePort()))")
        let running = Process()
        running.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        running.arguments = ["python3", "-m", "http.server", String(page), "--bind", "127.0.0.1"]
        running.currentDirectoryURL = project.root
        running.standardOutput = FileHandle.nullDevice
        running.standardError = FileHandle.nullDevice
        try? running.run()
        defer { running.terminate() }
        for _ in 0..<80 where await !WebAppPreview.isListening(page) { try? await Task.sleep(nanoseconds: 250_000_000) }
        seen = await open(project)
        check("a server of the project that already runs is used, whichever port it is on", seen.port == page && !seen.owned && project.starts == 0,
              "running \(page) got \(seen.port ?? 0) owned \(seen.owned) starts \(project.starts): \(seen.detail)")
        try? FileManager.default.removeItem(at: project.root)
    }

    @MainActor func testWhichPortServesThePages() {
        typealias Ports = WebAppPreview.ServerPorts
        // What the reported project's processes listen on: the pages and two debugger ports.
        let next = Ports(started: [8080, 9229, 9230], project: [8080, 9229, 9230], debugger: [9229, 9230])
        check("the only port that is no debugger serves the pages", WebAppPreview.pagePort(of: next, expected: [3000, 3001], settled: true) == 8080)
        check("a port the project does not name is not taken at the first look", WebAppPreview.pagePort(of: next, expected: [3000], settled: false) == nil)
        check("a port the project names is taken at once", WebAppPreview.pagePort(of: next, expected: [8080], settled: false) == 8080)
        check("a debugger alone is no server", WebAppPreview.pagePort(of: Ports(started: [9229], debugger: [9229]), expected: [], settled: true) == nil)
        check("several ports are not chosen between", WebAppPreview.pagePort(of: Ports(started: [4000, 5173]), expected: [], settled: true) == nil)
        check("of several ports the named one is taken", WebAppPreview.pagePort(of: Ports(started: [4000, 5173]), expected: [5173, 5174], settled: true) == 5173)
        check("a named port of a process working in the project counts", WebAppPreview.pagePort(of: Ports(project: [3000]), expected: [3000], settled: false) == 3000)
        check("another port of a process the session did not start does not", WebAppPreview.pagePort(of: Ports(project: [6006]), expected: [3000], settled: true) == nil)

        let flags: [([String], Set<Int>)] = [
            (["--inspect"], [9229]), (["--inspect-brk"], [9229]), (["--inspect=9230"], [9230]), (["--inspect=127.0.0.1:9231"], [9231]),
            (["--inspect=[::1]:9232"], [9232]), (["--inspect=0.0.0.0"], [9229]), (["--inspect-port=9300"], [9300]),
            (["--require", "x.js", "--inspect-wait=localhost:9233"], [9233]), (["--inspect=0"], []), (["dev", "-p", "8080"], []),
            (["--inspector"], []), (["--no-inspect"], []),
        ]
        for (list, ports) in flags {
            check("debugger ports of \(list.joined(separator: " "))", WebAppPreview.debuggerPorts(flags: list) == ports, "\(WebAppPreview.debuggerPorts(flags: list))")
        }

        var failure = StudioStartAdvice.Failure(command: "npm start", ending: .noAddress, output: "", listening: [4000, 5173])
        check("a start nothing chooses a port of names the ports", failure.message.contains("listens on ports 4000, 5173") && failure.message.contains("preview.json"),
              failure.message)
        failure.listening = []
        check("a start that listens nowhere says it printed no address", failure.message == "`npm start` runs but did not print an address.", failure.message)
    }
}
