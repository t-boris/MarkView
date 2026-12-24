import Darwin
import Foundation
import MarkViewCore
import os
@testable import MarkView

/// A socket folder of the check's own, so no check meets the sockets of a running MarkView.
struct IsolatedSocketFolder {
    let directory: URL
    private let previous: String?

    init(_ kind: String) throws {
        directory = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("mv-\(kind)-" + UUID().uuidString.prefix(8), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        previous = getenv("MARKVIEW_SOCKET_DIR").map { String(cString: $0) }
        setenv("MARKVIEW_SOCKET_DIR", directory.path, 1)
    }

    /// Whether the app's tools really look in this folder.
    var isInUse: Bool { BrowserAgentTools.socketFolder == directory.path }

    func restore() {
        if let previous { setenv("MARKVIEW_SOCKET_DIR", previous, 1) } else { unsetenv("MARKVIEW_SOCKET_DIR") }
        try? FileManager.default.removeItem(at: directory)
    }
}

/// A stand-in for the app: listens on the socket of the process `pid`, records every request and answers with `tool`'s text.
struct AgentAppStandIn {
    let path: String
    private let listener: Int32
    private let seen = OSAllocatedUnfairLock(initialState: [[String: Any]]())

    init(pid: Int32 = getpid(), serving tool: @escaping (String) -> String) {
        let path = BrowserAgentTools.socketPath(forApp: pid)
        unlink(path)
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = PrivateSocket.address(path)!
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        listen(listener, 8)
        self.path = path
        self.listener = listener
        let seen = self.seen
        Thread { Self.serve(listener, with: tool, recording: seen) }.start()
    }

    func requests() -> [[String: Any]] { seen.withLock { $0 } }

    func stop() {
        close(listener)
        unlink(path)
    }

    private static func serve(_ listener: Int32, with tool: (String) -> String, recording seen: OSAllocatedUnfairLock<[[String: Any]]>) {
        while true {
            let client = accept(listener, nil, nil)
            guard client >= 0 else { return }
            answer(client, with: tool, recording: seen)
            close(client)
        }
    }

    private static func answer(_ client: Int32, with tool: (String) -> String, recording seen: OSAllocatedUnfairLock<[[String: Any]]>) {
        guard let line = BrowserAgentTools.readLine(client), let request = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }
        seen.withLock { $0.append(request) }
        let text = tool(request["tool"] as? String ?? "")
        let isError = text.hasPrefix("No MarkView window")
        let reply = try! JSONSerialization.data(withJSONObject: BrowserAgentTools.Reply(text: text, isError: isError).json)
        _ = BrowserAgentTools.writeAll(client, reply + Data("\n".utf8))
    }
}

/// The app's own executable run as a helper process, and the JSON-RPC lines exchanged with it.
enum MarkViewProcess {
    /// `replies`: how many lines to wait for before the input is closed, as an assistant that waits for a tool keeps it open.
    static func run(_ arguments: [String], input: String = "", replies: Int = 0) -> (out: String, status: Int32) {
        let process = Process()
        process.executableURL = Bundle.main.executableURL!
        process.arguments = arguments
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        try! process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        var data = Data()
        while data.filter({ $0 == 10 }).count < replies {
            let more = stdout.fileHandleForReading.availableData
            guard !more.isEmpty else { break }
            data.append(more)
        }
        try? stdin.fileHandleForWriting.close()
        data.append(stdout.fileHandleForReading.readDataToEndOfFile())
        process.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), process.terminationStatus)
    }

    static func rpc(_ id: Int, _ method: String, _ params: [String: Any] = [:]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "method": method, "params": params]), as: UTF8.self) + "\n"
    }
    static func toolCount(_ line: Substring) -> Int {
        guard let data = line.data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return -1 }
        return ((object["result"] as? [String: Any])?["tools"] as? [Any])?.count ?? -1
    }
}
