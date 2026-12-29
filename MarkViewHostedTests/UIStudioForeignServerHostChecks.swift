// BUG-156: another project's server on the port.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

/// BUG-156: a server another project runs on the port this project expects is not reused, and the project's own server never
/// shares that port number: like `next dev`, the project's server listens on IPv6 and IPv4 and would take the port on IPv6 beside
/// the other project's 127.0.0.1, where "localhost" would reach it from both windows. It is started with a free port in PORT and
/// in place of the port its command or its package script declares (`PORT=3000 node …`, `next dev --port 3000`); a server whose
/// port is fixed where MarkView cannot change it is stopped and the other project named.
@MainActor
func foreignServerChecks() async {
    let run = StudioForeignServerChecks()
    await run.startForeignServer()
    defer { try? run.fm.removeItem(at: run.base) }
    defer { run.foreign.terminate() }
    await run.checkFreePortIsGiven()
    await run.checkHeldPortIsPassedOver()
    await run.checkFixedPortRefused()
    await run.checkDeclaredPort()
    await run.checkScriptDeclaredPort()
    await run.checkListenerOwnership()
}

@MainActor
final class StudioForeignServerChecks {
    var fm: FileManager!
    var base: URL!
    var other: URL!
    var project: URL!
    var port: Int = 0
    var foreign: Process!
    var server: String = ""
    var config: URL!

    func localhost(_ port: Int) async -> String {
        guard let url = URL(string: "http://localhost:\(port)/"), let (data, _) = try? await URLSession.shared.data(from: url) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

extension StudioForeignServerChecks {
    func startForeignServer() async {
        watchdog.reached("A server of another project on the same port")
        fm = FileManager.default
        base = fm.temporaryDirectory.appendingPathComponent("markview-studio-foreign-\(UUID().uuidString)").resolvingSymlinksInPath()
        other = base.appendingPathComponent("other"); project = base.appendingPathComponent("project")
        try? fm.createDirectory(at: other, withIntermediateDirectories: true)
        try? fm.createDirectory(at: project.appendingPathComponent(".markview"), withIntermediateDirectories: true)
        try? "<!doctype html><title>Other</title><h1>Other project</h1>".write(to: other.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        port = studioFreePort()
        foreign = Process()
        foreign.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        foreign.arguments = ["python3", "-m", "http.server", String(port), "--bind", "127.0.0.1"]
        foreign.currentDirectoryURL = other
        foreign.standardOutput = FileHandle.nullDevice
        foreign.standardError = FileHandle.nullDevice
        try? foreign.run()
        var listening = false
        for _ in 0..<80 where !listening {
            listening = await WebAppPreview.isListening(port)
            if !listening { try? await Task.sleep(nanoseconds: 250_000_000) }
        }
        studioCheck("the other project's server listens before the session opens", listening)
    }

    func checkFreePortIsGiven() async {
        // Like `next dev`: PORT when it is set, IPv6 and IPv4 on one socket, the address printed; "ignore" stands for a server
        // whose port is fixed in its own configuration.
        server = """
        import http.server, os, socket, socketserver, sys
        args = sys.argv[1:]
        if '--port' in args: port = int(args[args.index('--port') + 1])
        elif len(args) > 1: port = int(args[0])
        else: port = int(os.environ.get('PORT', args[0]))
        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200)
                self.send_header('Content-Type', 'text/html')
                self.end_headers()
                self.wfile.write(b'<html><body><h1>This project</h1></body></html>')
        class Server(http.server.HTTPServer):
            address_family = socket.AF_INET6
            def server_bind(self):
                self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
                # HTTPServer reverse-resolves :: when it binds. Only the listening socket matters here.
                socketserver.TCPServer.server_bind(self)
                self.server_name, self.server_port = "localhost", self.server_address[1]
        server = Server(('::', port), Handler)
        print('  - Local:   http://localhost:%d' % port, flush=True)
        server.serve_forever()
        """
        try? server.write(to: project.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
        config = project.appendingPathComponent(".markview/preview.json")
        try? #"{"command": "python3 server.py \#(port)", "port": \#(port)}"#.write(to: config, atomically: true, encoding: .utf8)
        let session = StudioSession(root: project)
        session.start()
        let settled = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) }
        let heading = (try? await session.call("return document.querySelector('h1')?.textContent;")) as? String
        let ownPort = session.appURL?.port ?? 0
        studioCheck("BUG-156 the other project's server is not reused: this project's own server is started on a free port and shown",
              settled && session.state != .failed && session.ownsServer && ownPort != port && heading == "This project",
              "\(session.state) \(session.stateDetail) port=\(ownPort) heading=\(heading ?? "nil")")
        studioCheck("BUG-156 the free port is given to the server in PORT and the log says why",
              session.sessionLog.entries.contains { $0.text.contains("Port \(port) is used by Python in") && $0.text.contains("started on port \(ownPort) (PORT=\(ownPort))") },
              session.sessionLog.entries.suffix(12).map(\.text).joined(separator: " | "))
        let otherPage = await localhost(port)
        studioCheck("BUG-156 localhost on the other project's port still reaches the other project", otherPage.contains("Other project"), otherPage)
        await session.close()
    }

    func checkFixedPortRefused() async {
        try? #"{"command": "python3 server.py \#(port) ignore", "port": \#(port)}"#.write(to: config, atomically: true, encoding: .utf8)
        let fixed = StudioSession(root: project)
        fixed.start()
        let failed = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(fixed.state) }
        studioCheck("BUG-156 a server that takes the other project's port anyway is stopped and the other project named",
              failed && fixed.state == .failed && fixed.stateDetail.contains("which Python in") && fixed.stateDetail.contains(other.path.split(separator: "/").suffix(2).joined(separator: "/")),
              "\(fixed.state) \(fixed.stateDetail)")
        let afterStop = await localhost(port)
        studioCheck("BUG-156 after it stopped localhost reaches the other project again", afterStop.contains("Other project"), afterStop)
        await fixed.close()
    }

    /// BUG-189: a port nobody answers on is not yet a port a server can take. The port the project's server would be given is
    /// held by a socket that is bound and does not listen, as a server that is still starting holds it: the project's server
    /// is started on a port past it, where it comes up.
    func checkHeldPortIsPassedOver() async {
        var silent = port + 1
        while await WebAppPreview.isListening(silent) { silent += 1 }
        let holder = holdWithoutListening(silent)
        defer { if holder >= 0 { close(holder) } }
        let answers = await WebAppPreview.isListening(silent)
        // Not held by this check means held by someone else, which a bind refused for the same reason a server's would be.
        studioCheck("BUG-189 nobody answers on the held port", !answers, "\(silent)")
        try? #"{"command": "python3 server.py \#(port)", "port": \#(port)}"#.write(to: config, atomically: true, encoding: .utf8)
        let session = StudioSession(root: project)
        session.start()
        let settled = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) }
        let heading = (try? await session.call("return document.querySelector('h1')?.textContent;")) as? String
        let ownPort = session.appURL?.port ?? 0
        studioCheck("BUG-189 a port that is held without listening is passed over: the project's server comes up on a port it can take",
              settled && session.state != .failed && ownPort > silent && heading == "This project",
              "\(session.state) \(session.stateDetail) held=\(silent) port=\(ownPort) heading=\(heading ?? "nil")")
        await session.close()
    }

    /// A TCP socket bound to `port` on every address, IPv6 and IPv4, that does not listen; -1 when the port cannot be bound.
    func holdWithoutListening(_ port: Int) -> Int32 {
        let holder = socket(AF_INET6, SOCK_STREAM, IPPROTO_TCP)
        guard holder >= 0 else { return -1 }
        var off: Int32 = 0, on: Int32 = 1
        setsockopt(holder, IPPROTO_IPV6, IPV6_V6ONLY, &off, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(holder, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in6()
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        address.sin6_family = sa_family_t(AF_INET6)
        address.sin6_port = in_port_t(UInt16(port).bigEndian)
        address.sin6_addr = in6addr_any
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(holder, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
        }
        if bound != 0 { close(holder); return -1 }
        return holder
    }

    func checkDeclaredPort() async {
        // The port declared in the command itself (apartment-tracker's preview.json): PORT=3000 there overrides the one MarkView gives.
        try? #"{"command": "PORT=\#(port) python3 server.py \#(port)", "port": \#(port)}"#.write(to: config, atomically: true, encoding: .utf8)
        let declared = StudioSession(root: project)
        declared.start()
        let declaredSettled = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(declared.state) }
        let declaredHeading = (try? await declared.call("return document.querySelector('h1')?.textContent;")) as? String
        let declaredPort = declared.appURL?.port ?? 0
        studioCheck("BUG-156 a port the command declares is replaced by the free one, and this project's page is shown",
              declaredSettled && declared.state != .failed && declaredPort != port && declaredHeading == "This project"
              && declared.sessionLog.entries.contains { $0.text.contains("`PORT=\(declaredPort) python3 server.py \(port)`") },
              "\(declared.state) \(declared.stateDetail) port=\(declaredPort) | " + declared.sessionLog.entries.suffix(6).map(\.text).joined(separator: " | "))
        await declared.close()
    }

    func checkScriptDeclaredPort() async {
        // The port declared in the package script (vivaa's `next dev --port 3000`), with a script npm runs before it.
        let app = base.appendingPathComponent("app")
        let bin = app.appendingPathComponent("node_modules/.bin")
        try? fm.createDirectory(at: bin, withIntermediateDirectories: true)
        try? #"{"name": "app", "scripts": {"predev": "touch predev-ran", "dev": "next dev --port \#(port)"}, "devDependencies": {"next": "0.0.0"}}"#
            .write(to: app.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try? "{}".write(to: app.appendingPathComponent("package-lock.json"), atomically: true, encoding: .utf8)
        try? server.write(to: app.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
        try? "#!/bin/sh\nexec python3 \"$(dirname \"$0\")/../../server.py\" \"$@\"\n".write(to: bin.appendingPathComponent("next"), atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent("next").path)
        let scripted = StudioSession(root: app)
        scripted.start()
        let scriptedSettled = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(scripted.state) }
        let scriptedHeading = (try? await scripted.call("return document.querySelector('h1')?.textContent;")) as? String
        let scriptedPort = scripted.appURL?.port ?? 0
        studioCheck("BUG-156 a port the package script declares is replaced by the free one, the script run the way npm runs it",
              scriptedSettled && scripted.state != .failed && scriptedPort != port && scriptedHeading == "This project"
              && scripted.sessionLog.entries.contains { $0.text.contains("/bin/sh -c 'npm run predev && next dev --port \(scriptedPort)'") },
              "\(scripted.state) \(scripted.stateDetail) port=\(scriptedPort) | " + scripted.sessionLog.entries.suffix(6).map(\.text).joined(separator: " | "))
        studioCheck("BUG-156 the script npm runs before it ran first", fm.fileExists(atPath: app.appendingPathComponent("predev-ran").path))
        await scripted.close()
    }

    func checkListenerOwnership() async {
        // Whose server it is: the listening process's working folder, compared with the project folder as the app names it.
        let unresolved = fm.temporaryDirectory.appendingPathComponent(base.lastPathComponent).appendingPathComponent("other")
        func projectPorts(_ root: URL) async -> [Int] { await WebAppPreview.serverPorts(root: root, group: nil).project.filter { $0 == port } }
        let ownPorts = await projectPorts(other)
        let throughLink = await projectPorts(unresolved)
        let foreignPorts = await projectPorts(project)
        let inner = await projectPorts(other.appendingPathComponent("sub"))
        let sibling = await projectPorts(base.appendingPathComponent("oth"))
        studioCheck("BUG-156 a server started from the project folder is the project's", ownPorts == [port], "\(ownPorts)")
        studioCheck("BUG-156 the project folder may be named through a symbolic link (/var → /private/var)", throughLink == [port], "\(unresolved.path) \(throughLink)")
        studioCheck("BUG-156 a server of another folder, of a folder above, or of a folder that only starts with the same name is not the project's",
              foreignPorts.isEmpty && inner.isEmpty && sibling.isEmpty, "\(foreignPorts) \(inner) \(sibling)")
        let named = await WebAppPreview.otherServer(on: port, root: project)
        let own = await WebAppPreview.otherServer(on: port, root: other)
        studioCheck("BUG-156 another project's server is named by its process and folder; the project's own is not another",
              named?.hasPrefix("Python in ") == true && named?.hasSuffix("/other") == true && own == nil, "\(named ?? "nil") \(own ?? "nil")")
        let free = await WebAppPreview.freePort(after: port)
        let freeListening = await WebAppPreview.isListening(free ?? port)
        studioCheck("BUG-156 the free port is another port nothing listens on", free != nil && free != port && !freeListening, "\(free ?? 0)")
        // BUG-189: what the app calls free is what a server can take, whoever holds it and whether or not it answers.
        let holder = holdWithoutListening(free ?? 0)
        let pastHeld = await WebAppPreview.freePort(after: port)
        if holder >= 0 { close(holder) }
        let again = await WebAppPreview.freePort(after: port)
        studioCheck("BUG-189 a held port is not free while it is held, and is free again when it is let go",
              holder >= 0 && pastHeld != nil && pastHeld != free && again == free, "\(free ?? 0) \(pastHeld ?? 0) \(again ?? 0)")
        studioCheck("BUG-189 a port a server listens on cannot be bound", !WebAppPreview.canBind(port))
        let closedPort = studioFreePort()
        let none = await WebAppPreview.serverPorts(root: other, group: nil).project.filter { $0 == closedPort }
        let nobody = await WebAppPreview.otherServer(on: closedPort, root: project)
        studioCheck("BUG-156 a port nobody listens on is nobody's", none.isEmpty && nobody == nil)
    }
}
