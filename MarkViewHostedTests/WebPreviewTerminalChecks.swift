// The terminal browser bridge: parsed requests, where each file opens, and the `open` wrapper in a real zsh.
import Foundation
import XCTest

@testable import MarkView

/// Terminal browser bridge.
@MainActor
struct WebPreviewTerminalChecks: WebPreviewChecking {
    let report: WebPreviewReport

    func run() {
        requestParsing()
        destinations()
        shellBridge()
    }

    func requestParsing() {
        check("request parsed", TerminalBrowserBridge.parse("7C9A1E2B-0000-4000-8000-000000000001\nhttp://localhost:5173/\n")?.url.absoluteString == "http://localhost:5173/")
        check("other schemes refused", TerminalBrowserBridge.parse("x\njavascript:alert(1)") == nil
              && TerminalBrowserBridge.parse("x\nnotes.md") == nil && TerminalBrowserBridge.parse("x\n") == nil)
        check("file URL parsed as a file", TerminalBrowserBridge.parse("x\nfile:///tmp/a%20b/../r.md\n")?.url.path == "/tmp/r.md")
        check("absolute path parsed as a file", TerminalBrowserBridge.parse("x\n/tmp/report.html\n")?.url.isFileURL == true)
    }

    func destinations() {
        let routes = fm.temporaryDirectory.appendingPathComponent("markview-routes-\(UUID().uuidString)")
        try! fm.createDirectory(at: routes, withIntermediateDirectories: true)
        for name in ["page.html", "notes.md", "data.json", "photo.png", "book.pdf", "tool.bin"] {
            try! "x".write(to: routes.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        check("HTML opens in the browser tab", TerminalBrowserBridge.destination(of: routes.appendingPathComponent("page.html")) == .browserTab)
        check("documents open in the editor", ["notes.md", "data.json", "photo.png"].allSatisfy {
            TerminalBrowserBridge.destination(of: routes.appendingPathComponent($0)) == .editor })
        check("PDF and unknown regular files open in the editor", ["book.pdf", "tool.bin"].allSatisfy {
            TerminalBrowserBridge.destination(of: routes.appendingPathComponent($0)) == .editor })
        check("folders and missing paths go to macOS", ["missing.md", ""].allSatisfy {
            TerminalBrowserBridge.destination(of: routes.appendingPathComponent($0)) == .system })
        try? fm.removeItem(at: routes)
    }

    /// A zsh of its own: the bridge's scripts, the user's startup files and the environment a terminal tab gets.
    private struct ShellBridge {
        let folder, bin, spool, home: URL
        let environment: [String: String]
    }

    private func run(_ arguments: [String], environment: [String: String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: arguments[0])
        process.arguments = Array(arguments.dropFirst())
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try! process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    func shellBridge() {
        let shell = makeShellBridge()
        openingAnAddress(shell)
        openingAFile(shell)
        try? fm.removeItem(at: shell.folder)
    }

    private func makeShellBridge() -> ShellBridge {
        let bridge = fm.temporaryDirectory.appendingPathComponent("markview-bridge-\(UUID().uuidString)")
        let bin = bridge.appendingPathComponent("bin"), zdot = bridge.appendingPathComponent("zsh")
        let spool = bridge.appendingPathComponent("spool"), home = bridge.appendingPathComponent("home")
        for folder in [bin, zdot, spool, home] { try! fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        MainActor.assumeIsolated {
            try! TerminalBrowserBridge.Scripts.browser.write(to: bin.appendingPathComponent("markview-browser"), atomically: true, encoding: .utf8)
            try! TerminalBrowserBridge.Scripts.open.write(to: bin.appendingPathComponent("open"), atomically: true, encoding: .utf8)
            for (name, text) in TerminalBrowserBridge.Scripts.zshFiles {
                try! text.write(to: zdot.appendingPathComponent(name), atomically: true, encoding: .utf8)
            }
        }
        for name in ["markview-browser", "open"] {
            try! fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bin.appendingPathComponent(name).path)
        }
        // The user's startup files put the system folders first, as path_helper does.
        try! "export PATH=/usr/bin:/bin:$PATH\nexport MV_USER_RC=1\n".write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        try! "export PATH=/usr/bin:$PATH\n".write(to: home.appendingPathComponent(".zprofile"), atomically: true, encoding: .utf8)
        let env = ["HOME": home.path, "PATH": bin.path + ":/usr/bin:/bin", "ZDOTDIR": zdot.path, "MARKVIEW_BIN": bin.path,
                   "MARKVIEW_BROWSER_SPOOL": spool.path, "MARKVIEW_TERMINAL_ID": "7C9A1E2B-0000-4000-8000-000000000001",
                   "BROWSER": bin.appendingPathComponent("markview-browser").path, "TERM": "dumb"]
        return ShellBridge(folder: bridge, bin: bin, spool: spool, home: home, environment: env)
    }

    private func openingAnAddress(_ shell: ShellBridge) {
        let (bin, spool, env) = (shell.bin, shell.spool, shell.environment)
        let shellOut = run(["/bin/zsh", "-l", "-i", "-c", "echo \"open=$(command -v open) rc=$MV_USER_RC zdotdir=${ZDOTDIR-unset}\"; open http://localhost:4321/x"], environment: env)
        check("wrapper first after the user's rc files", shellOut.contains("open=\(bin.path)/open"), shellOut)
        check("user's .zshrc ran", shellOut.contains("rc=1"), shellOut)
        check("ZDOTDIR restored for child shells", shellOut.contains("zdotdir=unset"), shellOut)
        let requests = (try? fm.contentsOfDirectory(atPath: spool.path)) ?? []
        let request = requests.first.flatMap { try? String(contentsOf: spool.appendingPathComponent($0), encoding: .utf8) } ?? ""
        check("open URL dropped one request", requests.count == 1 && requests[0].hasSuffix(".url") && request.hasSuffix("http://localhost:4321/x\n"), "\(requests) \(request)")
        let passOut = run([bin.appendingPathComponent("open").path, "-R", "/nonexistent-markview-path"], environment: env)
        check("other uses go to /usr/bin/open", passOut.contains("does not exist") || passOut.contains("nonexistent"), passOut)
        let missingOut = run([bin.appendingPathComponent("open").path, "/nonexistent-markview-notes.md"], environment: env)
        check("a missing file goes to /usr/bin/open", missingOut.contains("does not exist") || missingOut.contains("nonexistent"), missingOut)
    }

    private func openingAFile(_ shell: ShellBridge) {
        let (spool, home, env) = (shell.spool, shell.home, shell.environment)
        for name in (try? fm.contentsOfDirectory(atPath: spool.path)) ?? [] { try? fm.removeItem(at: spool.appendingPathComponent(name)) }
        try! "# n".write(to: home.appendingPathComponent("notes.md"), atomically: true, encoding: .utf8)
        _ = run(["/bin/zsh", "-l", "-i", "-c", "cd \"$HOME\" && open notes.md"], environment: env)
        let fileRequests = (try? fm.contentsOfDirectory(atPath: spool.path)) ?? []
        let fileRequest = fileRequests.first.flatMap { try? String(contentsOf: spool.appendingPathComponent($0), encoding: .utf8) } ?? ""
        let parsedFile = TerminalBrowserBridge.parse(fileRequest)?.url
        check("open FILE drops a request with its absolute path", fileRequests.count == 1
              && parsedFile?.standardizedFileURL.resolvingSymlinksInPath().path == home.appendingPathComponent("notes.md").resolvingSymlinksInPath().path,
              "\(fileRequests) \(fileRequest)")
    }
}
