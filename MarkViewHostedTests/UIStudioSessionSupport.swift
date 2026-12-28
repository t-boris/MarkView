// Helpers the Studio session checks share: the stand-in assistant, assertions, the project shell and the page host.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

let studioAssistant = UIStudioAssistantFixture()

@MainActor final class SessionTestWindowServices: StudioWindowServices {
    let store: FeatureStore
    /// The repository the window pushes to; nil as in a window whose GitHub integration is off.
    var pushRepository: GitHubRepo?
    init(store: FeatureStore) { self.store = store }
    func studioFeatureStore() -> FeatureStore? { store }
    func studioPushRepository() -> GitHubRepo? { pushRepository }
}

// Write static stage names directly so an interrupted test can report its last reached scenario.
struct SessionProgress {
    func reached(_ name: String) {
        FileHandle.standardError.write(Data("--  \(name)\n".utf8))
    }
}

let watchdog = SessionProgress()

func studioCheck(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
    XCTAssertTrue(condition, name + " " + detail())
}

func studioShell(_ command: String, in folder: URL) -> (Int32, String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", command]
    process.currentDirectoryURL = folder
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try? process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

func studioFreePort() -> Int {
    let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    defer { close(socket) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    address.sin_port = 0
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(socket, $0, length) } }
    _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(socket, $0, &length) } }
    return Int(UInt16(bigEndian: address.sin_port))
}

func edit(_ id: String, _ search: String, _ replace: String, path: String = "web/index.html") -> [String: Any] {
    ["scope": "instance", "scopeNote": "Only this element.", "needsClarification": false, "summary": "Edit \(id)",
     "edits": [["path": path, "search": search, "replace": replace]]]
}

/// The answer of a request the assistant chose to answer (DEC-010): nothing changes.
func answerPlan(_ text: String) -> [String: Any] {
    ["kind": "answer", "answer": text, "scope": "unknown", "scopeNote": "", "needsClarification": false, "question": "", "options": [],
     "summary": "", "edits": [], "context": [:]]
}

/// A context change as the assistant returns it (REQ-013): the whole strict answer with kind `context`. `edits` are stray
/// edits a confused assistant might add; a context change never writes them.
struct ContextPlanAnswer {
    var name: String
    var data = ""
    var addData = ""
    var steps: [[String: Any]] = []
    var expectedPath = ""
    var expectedSelector = ""
    var unsupported: [String] = []
    var edits: [[String: Any]] = []
    var overrides: [[String: Any]] = []
}

func contextPlan(_ answer: ContextPlanAnswer) -> [String: Any] {
    ["kind": "context", "answer": "", "scope": "unknown", "scopeNote": "", "needsClarification": false, "question": "", "options": [],
     "summary": "Context: \(answer.name)", "edits": answer.edits,
     "context": ["name": answer.name, "description": "", "route": "", "expectedPath": answer.expectedPath, "expectedSelector": answer.expectedSelector, "data": answer.data, "addData": answer.addData, "userJSON": "", "overrides": answer.overrides,
                 "steps": answer.steps, "testTime": "", "locale": "", "timeZone": "", "theme": "", "unsupported": answer.unsupported]]
}

/// What the stand-in assistant answers next, by request label. A request with nothing queued is answered (DEC-010).
final class Assistant: @unchecked Sendable {
    let lock = NSLock()
    var edits: [[String: Any]] = []
    var proposal: [String: Any] = [:]
    /// The answer of the one-time review of an environment that says nothing needs correcting (DEC-015).
    static let nothingToReview: [String: Any] = ["unsupported": false, "reason": "", "assumptions": [], "entities": [], "records": [], "rules": [],
                                                 "envelopes": [], "replaces": [], "links": [], "notes": ""]

    func respond(_ request: CLICompletion.Request) throws -> CLICompletion.Result {
        try lock.withLock {
            switch request.label {
            case "ui-studio:edit":
                let next = edits.isEmpty ? answerPlan("This is the Add button; it posts a new item.") : edits.removeFirst()
                return try CLICompletion.Result(text: "", structured: next, inputTokens: 10, outputTokens: 5, costUSD: 0)
            case "ui-studio:review":
                // DEC-015: nothing to correct, unless a check queued another answer.
                return try CLICompletion.Result(text: "", structured: Assistant.nothingToReview, inputTokens: 10, outputTokens: 5, costUSD: 0)
            default:
                return try CLICompletion.Result(text: "", structured: proposal, inputTokens: 10, outputTokens: 5, costUSD: 0)
            }
        }
    }
}

/// The session's page in a window nobody can see or click, as in the app. A page with no window cannot be photographed, and the
/// assistant's requests (change, fix) start with a picture of the page.
@MainActor
func hostPageInvisibly(_ session: StudioSession) -> NSWindow {
    let window = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 1100, height: 860), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    let host = StudioPreviewScrollView(webView: session.webView)
    host.frame = window.contentView!.bounds
    host.autoresizingMask = [.width, .height]
    window.contentView!.addSubview(host)
    host.viewport = CGSize(width: session.viewport.width, height: session.viewport.height)
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.orderFrontRegardless()
    return window
}

@MainActor
func studioWaitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 30_000_000)
    }
    return condition()
}

/// Deterministic latch for pausing an async stand-in response until the test observes the in-flight state.
final class StudioTestGate: @unchecked Sendable {
    private let lock = NSLock()
    private var released = false

    func release() { lock.withLock { released = true } }

    func wait(maxSeconds: TimeInterval = 5.0) async throws {
        let deadline = Date().addingTimeInterval(maxSeconds)
        while Date() < deadline {
            try Task.checkCancellation()
            if lock.withLock({ released }) { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

/// The state the checks of one Studio session share: the session, its project on disk and the stand-in assistant, with the
/// page helpers every step uses.
@MainActor
class StudioStageRun {
    var session: StudioSession!
    var web: URL!
    var root: URL!
    var store: FeatureStore!
    var assistant: Assistant!

    init() {}

    init(_ stage: StudioStageRun) {
        session = stage.session
        web = stage.web
        root = stage.root
        store = stage.store
        assistant = stage.assistant
    }

    func text(_ script: String) async -> String? { (try? await session.call(script)) as? String }
    func idle() async -> Bool { await studioWaitUntil(120) { self.session.busy == nil } }
    func file() -> String { (try? String(contentsOf: web.appendingPathComponent("index.html"), encoding: .utf8)) ?? "" }
    // A click through the page's own event dispatch, so the check does not depend on which window has the focus. Native
    // clicks under zoom are checked by ui-studio-web-tests.sh.
    func clickElement(_ selector: String) async {
        _ = try? await session.call("document.querySelector(s).dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, composed: true })); return true;",
                                    ["s": selector])
    }
}

@MainActor
func finish(_ session: StudioSession, port: Int? = nil) async {
        // Closing stops the server the session started (AC-18).
        await session.close()
        if let port {
            let answering = await WebAppPreview.firstAnswering([port], timeout: 1)
            studioCheck("AC-18 closing the session stops the server it started", answering == nil && session.state == .stopped)
        }
        targetChecks()
}
