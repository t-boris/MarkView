// A real UI Studio session (StudioSession) against a real development server (python3 -m http.server) in a git project:
// readiness, simulated shared state and Reset, selection that finds the source, a read-only question, a verified source
// change, selective undo with an independent and an overlapping later edit, a change that breaks the build and leaves a
// stale preview, preparation of an unknown request, captures and their comparison, feature export with package
// revalidation, and the server ownership rules on close. The assistant is answered by the isolated test fixture.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

private let studioAssistant = UIStudioAssistantFixture()

@MainActor private final class SessionTestWindowServices: StudioWindowServices {
    let store: FeatureStore
    init(store: FeatureStore) { self.store = store }
    func studioFeatureStore() -> FeatureStore? { store }
}

// Write static stage names directly so an interrupted test can report its last reached scenario.
private struct SessionProgress {
    func reached(_ name: String) {
        FileHandle.standardError.write(Data("--  \(name)\n".utf8))
    }
}
private let watchdog = SessionProgress()
private func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
    XCTAssertTrue(condition, name + " " + detail())
}

private func shell(_ command: String, in folder: URL) -> (Int32, String) {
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

private func freePort() -> Int {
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

private func edit(_ id: String, _ search: String, _ replace: String, path: String = "web/index.html") -> [String: Any] {
    ["scope": "instance", "scopeNote": "Only this element.", "needsClarification": false, "summary": "Edit \(id)",
     "edits": [["path": path, "search": search, "replace": replace]]]
}

/// The answer of a request the assistant chose to answer (DEC-010): nothing changes.
private func answerPlan(_ text: String) -> [String: Any] {
    ["kind": "answer", "answer": text, "scope": "unknown", "scopeNote": "", "needsClarification": false, "question": "", "options": [],
     "summary": "", "edits": [], "context": [:]]
}

/// A context change as the assistant returns it (REQ-013): the whole strict answer with kind `context`. `edits` are stray
/// edits a confused assistant might add; a context change never writes them.
private func contextPlan(name: String, data: String = "", addData: String = "", steps: [[String: Any]] = [], expectedPath: String = "", expectedSelector: String = "", unsupported: [String] = [],
                 edits: [[String: Any]] = [], overrides: [[String: Any]] = []) -> [String: Any] {
    ["kind": "context", "answer": "", "scope": "unknown", "scopeNote": "", "needsClarification": false, "question": "", "options": [],
     "summary": "Context: \(name)", "edits": edits,
     "context": ["name": name, "description": "", "route": "", "expectedPath": expectedPath, "expectedSelector": expectedSelector, "data": data, "addData": addData, "userJSON": "", "overrides": overrides,
                 "steps": steps, "testTime": "", "locale": "", "timeZone": "", "theme": "", "unsupported": unsupported]]
}

/// What the stand-in assistant answers next, by request label. A request with nothing queued is answered (DEC-010).
private final class Assistant: @unchecked Sendable {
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

private let indexHTML = """
<!doctype html>
<html>
<head><meta charset="utf-8"><title>Items</title><link rel="stylesheet" href="app.css"></head>
<body>
<h1 class="title">Items</h1>
<p class="intro">Everything the team is working on.</p>
<ul id="list"></ul>
<section class="filler">
  <p>One</p>
  <p>Two</p>
  <p>Three</p>
  <p>Four</p>
</section>
<button id="add" class="primary">Add item</button>
<script src="app.js"></script>
</body>
</html>

"""
/// BUG-069: a page built like Next.js 16 with Turbopack: the element is made by a bundled chunk under /_next/, its React
/// fiber carries only the stack captured where its JSX ran (line 3 of the chunk), and the chunk's indexed source map leads
/// that line to web/src/Card.tsx line 6.
private let chunkHTML = """
<!doctype html><html><head><title>Chunk</title></head><body><div id="root"></div>
<script src="/_next/static/chunks/app_0abc._.js"></script></body></html>
"""
private let chunkJS = """
(function () {
  function Card() {
    var stack = new Error('react-stack-top-frame');
    var el = document.createElement('div');
    el.className = 'card';
    el.textContent = 'Plan';
    el['__reactFiber$test'] = { type: 'div', _debugStack: stack, return: { type: Card } };
    return el;
  }
  document.getElementById('root').appendChild(Card());
})();
"""
private let cardTSX = """
import React from 'react';

export function Card() {
  const title = 'Plan';
  return (
    <div className="card">
      {title}
    </div>
  );
}
"""

/// BUG-071: two pages joined by a plain link, so recording and replaying have to follow a full page load.
private let recordHTML = """
<!doctype html><html><head><title>Start</title></head><body>
<button id="go" onclick="document.body.dataset.went = 'yes'">Go</button>
<a id="next" href="/rec-next.html">Next page</a>
</body></html>
"""
private let recordNextHTML = """
<!doctype html><html><head><title>Next</title></head><body>
<input id="q"><button id="done" onclick="document.body.dataset.done = document.getElementById('q').value">Done</button>
</body></html>
"""

/// BUG-068: a page whose consent banner (kept in localStorage) is inserted before the content until it is accepted, so a
/// positional path to the card's button points at the banner's button once storage is cleared.
private let consentHTML = """
<!doctype html>
<html>
<head><meta charset="utf-8"><title>Consent</title></head>
<body>
<section class="cards"><div class="card"><button class="cta">Plan with us</button></div></section>
<script>
if (!localStorage.getItem('consent')) {
  const banner = document.createElement('section');
  banner.className = 'consent';
  banner.innerHTML = '<div class="note"><button class="accept">Accept all</button></div>';
  document.body.insertBefore(banner, document.body.firstChild);
  banner.querySelector('.accept').addEventListener('click', () => { localStorage.setItem('consent', 'yes'); banner.remove(); });
}
</script>
</body>
</html>

"""
private let appJS = """
async function render() {
  const items = await (await fetch('/api/items')).json();
  document.getElementById('list').innerHTML = items.map(i => '<li>' + i.name + '</li>').join('');
}
document.getElementById('add').addEventListener('click', async () => {
  await fetch('/api/items', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ name: 'New' }) });
  await render();
});
render();

"""

/// The session's page in a window nobody can see or click, as in the app. A page with no window cannot be photographed, and the
/// assistant's requests (change, fix) start with a picture of the page.
@MainActor
private func hostPageInvisibly(_ session: StudioSession) -> NSWindow {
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
private func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 100_000_000)
    }
    return condition()
}

@MainActor
private func runUIStudioSession() async {
    let previousTimeout = StudioSession.expectedStateTimeout
    StudioSession.expectedStateTimeout = 1
    AIAssistantRunner.setTestRunner(studioAssistant.run)
    defer { StudioSession.expectedStateTimeout = previousTimeout; AIAssistantRunner.setTestRunner(nil) }
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-session-\(UUID().uuidString)").resolvingSymlinksInPath()
    let web = root.appendingPathComponent("web")
    try? fm.createDirectory(at: web, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try? indexHTML.write(to: web.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    try? appJS.write(to: web.appendingPathComponent("app.js"), atomically: true, encoding: .utf8)
    try? ".primary { color: #333; }\n".write(to: web.appendingPathComponent("app.css"), atomically: true, encoding: .utf8)
    try? """
    ```sh
    APP_ENVIRONMENT=dev
    USE_MOCKS=true
    ```
    """.write(to: root.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
    try? """
    import os
    import runpy
    assert os.environ.get("APP_ENVIRONMENT") == "dev", "Invalid application environment"
    assert os.environ.get("USE_MOCKS") == "true", "The application requires simulated dependencies"
    runpy.run_module("http.server", run_name="__main__")
    """.write(to: web.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
    var spec = StudioEnvironmentSpec()
    spec.entities = [StudioEntity(name: "items", fields: [StudioField(name: "name", type: "string", required: true)])]
    spec.seed = ["items": [.object(["id": .number(1), "name": .string("Alpha")]), .object(["id": .number(2), "name": .string("Beta")])]]
    spec.rules = [StudioRule(id: "list-items", method: "GET", path: "/api/items", operation: .list, entity: "items"),
                  StudioRule(id: "create-item", method: "POST", path: "/api/items", operation: .create, entity: "items")]
    // Mapped before (REQ-014), at the current version (REQ-016): this session does not map the application, so the
    // environment file stays as committed.
    spec.map = StudioEnvironmentMap(status: .complete, appFolder: "web", inventoried: true)
    // The checks of this session count the assistant's calls and the files a request writes; Studio's own repair (REQ-020) and the
    // preparation of screens ahead (REQ-021) have their own sessions below.
    spec.autoRepair = false
    spec.prepareScreens = false
    try? StudioStore.saveEnvironment(spec, root: root)
    // Match the standard lifecycle assumed by these assertions and keep runtime state out of Git.
    let workflowURL = ProjectPaths.workflowFile(root)
    try? fm.createDirectory(at: workflowURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? ProjectWorkflowStore.text(of: .standard).write(to: workflowURL, atomically: true, encoding: .utf8)
    _ = shell("git init -q && git add -A && git -c user.email=t@example.com -c user.name=Test commit -qm init", in: root)
    try? ".dde/\n".write(to: root.appendingPathComponent(".git/info/exclude"), atomically: true, encoding: .utf8)

    let assistant = Assistant()
    studioAssistant.answer = { request in try assistant.respond(request) }
    let store = FeatureStore()
    store.setup(root: root)
    defer { store.reset() }
    // A turn of an earlier session: shown in the thread, never sent as memory (BUG-068).
    var earlier = StudioOperation(id: "op-earlier", kind: .edit, request: "Make the consent banner smaller", status: .applied)
    earlier.selection = "div.consent-banner"
    try? StudioStore.saveHistory([earlier], root: root)

    let session = StudioSession(root: root)
    let windowServices = SessionTestWindowServices(store: store)
    session.windowServices = windowServices
    defer { withExtendedLifetime(windowServices) {} }
    let window = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 1100, height: 860), styleMask: [.titled, .resizable],
                          backing: .buffered, defer: false)
    let host = StudioPreviewScrollView(webView: session.webView)
    host.frame = window.contentView!.bounds
    host.autoresizingMask = [.width, .height]
    window.contentView!.addSubview(host)
    host.viewport = CGSize(width: session.viewport.width, height: session.viewport.height)
    host.zoom = 0.75
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.isReleasedWhenClosed = false
    window.orderFrontRegardless()
    defer { window.orderOut(nil); window.close() }

    let port = freePort()
    let target = WebAppTarget(folder: web, label: "web", command: "python3 server.py \(port) --bind 127.0.0.1", ports: [port])

    func text(_ script: String) async -> String? { (try? await session.call(script)) as? String }
    func idle() async -> Bool { await waitUntil(120) { session.busy == nil } }
    func file() -> String { (try? String(contentsOf: web.appendingPathComponent("index.html"), encoding: .utf8)) ?? "" }
    // A click through the page's own event dispatch, so the check does not depend on which window has the focus. Native
    // clicks under zoom are checked by ui-studio-web-tests.sh.
    func clickElement(_ selector: String) async {
        _ = try? await session.call("document.querySelector(s).dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, composed: true })); return true;",
                                    ["s": selector])
    }

    // Launch: the session starts the server it needs and reaches Ready (REQ-001).
    watchdog.reached("Launch")
    session.start(target)
    let ready = await waitUntil(90) { session.state == .ready || session.state == .failed }
    check("AC-01 the session starts the development server and becomes ready", ready && session.state == .ready,
          "\(session.state) \(session.stateDetail) \(session.serverLog.suffix(400))")
    check("AC-18 the session owns the server it started", session.ownsServer)
    check("BUG-119 documented local startup settings reach the owned application server",
          session.serverNotes.contains { $0.contains("APP_ENVIRONMENT=dev from README.md") }
          && session.serverNotes.contains { $0.contains("USE_MOCKS=true from README.md") })
    _ = await waitUntil(10) { (session.requests.contains { $0.contract == "GET /api/items" && $0.outcome == "simulated" }) }
    let listed = await text("return Array.from(document.querySelectorAll('#list li')).map(l => l.textContent).join(',');")
    check("AC-02 the real page renders the simulated list", listed == "Alpha,Beta", listed ?? "nil")
    check("AC-02 requests are answered by the simulation", session.requests.contains { $0.contract == "GET /api/items" && $0.outcome == "simulated" })
    let styled = await text("return getComputedStyle(document.querySelector('#add')).color;")
    check("AC-16 the page's own files load from the development server", styled == "rgb(51, 51, 51)", styled ?? "nil")

    // BUG-070: a framework's refresh/navigation payload request goes to the development server, not to rule preparation.
    let preparedBefore = studioAssistant.requests.filter { $0.label == "ui-studio:prepare" }.count
    let payload = await text("const r = await fetch('/?_rsc=abc', { headers: { rsc: '1' } }); return r.status + ' ' + (await r.text()).includes('<title>Items</title>');")
    check("BUG-070 a framework data request is answered by the development server", payload == "200 true", payload ?? "nil")
    check("BUG-070 a framework data request is not prepared as an unknown contract",
          studioAssistant.requests.filter { $0.label == "ui-studio:prepare" }.count == preparedBefore
          && session.requests.contains { $0.contract == "GET /" && $0.outcome == "allowed" })

    // Shared state across requests, and Reset back to the baseline (AC-03, AC-04).
    watchdog.reached("Shared state across requests, and Reset back to the baseline")
    await clickElement("#add")
    _ = await waitUntil(5) { session.requests.contains { $0.contract == "POST /api/items" } }
    try? await Task.sleep(nanoseconds: 500_000_000)
    let added = await text("return String(document.querySelectorAll('#list li').length);")
    check("AC-03 a created record appears in the list", added == "3", added ?? "nil")
    session.reset()
    _ = await idle()
    let afterReset = await text("return String(document.querySelectorAll('#list li').length);")
    check("AC-04 Reset restores the scenario's baseline", afterReset == "2", afterReset ?? "nil")

    // Select mode finds the element's source without running its action (AC-08, AC-09).
    watchdog.reached("Select mode finds the element's source without running its action")
    let postsBefore = session.requests.filter { $0.contract == "POST /api/items" }.count
    session.setMode(.select)
    var pickerReady = false
    for _ in 0..<100 {
        if await text("return document.documentElement.style.cursor;") == "crosshair" {
            pickerReady = true
            break
        }
        try? await Task.sleep(nanoseconds: 100_000_000)
    }
    check("AC-08 select mode is ready before the click", pickerReady)
    await clickElement("#add")
    _ = await waitUntil(10) { session.selection != nil }
    let selection = session.selection
    check("AC-08 select mode selects the element", selection?.tag.hasPrefix("button#add") == true, selection?.tag ?? "nil")
    check("AC-08 selecting does not run the element's action", session.requests.filter { $0.contract == "POST /api/items" }.count == postsBefore)
    check("AC-10 the source is found in the project", selection?.sourcePath == "web/index.html" && selection?.line == 14,
          "\(selection?.sourcePath ?? "nil"):\(selection?.line ?? 0)")
    check("AC-10 the selection carries a picture, the revision and the scenario",
          selection?.imagePath.map { fm.fileExists(atPath: $0) } == true && selection?.revision != nil && selection?.scenarioId == session.scenario.id)
    session.setMode(.interact)

    // An answer request changes nothing (AC-11, DEC-010): the one request box, answered by the assistant.
    watchdog.reached("An answer request changes nothing")
    session.change("What does this button do?")
    _ = await idle()
    let question = session.history.last
    check("AC-11 an answer request is answered", question?.kind == .question && question?.status == .answered && question?.answer.contains("Add button") == true)
    let status = shell("git status --porcelain", in: root).1
    check("AC-11 an answer request changes nothing", question?.checks.first?.passed == true && status.isEmpty
          && question?.context == nil && question?.files.isEmpty == true && question?.beforeCapture == nil, status)
    let questionRequest = studioAssistant.requests.last
    check("AC-17 the assistant gets read-only project access without the web",
          questionRequest?.readableFolder?.standardizedFileURL.path == root.standardizedFileURL.path && questionRequest?.allowWeb == false
          && questionRequest?.label == "ui-studio:edit" && questionRequest?.jsonSchema != nil,
          "\(questionRequest?.readableFolder?.path ?? "nil") \(questionRequest?.allowWeb ?? true)")
    check("the first question has no earlier conversation", questionRequest?.prompt.contains("previous_conversation") == false)
    check("BUG-075 a turn of an earlier session stays in History, not in the new conversation, and is not sent",
          session.history.first?.id == "op-earlier" && !session.conversation.contains { $0.id == "op-earlier" }
          && studioAssistant.requests.allSatisfy { !$0.prompt.contains("consent banner") })

    // The conversation is a thread with memory: the request being answered stays visible until its turn is in the
    // history, Stop leaves no pending turn behind, and the next question carries the earlier turns.
    watchdog.reached("The conversation keeps the pending turn and remembers the earlier turns")
    studioAssistant.answer = { request in
        if request.label == "ui-studio:edit" { try await Task.sleep(nanoseconds: 1_500_000_000) }
        return try assistant.respond(request)
    }
    session.change("And why is it here?")
    let pendingShown = await waitUntil(5) { session.pendingTurn != nil && studioAssistant.requests.count > 0 && session.busy != nil }
    let pending = session.pendingTurn
    check("a request shows as a pending turn while the assistant works", pendingShown
          && pending?.request == "And why is it here?" && pending?.element.hasPrefix("button#add") == true
          && session.history.last?.id == question?.id, "\(String(describing: pending))")
    _ = await idle()
    check("the pending turn is gone once the answer is in the history", session.pendingTurn == nil
          && session.history.last?.request == "And why is it here?" && session.history.last?.status == .answered)
    let followUp = studioAssistant.requests.last { $0.label == "ui-studio:edit" }?.prompt ?? ""
    check("the next question carries the first turn's question and answer", followUp.contains("What does this button do?")
          && followUp.contains("This is the Add button; it posts a new item.") && followUp.contains("button#add"), String(followUp.suffix(900)))
    let answered = session.history.count
    session.change("Is it accessible?")
    _ = await waitUntil(5) { session.pendingTurn != nil }
    try? await Task.sleep(nanoseconds: 200_000_000)
    session.cancelWork()
    _ = await idle()
    check("Stop leaves no pending turn and adds no turn", session.pendingTurn == nil && session.history.count == answered,
          "\(String(describing: session.pendingTurn)) \(session.history.count)")
    studioAssistant.answer = { request in try assistant.respond(request) }

    // Clear starts a new conversation: the thread empties, the assistant forgets it, History keeps every turn (BUG-075).
    check("BUG-075 the conversation holds this session's turns", session.conversation.map(\.request) == ["What does this button do?", "And why is it here?"],
          session.conversation.map(\.request).joined(separator: " | "))
    session.clearConversation()
    check("BUG-075 Clear empties the conversation and keeps History", session.conversation.isEmpty && session.history.count == answered)
    session.change("Where does it post?")
    _ = await idle()
    let fresh = studioAssistant.requests.last { $0.label == "ui-studio:edit" }?.prompt ?? ""
    check("BUG-075 after Clear the assistant gets no earlier turns", !fresh.contains("previous_conversation")
          && !fresh.contains("What does this button do?") && session.conversation.map(\.request) == ["Where does it post?"], String(fresh.suffix(400)))

    // A change is applied, the app reloads, the scenario is restored and verified (AC-12, AC-13).
    watchdog.reached("A change is applied, the app reloads, the scenario is restored and verified")
    assistant.lock.withLock { assistant.edits = [edit("title", "<h1 class=\"title\">Items</h1>", "<h1 class=\"title\">All items</h1>")] }
    session.change("Rename the heading to All items")
    let verifying = await waitUntil(30) { session.history.last?.request == "Rename the heading to All items" && session.busy != nil }
    check("a change being verified is a turn of the thread, not a pending turn as well", verifying && session.pendingTurn == nil,
          "\(verifying) \(String(describing: session.pendingTurn))")
    _ = await idle()
    guard let first = session.history.last else { check("AC-12 a change is recorded", false); await finish(session); return }
    check("AC-12 a change edits the source", first.status == .applied && file().contains("All items") && first.files.map(\.path) == ["web/index.html"],
          "\(first.status) \(first.answer)")
    check("AC-13 the change records its scope, patch and revisions", first.scope == .instance && first.patch.contains("+<h1 class=\"title\">All items</h1>")
          && first.baseRevision != nil && first.finalRevision != nil && first.baseRevision?.id != first.finalRevision?.id)
    check("AC-15 the rebuilt application is verified in the restored scenario", !first.checks.isEmpty && first.checks.allSatisfy(\.passed),
          first.checks.map { "\($0.name)=\($0.passed) \($0.detail)" }.joined(separator: "; "))
    let heading = await text("return document.querySelector('h1').textContent;")
    check("AC-15 the preview shows the change", heading == "All items", heading ?? "nil")
    check("AC-19 before and after captures are linked to the change", first.beforeCapture != nil && first.afterCapture != nil)
    let changePrompt = studioAssistant.requests.last { $0.label == "ui-studio:edit" }?.prompt ?? ""
    check("a change request carries this conversation's question, not those before Clear", changePrompt.contains("Where does it post?")
          && !changePrompt.contains("What does this button do?"), String(changePrompt.suffix(900)))

    // An independent later edit stays when the change is undone (AC-14).
    watchdog.reached("An independent later edit stays when the change is undone")
    try? file().replacingOccurrences(of: "Add item</button>", with: "Add one item</button>").write(to: web.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    session.undo(first.id)
    _ = await idle()
    check("AC-14 undo removes only that change", file().contains("<h1 class=\"title\">Items</h1>") && file().contains("Add one item"),
          file())
    check("AC-14 the undone change is marked", session.history.first { $0.id == first.id }?.status == .undone)

    // An overlapping later edit is a conflict: nothing is written (AC-14).
    watchdog.reached("An overlapping later edit is a conflict")
    assistant.lock.withLock { assistant.edits = [edit("intro", "Everything the team is working on.", "What the team does.")] }
    session.change("Shorten the intro")
    _ = await idle()
    if let second = session.history.last, second.status == .applied {
        let mine = file().replacingOccurrences(of: "What the team does.", with: "What the whole team does.")
        try? mine.write(to: web.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        session.undo(second.id)
        _ = await idle()
        check("AC-14 an overlapping undo is a conflict", session.history.first { $0.id == second.id }?.status == .conflict
              && session.undoConflicts[second.id] != nil)
        check("AC-14 a conflicting undo writes nothing", file() == mine)
    } else {
        check("AC-14 the second change applies", false, session.history.last?.answer ?? "nil")
    }

    // An edit the assistant gets wrong is retried once with the problem, then applied (EDIT-03).
    watchdog.reached("An edit the assistant gets wrong is retried once with the problem, then applied")
    assistant.lock.withLock {
        assistant.edits = [edit("missing", "<p>Five</p>", "<p>5</p>"), edit("fixed", "<p>Four</p>", "<p>4</p>")]
    }
    session.change("Use digits for the last paragraph")
    _ = await idle()
    let retried = session.history.last
    check("EDIT-03 an edit whose text is not found is retried once", retried?.status == .applied && file().contains("<p>4</p>"),
          "\(retried?.status.rawValue ?? "nil") \(retried?.answer ?? "")")
    let retryPrompt = studioAssistant.requests.last { $0.label == "ui-studio:edit" }?.prompt ?? ""
    check("EDIT-03 the retry tells the assistant what failed", retryPrompt.contains("<p>Five</p>") || retryPrompt.lowercased().contains("not found"))

    // A materially ambiguous request is clarified before anything is edited (REQ-004, EDIT-02).
    watchdog.reached("A materially ambiguous request is clarified before anything is edited")
    assistant.lock.withLock {
        assistant.edits = [["scope": "shared", "scopeNote": "The paragraphs share one style.", "needsClarification": true,
                            "question": "Only this paragraph, or every paragraph of the section?",
                            "options": ["Only this paragraph", "Every paragraph"], "summary": "", "edits": []],
                           edit("bold", "<p>One</p>", "<p><strong>One</strong></p>")]
    }
    let beforeClarification = file()
    session.change("Make the paragraph bold")
    _ = await idle()
    let asking = session.history.last
    check("REQ-004 an ambiguous request asks before editing", asking?.status == .clarification && asking?.options.count == 2
          && file() == beforeClarification, "\(asking?.status.rawValue ?? "nil")")
    if let asking {
        session.answerClarification(asking, choice: "Only this paragraph")
        _ = await idle()
        let clarified = session.history.last
        let clarifiedPrompt = studioAssistant.requests.last { $0.label == "ui-studio:edit" }?.prompt ?? ""
        check("REQ-004 the answer goes to the assistant and the change is applied", clarifiedPrompt.contains("Only this paragraph")
              && clarified?.status == .applied && file().contains("<p><strong>One</strong></p>"), "\(clarified?.status.rawValue ?? "nil")")
        check("REQ-004 the answer reaches the assistant with the question it asked",
              clarifiedPrompt.contains("Only this paragraph, or every paragraph of the section?"), String(clarifiedPrompt.suffix(900)))
        check("REQ-004 the answered question is not left open", !session.history.contains { $0.status == .clarification })
    }

    // A change that breaks the build: the failure is visible and the previous preview is stale (AC-15).
    watchdog.reached("A change that breaks the build")
    assistant.lock.withLock {
        assistant.edits = [edit("broken", "<ul id=\"list\"></ul>", "<ul id=\"list\"></ul><vite-error-overlay>Failed to compile app.js</vite-error-overlay>")]
    }
    session.change("Break the build")
    _ = await idle()
    let broken = session.history.last
    check("AC-15 a build failure fails the verification", broken?.checks.first?.passed == false, broken?.checks.map(\.name).joined(separator: ",") ?? "nil")
    check("AC-15 the build error is shown and the previous preview is marked stale", session.buildError != nil && session.stalePreview != nil
          && session.state == .degraded, "\(session.buildError ?? "nil") \(session.state)")
    if let broken {
        session.undo(broken.id)
        _ = await idle()
        check("AC-15 undoing the breaking change clears the stale preview", session.buildError == nil && session.stalePreview == nil,
              session.buildError ?? "")
    }

    // BUG-067: a build error overlay that goes away without a reload (fast refresh fixed it, the dialog was
    // closed) clears the build error and the stale preview.
    watchdog.reached("A build error overlay that goes away clears the stale preview")
    _ = try? await session.call("document.body.appendChild(document.createElement('vite-error-overlay')).textContent = 'Failed to compile app.js'; return true;")
    let overlayShown = await waitUntil(5) { session.buildError != nil && session.stalePreview != nil }
    _ = try? await session.call("document.querySelector('vite-error-overlay').remove(); return true;")
    let overlayCleared = await waitUntil(5) { session.buildError == nil && session.stalePreview == nil }
    check("BUG-067 the stale preview clears when the build error overlay goes away", overlayShown && overlayCleared,
          "\(overlayShown) \(session.buildError ?? "nil")")
    check("BUG-067 the clearing signal is not listed as an empty event", !session.events.contains { $0.kind == .buildError && $0.detail.isEmpty })

    // BUG-067: only compile and bundle failures in the dev server's log fail a change's rebuild check.
    let handled = """
        [fx] rates unavailable in client-web-app: Error: marketplace unreachable
            at fetchRates (lib/fx/server.ts:20:11)
         ⨯ Error: boom
            at Page (app/page.tsx:4:9)
        SyntaxError: Unexpected token < in JSON at position 0
        Error: connect ECONNREFUSED 127.0.0.1:5432
         GET /studio 200 in 1043ms
        """
    check("BUG-067 errors of an application that built are not build failures", StudioChangeFlow.buildFailure(in: handled) == nil,
          StudioChangeFlow.buildFailure(in: handled) ?? "")
    let failures = [
        " ⨯ ./app/page.tsx\nModule not found: Can't resolve './missing'",
        "Failed to compile.",
        " ⨯ ./app/page.tsx:3:7\nParsing ecmascript source code failed",
        "[vite] Internal server error: Transform failed with 1 error:",
        "[plugin:vite:react-babel] /src/App.tsx: Unexpected token (3:4)",
        "[vite] Pre-transform error: Failed to resolve import \"./x\" from \"src/App.tsx\". Does the file exist?",
        "✘ [ERROR] Expected \";\" but found \"x\"",
        "src/app.ts(3,7): error TS2322: Type 'string' is not assignable to type 'number'.",
        "ERROR in ./src/index.js 3:7",
        "SyntaxError: /app/src/App.js: Unexpected token (3:4)",
        "Error: \n  x Expected ';', got 'foo'\nCaused by:\n    Syntax Error",
    ]
    let missed = failures.filter { StudioChangeFlow.buildFailure(in: handled + "\n" + $0) == nil }
    check("BUG-067 compile and bundle failures of common dev servers are build failures", missed.isEmpty, missed.joined(separator: " || "))

    // An unknown request is prepared once, validated, registered and then served without the model (AC-05, AC-06).
    watchdog.reached("An unknown request is prepared once, validated, registered and then served without the model")
    assistant.lock.withLock {
        assistant.proposal = ["rules": [["id": "stats", "method": "GET", "path": "/api/stats", "operation": "respond",
                                         "responseStatus": 200, "responseBody": #"{"open":2}"#,
                                         "evidence": [["kind": "observation", "detail": "Requested by the page"]]]],
                              "assumptions": ["The stats endpoint returns counts."]]
    }
    let callsBefore = studioAssistant.requests.filter { $0.label == "ui-studio:prepare" }.count
    let stats = await text("const r = await fetch('/api/stats'); return r.status + ' ' + await r.text();")
    check("AC-05 an unknown request is prepared and answered", stats == "200 {\"open\":2}", stats ?? "nil")
    let again = await text("const r = await fetch('/api/stats'); return String(r.status);")
    let callsAfter = studioAssistant.requests.filter { $0.label == "ui-studio:prepare" }.count
    check("AC-06 a registered rule serves later requests without the model", again == "200" && callsAfter == callsBefore + 1,
          "\(again ?? "nil") \(callsAfter - callsBefore)")
    check("SIM-05 the prepared rule is kept for later sessions", StudioStore.loadEnvironment(root)?.rules.contains { $0.id == "stats" } == true)
    let prepareRequest = studioAssistant.requests.last { $0.label == "ui-studio:prepare" }
    check("AC-17 preparation is read-only and has no web access", prepareRequest?.allowWeb == false
          && prepareRequest?.readableFolder?.standardizedFileURL.path == root.standardizedFileURL.path)
    check("AC-17 the model never sees confidential values", !(prepareRequest?.prompt.contains("markview-test-token") ?? true))
    assistant.lock.withLock { assistant.proposal = ["rules": [["id": "bad", "method": "GET", "path": "/api/broken", "operation": "list", "entity": "nothing"]]] }
    let invalid = await text("const r = await fetch('/api/broken'); return String(r.status);")
    check("AC-07 an invalid proposal ends in a controlled error", invalid == "503", invalid ?? "nil")
    check("AC-07 an invalid proposal changes nothing", StudioStore.loadEnvironment(root)?.rules.contains { $0.id == "bad" } != true)

    // BUG-089: a page's request whose rule takes long is answered "preparing" at once; the page is loaded again when the rule is ready.
    watchdog.reached("BUG-089 a slow rule is answered preparing, then the page is loaded again")
    let scenarioBeforeBug089 = session.scenario
    let provisionalBefore = StudioRequestPath.provisionalAfter
    StudioRequestPath.provisionalAfter = 0.6
    studioAssistant.answer = { request in
        if request.label == "ui-studio:prepare" { try await Task.sleep(nanoseconds: 2_500_000_000) }
        return try assistant.respond(request)
    }
    assistant.lock.withLock {
        assistant.proposal = ["rules": [["id": "slow-stats", "method": "GET", "path": "/api/slow-stats", "operation": "respond",
                                         "responseStatus": 200, "responseBody": #"{"open":7}"#,
                                         "evidence": [["kind": "observation", "detail": "Requested by the page"]]]],
                              "assumptions": []]
    }
    let slowAsked = Date()
    let slow = await text("const r = await fetch('/api/slow-stats'); return r.status + ' ' + r.headers.get('x-markview-simulation');")
    let slowElapsed = Date().timeIntervalSince(slowAsked)
    check("BUG-089 the page's request is answered preparing long before its rule is ready", slow == "503 preparing" && slowElapsed < 2.0,
          "\(slow ?? "nil") after \(slowElapsed) s")
    let slowRegistered = await waitUntil(10) { StudioStore.loadEnvironment(root)?.rules.contains { $0.id == "slow-stats" } == true }
    check("BUG-089 the rule is still prepared and kept after the page was answered", slowRegistered)
    let reloaded = await waitUntil(10) { session.sessionLog.entries.contains { $0.text.contains("answered \"preparing\"; the page is loaded again once") } }
    _ = await waitUntil(10) { session.state == .ready || session.state == .degraded }
    let served = await text("const r = await fetch('/api/slow-stats'); return r.status + ' ' + await r.text();")
    check("BUG-089 the page is loaded again once the rule is ready, and then served from it", reloaded && served == "200 {\"open\":7}",
          "\(reloaded) \(served ?? "nil")")
    StudioRequestPath.provisionalAfter = provisionalBefore
    studioAssistant.answer = { request in try assistant.respond(request) }

    // BUG-089: switching the scenario does not throw away a rule that is being prepared.
    watchdog.reached("BUG-089 a rule in preparation survives a scenario switch")
    studioAssistant.answer = { request in
        if request.label == "ui-studio:prepare" { try await Task.sleep(nanoseconds: 2_000_000_000) }
        return try assistant.respond(request)
    }
    assistant.lock.withLock {
        assistant.proposal = ["rules": [["id": "survives", "method": "GET", "path": "/api/survives", "operation": "respond",
                                         "responseStatus": 200, "responseBody": #"{"kept":true}"#,
                                         "evidence": [["kind": "observation", "detail": "Requested by the page"]]]],
                              "assumptions": []]
    }
    Task { _ = await text("const r = await fetch('/api/survives'); return String(r.status);") }
    _ = await waitUntil(5) { session.preparation.records["GET /api/survives"]?.status == .preparing }
    var other = session.scenario
    other.id = "survive-switch"
    other.name = "Survive switch"
    session.activate(other)
    _ = await idle()
    let survived = await waitUntil(10) { StudioStore.loadEnvironment(root)?.rules.contains { $0.id == "survives" } == true }
    check("BUG-089 the rule prepared while the scenario changed is registered, not cancelled", survived
          && session.preparation.records["GET /api/survives"]?.status == .registered,
          "\(session.preparation.records["GET /api/survives"]?.status.rawValue ?? "nil") \(session.preparation.records["GET /api/survives"]?.message ?? "")")
    studioAssistant.answer = { request in try assistant.respond(request) }

    // BUG-088: a restore for the same test user keeps the sign-in cookies; consent and the like are cleared; another user starts signed out.
    watchdog.reached("BUG-088 sign-in cookies survive a restore for the same test user")
    _ = await text("document.cookie = 'sb-demo-auth-token=abc123; path=/'; document.cookie = 'cookie_consent=yes; path=/'; return document.cookie;")
    var sameUser = session.scenario
    sameUser.id = "same-user"
    sameUser.name = "Same user"
    session.activate(sameUser)
    _ = await idle()
    let cookiesAfterSwitch = await text("return document.cookie;") ?? ""
    check("BUG-088 the sign-in cookie stays after a switch to a scenario of the same user, the consent cookie does not",
          cookiesAfterSwitch.contains("sb-demo-auth-token=abc123") && !cookiesAfterSwitch.contains("cookie_consent"), cookiesAfterSwitch)
    session.reset()
    _ = await idle()
    let cookiesAfterReset089 = await text("return document.cookie;") ?? ""
    check("BUG-088 Reset starts signed out, as before", !cookiesAfterReset089.contains("sb-demo-auth-token"), cookiesAfterReset089)
    _ = await text("document.cookie = 'sb-demo-auth-token=abc123; path=/'; return document.cookie;")
    var stranger = session.scenario
    stranger.id = "another-user"
    stranger.name = "Another user"
    stranger.role.user = .object(["id": .string("someone-else")])
    session.activate(stranger)
    _ = await idle()
    let afterOther = await text("return document.cookie;") ?? ""
    check("BUG-088 a scenario of another test user starts signed out", !afterOther.contains("sb-demo-auth-token"), afterOther)
    session.activate(scenarioBeforeBug089)
    _ = await idle()

    // A WebSocket and a GraphQL field nothing answers yet are prepared like a request, then simulated (REQ-015).
    watchdog.reached("REQ-015 an unknown WebSocket and GraphQL field are prepared, then simulated")
    assistant.lock.withLock {
        assistant.proposal = ["rules": [], "assumptions": ["The page listens for live updates."], "graphql": "[]",
                              "channels": #"[{"id":"live","path":"/ws/live","protocol":"raw","onConnect":[{"data":{"type":"hello"}}],"onMessage":[{"match":{"type":"ping"},"reply":[{"data":{"type":"pong"}}]}],"evidence":[{"kind":"observation","detail":"Opened by the page"}]}]"#]
    }
    let live = await text("""
        return await new Promise(resolve => {
          const ws = new WebSocket('/ws/live'); const log = [];
          ws.onmessage = e => { log.push(JSON.parse(e.data).type); if (log.length === 1) ws.send(JSON.stringify({ type: 'ping' })); else { ws.close(); resolve(log.join(',')); } };
          ws.onclose = e => { if (log.length < 2) resolve('closed ' + e.code); };
          setTimeout(() => resolve('timeout'), 30000);
        });
        """)
    check("REQ-015 an unknown WebSocket is prepared, then connects and answers", live == "hello,pong", live ?? "nil")
    let channelPrompt = studioAssistant.requests.last { $0.label == "ui-studio:prepare" }
    check("REQ-015 the preparation asks for a channel by its contract", channelPrompt?.prompt.contains("WS /ws/live") == true
          && channelPrompt?.prompt.contains("real-time connection") == true, channelPrompt.map { String($0.prompt.prefix(300)) } ?? "no prompt")
    // Environment persistence is queued on the session's I/O queue; the response can arrive before the file is written.
    let channelSaved = await waitUntil(5) { StudioStore.loadEnvironment(root)?.channels?.contains { $0.id == "live" } == true }
    check("REQ-015 the prepared channel is kept for later sessions", channelSaved)
    // BUG-100: a page-initiated unsupported protocol is visible in the conversation as well as the log and environment.
    assistant.lock.withLock {
        assistant.proposal = ["rules": [], "assumptions": [], "graphql": "[]", "channels": "[]",
                              "unsupported": true, "reason": "custom binary framing"]
    }
    let closed = await text("""
        return await new Promise(resolve => {
          const ws = new WebSocket('/ws/binary');
          ws.onclose = () => resolve('closed');
          setTimeout(() => resolve('timeout'), 30000);
        });
        """)
    check("BUG-100 an unsupported page channel is named in the turn, log and environment", closed == "closed"
          && session.conversation.contains { $0.answer.contains("WS /ws/binary") && $0.answer.contains("custom binary framing") }
          && session.sessionLog.entries.contains { $0.text.contains("/ws/binary") && $0.text.contains("custom binary framing") }
          && session.dependencies.contains { $0.id.contains("/ws/binary") && $0.mode == .unsupported && $0.note.contains("custom binary framing") })
    assistant.lock.withLock {
        assistant.proposal = ["rules": [], "assumptions": ["The page shows its team."], "channels": "[]",
                              "graphql": #"[{"id":"q-team","kind":"query","field":"team","action":"respond","response":{"name":"Core","size":3}}]"#]
    }
    let team = await text("""
        const r = await fetch('/graphql', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ query: '{ team { name } }' }) });
        return r.status + ' ' + JSON.stringify(await r.json());
        """)
    check("REQ-015 an unknown GraphQL field is prepared and answered for its selection", team == #"200 {"data":{"team":{"name":"Core"}}}"#, team ?? "nil")
    let operationSaved = await waitUntil(5) { StudioStore.loadEnvironment(root)?.graphQL?.contains { $0.id == "q-team" } == true }
    check("REQ-015 the prepared operation is kept", operationSaved)

    // The page cannot leave the application (AC-16): another site is a local stand-in page, and nothing is sent (REQ-010).
    watchdog.reached("The page cannot leave the application")
    _ = try? await session.call("location.href = 'https://example.org/elsewhere'; return true;")
    _ = await waitUntil(10) { session.webView.url?.host == "example.org" && !session.webView.isLoading }
    let standIn = await text("return document.getElementById('continue') ? document.title : '';")
    check("AC-16 the page cannot navigate away from the application",
          session.events.contains { $0.kind == .blocked && $0.detail.contains("example.org") } && standIn?.contains("nothing is sent") == true,
          standIn ?? "nil")
    _ = try? await session.call("document.getElementById('continue').click(); return true;")
    _ = await waitUntil(10) { session.webView.url?.port == port && !session.webView.isLoading }
    let stillHere = await text("return location.origin;")
    check("REQ-010 Continue as Test User without a return address goes back to the application", stillHere?.contains("\(port)") == true,
          stillHere ?? "nil")

    // Captures and their comparison (AC-19, AC-20).
    watchdog.reached("Captures and their comparison")
    let before = session.history.first { $0.beforeCapture != nil && $0.afterCapture != nil }
    if let before, let a = before.beforeCapture, let b = before.afterCapture {
        session.compare(a, b)
        _ = await waitUntil(10) { session.comparison != nil }
        let comparison = session.comparison
        check("AC-20 captures of the same scenario are comparable", comparison?.reasons.isEmpty == true, comparison?.reasons.joined(separator: "; ") ?? "nil")
        check("AC-20 the difference image shows the change", comparison?.diffFile.map { fm.fileExists(atPath: $0.path) } == true
              && (comparison?.changedRatio ?? 0) > 0)
        let capture = session.captures.first { $0.id == a }
        check("AC-19 a capture records revision, scenario and rendering", capture?.rendering.viewport.width == session.viewport.width
              && capture?.rendering.engine.hasPrefix("WebKit") == true && capture?.scenarioId == session.scenario.id)
    } else {
        check("AC-20 a change with captures exists", false)
    }
    session.captureNow()
    _ = await idle()
    check("BUG-067 the capture notice names the scenario once", session.notice == "Saved a capture of \(session.scenario.name).",
          session.notice ?? "nil")

    // Feature export and revalidation (AC-21, AC-22).
    watchdog.reached("Feature export and revalidation")
    let exportable = session.exportableOperations.map(\.id)
    session.exportFeature(title: "Digits in the list", summary: "Paragraph numbers as digits.", operations: exportable)
    _ = await idle()
    let package = session.packages.first
    // Tracking (REQ-012) writes its own features into the same store: look at the exported one.
    let exported = package?.featureSlug ?? "-"
    check("AC-21 the export creates a feature with requirements", package != nil && store.objects.contains { $0.slug == exported && $0.kind == .requirement },
          session.notice ?? "")
    check("AC-21 the package has revisions, scenario, rendering, patch and checks", package?.patch.isEmpty == false && package?.checks.isEmpty == false
          && package?.rendering != nil && package?.files.isEmpty == false)
    let overview = store.overviews[exported]?.body ?? ""
    check("AC-21 the feature overview carries scenario, revisions, rendering, requests and verification",
          ["Scenario:", "Baseline code revision", "Final code revision", "Rendering:", "Use digits for the last paragraph", "Verification"]
            .allSatisfy(overview.contains), String(overview.prefix(800)))
    check("AC-21 each change becomes a requirement with its code changes",
          store.objects.contains { $0.slug == exported && $0.kind == .requirement && $0.body.contains("```diff") && $0.body.contains("<p>4</p>") })
    check("AC-21 the captures are attached to the feature", store.objects.contains { $0.slug == exported && $0.kind == .source })
    try? (file() + "<!-- later -->\n").write(to: web.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    await session.revalidatePackages()
    check("AC-22 a later change of the files marks the package for revalidation", session.packages.first?.status == .revalidationRequired
          && session.packages.first?.changedSince == ["web/index.html"])

    // BUG-068: a change restores the scenario first, and the restored page can be laid out differently (here a consent
    // banner comes back because storage is cleared). The change must still go to the element the person selected, never
    // to whatever now sits at its old position.
    watchdog.reached("A change goes to the selected element when the restored page is laid out differently")
    try? consentHTML.write(to: web.appendingPathComponent("consent.html"), atomically: true, encoding: .utf8)
    var consentScenario = session.scenario
    consentScenario.id = "consent"
    consentScenario.name = "Consent"
    consentScenario.route = "/consent.html"
    consentScenario.steps = []
    session.activate(consentScenario)
    _ = await idle()
    await clickElement(".accept")
    _ = await waitUntil(5) { true }
    let bannerGone = await text("return String(document.querySelector('.consent') === null);")
    check("BUG-068 accepting removes the banner", bannerGone == "true", bannerGone ?? "nil")
    session.setMode(.select)
    try? await Task.sleep(nanoseconds: 600_000_000)
    await clickElement(".cta")
    _ = await waitUntil(10) { session.selection?.tag.hasPrefix("button.cta") == true }
    check("BUG-068 the card's button is selected", session.selection?.tag.hasPrefix("button.cta") == true, session.selection?.tag ?? "nil")
    session.setMode(.interact)
    let editsBefore = studioAssistant.requests.filter { $0.label == "ui-studio:edit" }.count
    assistant.lock.withLock { assistant.edits = [edit("cta", "Plan with us", "Plan it with us", path: "web/consent.html")] }
    session.change("Make this button friendlier")
    _ = await idle()
    let editRequests = studioAssistant.requests.filter { $0.label == "ui-studio:edit" }
    let editPrompt = editRequests.count > editsBefore ? editRequests.last?.prompt ?? "" : ""
    check("BUG-068 the assistant is given the selected element, not the banner's button",
          editPrompt.contains("button.cta") && !editPrompt.contains("button.accept"), String(editPrompt.prefix(300)))
    check("BUG-068 the change records the selected element", session.history.last?.selection.hasPrefix("button.cta") == true,
          session.history.last?.selection ?? "nil")

    await trackingChecks(session, store: store, assistant: assistant, root: root, idle: idle)

    // BUG-069: an element made by a bundled chunk is traced to its source file through the chunk's source map; a chunk
    // without a map falls back to searching for the component, offered as a candidate.
    watchdog.reached("A bundled chunk's element is traced to its source file")
    let chunks = web.appendingPathComponent("_next/static/chunks")
    try? fm.createDirectory(at: chunks, withIntermediateDirectories: true)
    try? fm.createDirectory(at: web.appendingPathComponent("src"), withIntermediateDirectories: true)
    try? chunkHTML.write(to: web.appendingPathComponent("chunk.html"), atomically: true, encoding: .utf8)
    try? chunkJS.write(to: chunks.appendingPathComponent("app_0abc._.js"), atomically: true, encoding: .utf8)
    try? cardTSX.write(to: web.appendingPathComponent("src/Card.tsx"), atomically: true, encoding: .utf8)
    let cardURL = web.appendingPathComponent("src/Card.tsx").absoluteString
    try? #"{"version":3,"sources":[],"sections":[{"offset":{"line":0,"column":0},"map":{"version":3,"sources":["\#(cardURL)"],"names":[],"mappings":"AAAA;AACA;AAIA;AACA"}}]}"#
        .write(to: chunks.appendingPathComponent("app_0abc._.js.map"), atomically: true, encoding: .utf8)
    var chunkScenario = session.scenario
    chunkScenario.id = "chunk"
    chunkScenario.name = "Chunk"
    chunkScenario.route = "/chunk.html"
    chunkScenario.steps = []
    session.activate(chunkScenario)
    _ = await idle()
    session.setMode(.select)
    try? await Task.sleep(nanoseconds: 600_000_000)
    await clickElement(".card")
    _ = await waitUntil(10) { session.selection?.tag.hasPrefix("div.card") == true }
    let traced = session.selection
    check("BUG-069 the element's source file and line come from the chunk's source map",
          traced?.sourcePath == "web/src/Card.tsx" && traced?.line == 6 && traced?.mapping == .exact,
          "\(traced?.sourcePath ?? "nil"):\(traced?.line ?? -1) \(traced.map { "\($0.mapping)" } ?? "nil")")
    session.setMode(.interact)
    let unmapped = StudioSelectionContext(["rect": ["x": 0, "y": 0, "width": 10, "height": 10], "tag": "div.card", "selector": "div.card",
                                           "source": ["framework": "react", "mapping": "component", "component": "Card",
                                                      "file": "http://127.0.0.1:\(port)/_next/static/chunks/missing_0x._.js",
                                                      "generatedLine": 3, "generatedColumn": 20, "generatedOwn": true]])!
    let fallback = StudioSourceResolution.resolve(unmapped, root: root, appFolder: web, tagName: "div")
    check("BUG-069 a chunk without a usable map falls back to the component's file as a candidate",
          fallback.path == "web/src/Card.tsx" && fallback.mapping == .candidate && fallback.line == 3,
          "\(fallback.path ?? "nil"):\(fallback.line ?? -1) \(fallback.mapping)")

    // BUG-071: recording keeps writing steps after the application loads another page, and Reset replays them across it.
    watchdog.reached("Recording follows the application to another page")
    try? recordHTML.write(to: web.appendingPathComponent("rec.html"), atomically: true, encoding: .utf8)
    try? recordNextHTML.write(to: web.appendingPathComponent("rec-next.html"), atomically: true, encoding: .utf8)
    var recordScenario = session.scenario
    recordScenario.id = "record"
    recordScenario.name = "Record"
    recordScenario.route = "/rec.html"
    recordScenario.steps = []
    session.activate(recordScenario)
    _ = await idle()
    session.setMode(.record)
    _ = await idle()
    check("BUG-071 recording starts", session.mode == .record, "\(session.mode)")
    await clickElement("#go")
    _ = await waitUntil(5) { session.recordedSteps.count == 1 }
    await clickElement("#next")
    var nextPath: String?
    for _ in 0..<100 {
        nextPath = await text("return document.getElementById('q') ? location.pathname : '';")
        if nextPath == "/rec-next.html" { break }
        try? await Task.sleep(nanoseconds: 100_000_000)
    }
    check("BUG-071 the link loads the next page", nextPath == "/rec-next.html", nextPath ?? "nil")
    _ = try? await session.call("const q = document.getElementById('q'); q.value = 'milk'; q.dispatchEvent(new Event('change', { bubbles: true })); return true;")
    await clickElement("#done")
    _ = await waitUntil(5) { session.recordedSteps.count >= 4 }
    let recorded = session.recordedSteps.map { "\($0.action.rawValue) \($0.selector ?? "") \($0.text ?? "")".trimmingCharacters(in: .whitespaces) }
    check("BUG-071 the steps on the page the link loaded are recorded too",
          recorded == ["click #go", "click #next", "type #q milk", "click #done"], recorded.joined(separator: " | "))
    session.setMode(.interact)
    session.saveScenario(name: "Record trip", kind: .custom)
    session.reset()
    _ = await idle()
    let replayed = await text("return location.pathname + ' ' + (document.body.dataset.done || '');")
    check("BUG-071 Reset replays the steps across the page load", replayed == "/rec-next.html milk", replayed ?? "nil")
    check("BUG-071 the replay reports no failed step", !(session.notice ?? "").contains("restoration step failed"), session.notice ?? "")

    // A navigate step must load the document, including the server's routing and redirects, before later steps run.
    recordScenario.steps = [StudioStep(action: .navigate, text: "/rec-next.html"),
                            StudioStep(action: .type, selector: "#q", text: "tea"),
                            StudioStep(action: .click, selector: "#done")]
    session.activate(recordScenario)
    _ = await idle()
    let navigated = await text("return location.pathname + ' ' + (document.body.dataset.done || '');")
    check("a navigate step loads the destination document before the following steps", navigated == "/rec-next.html tea", navigated ?? "nil")

    await contextChecks(session, web: web, root: root, assistant: assistant, text: text, idle: idle)
    contextTrackingChecks(session, store: store)
    await requestImageChecks(session, root: root, assistant: assistant, idle: idle)
    await browserChecks(session, web: web, root: root, text: text, idle: idle, clickElement: clickElement)
    await standInChecks(session, web: web, text: text, idle: idle)
    await finish(session, port: port)
}

/// REQ-005 in a real session: the images of the request box are saved under `.dde/studio/attachments/` (kept out of Git),
/// recorded on the turn, shown on the pending turn, given to the assistant as files and named in its prompt; a request of
/// images alone is allowed; an answered clarification keeps the images; a later turn only counts them; Clear leaves the
/// files; and a request whose images cannot be saved is not sent.
@MainActor
private func requestImageChecks(_ session: StudioSession, root: URL, assistant: Assistant, idle: () async -> Bool) async {
    watchdog.reached("REQ-005 images in the request box")
    let fm = FileManager.default
    func makePNG(_ width: Int, _ height: Int, _ color: NSColor) -> Data {
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        color.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        image.unlockFocus()
        return ImageAttachments.pngData(from: image) ?? Data()
    }
    func editRequests() -> [CLICompletion.Request] { studioAssistant.requests.filter { $0.label == "ui-studio:edit" } }
    func file(_ path: String) -> URL { root.appendingPathComponent(path) }
    func samePath(_ a: URL, _ b: URL) -> Bool { a.standardizedFileURL.path == b.standardizedFileURL.path }
    let blue = makePNG(120, 80, .systemBlue), red = makePNG(60, 40, .systemRed), green = makePNG(30, 30, .systemGreen)
    var box = ImageAttachmentList()
    box.add([blue, red])
    check("REQ-005 the request box holds the images", box.items.count == 2)

    // A request with two images and a text: the pending turn shows them, they are saved, recorded, given and named.
    session.clearConversation()
    let previousAnswer = studioAssistant.answer
    studioAssistant.answer = { request in
        if request.label == "ui-studio:edit" { try await Task.sleep(nanoseconds: 1_500_000_000) }
        return try assistant.respond(request)
    }
    session.change("Make the page look like the mock-up", attachments: box.items)
    let shown = await waitUntil(10) { session.pendingTurn?.attachments.count == 2 && session.busy != nil }
    let pendingImages = session.pendingTurn?.attachments ?? []
    check("REQ-005 the pending turn shows the images of the request", shown && pendingImages.allSatisfy { fm.fileExists(atPath: file($0).path) },
          "\(pendingImages)")
    _ = await idle()
    studioAssistant.answer = previousAnswer
    guard let sent = session.history.last, sent.request == "Make the page look like the mock-up" else {
        check("REQ-005 the request with images is a turn", false, session.history.last?.request ?? "nil")
        return
    }
    let paths = sent.attachedImages
    check("REQ-005 the turn records the images as project-relative paths in .dde/studio/attachments",
          paths.count == 2 && paths.allSatisfy { StudioStore.isAttachmentPath($0) } && Set(paths).count == 2 && paths == pendingImages, "\(paths)")
    check("REQ-005 the images are written there as PNG files, as the box held them",
          paths.count == 2 && (try? Data(contentsOf: file(paths[0]))) == blue && (try? Data(contentsOf: file(paths[1]))) == red)
    check("REQ-005 the file names are eight hex digits", paths.allSatisfy { path in
        let name = (path as NSString).deletingPathExtension.components(separatedBy: "/").last ?? ""
        return name.count == 8 && name.allSatisfy { "0123456789abcdef".contains($0) }
    }, "\(paths)")
    check("REQ-005 the images stay out of Git", !shell("git status --porcelain", in: root).1.contains(".dde")
          && paths.allSatisfy { shell("git check-ignore -q \($0)", in: root).0 == 0 }, shell("git status --porcelain", in: root).1)
    let request = editRequests().last
    let imagePaths = request?.images ?? []
    check("REQ-005 the assistant gets the images with the request, after the page or element picture",
          paths.count == 2 && imagePaths.contains { samePath($0, file(paths[0])) } && imagePaths.contains { samePath($0, file(paths[1])) }
          && imagePaths.count >= 2 && samePath(imagePaths[imagePaths.count - 2], file(paths[0])) && samePath(imagePaths[imagePaths.count - 1], file(paths[1])),
          imagePaths.map(\.path).joined(separator: ", "))
    let prompt = request?.prompt ?? ""
    check("REQ-005 the prompt names the images, so an engine without an image option can open them",
          paths.count == 2 && prompt.contains("<attached_images>\n- \(paths[0])\n- \(paths[1])\n</attached_images>")
          && prompt.contains("open each with your tools") && prompt.hasSuffix("Request: Make the page look like the mock-up"), String(prompt.suffix(500)))
    check("REQ-005 the turn is answered and the pending turn is gone", sent.status == .answered && session.pendingTurn == nil)

    // A later request without images: the earlier turn says how many it had, never where they are.
    session.change("And what is the heading made of?")
    _ = await idle()
    let later = editRequests().last?.prompt ?? ""
    check("REQ-005 a later turn carries the count of the earlier images, not their paths",
          later.contains("2 images attached") && !later.contains(paths[0]) && !later.contains(paths[1]) && !later.contains("attached_images"),
          String(later.suffix(600)))
    check("REQ-005 a request without images has no attachments recorded", session.history.last?.attachments == nil)

    // Images alone are a request.
    let before = session.history.count
    session.change("   ", attachments: [])
    check("REQ-005 neither text nor images is no request", session.history.count == before && session.busy == nil && session.pendingTurn == nil)
    box.removeAll()
    box.add([green])
    session.change("", attachments: box.items)
    _ = await idle()
    let imageOnly = session.history.last
    check("REQ-005 a request of images alone is sent with the default text",
          imageOnly?.request == StudioPrompts.imageOnlyRequest && imageOnly?.attachedImages.count == 1 && imageOnly?.status == .answered
          && editRequests().last?.prompt.hasSuffix("Request: " + StudioPrompts.imageOnlyRequest) == true && editRequests().last?.images.contains {
              $0.lastPathComponent == (imageOnly?.attachedImages.first as NSString?)?.lastPathComponent } == true,
          "\(imageOnly?.request ?? "nil") \(imageOnly?.attachedImages ?? [])")

    // The assistant asks first: answering keeps the request's images and takes the ones added to the answer.
    box.removeAll()
    box.add([blue])
    assistant.lock.withLock {
        assistant.edits = [["scope": "shared", "scopeNote": "", "needsClarification": true, "question": "The whole page or this section?",
                            "options": ["The whole page", "This section"], "summary": "", "edits": []],
                           answerPlan("Noted: this section."), answerPlan("Noted again.")]
    }
    session.change("Use the colours of the picture", attachments: box.items)
    _ = await idle()
    let asking = session.history.last
    check("REQ-005 a request that is asked about keeps its images on the turn", asking?.status == .clarification && asking?.attachedImages.count == 1,
          "\(asking?.status.rawValue ?? "nil") \(asking?.attachedImages ?? [])")
    if let asking {
        box.removeAll()
        box.add([red])
        session.answerClarification(asking, choice: "This section", attachments: box.items)
        _ = await idle()
        let answered = session.history.last
        let answeredRequest = editRequests().last
        let answeredPrompt = answeredRequest?.prompt ?? ""
        let original = asking.attachedImages.first ?? "none"
        check("REQ-005 the answered turn keeps the request's image and takes the one added to the answer",
              answered?.id == asking.id && answered?.attachedImages.count == 2 && answered?.attachedImages.first == original
              && answered?.attachedImages.last != original, "\(answered?.attachedImages ?? [])")
        check("REQ-005 the answer sends the request's image again with the new one",
              answeredPrompt.contains("- \(original)") && answeredPrompt.contains("- \(answered?.attachedImages.last ?? "none")")
              && answeredPrompt.contains("This section") && answeredRequest?.images.count ?? 0 >= 2
              && answeredRequest?.images.contains { samePath($0, file(original)) } == true, String(answeredPrompt.suffix(500)))
        check("REQ-005 the answered question is not left open", !session.history.contains { $0.status == .clarification })
        // An answer made of an image alone.
        assistant.lock.withLock {
            assistant.edits = [["scope": "shared", "scopeNote": "", "needsClarification": true, "question": "Which section?",
                                "options": ["Top", "Bottom"], "summary": "", "edits": []], answerPlan("Done.")]
        }
        session.change("Match the colours", attachments: [])
        _ = await idle()
        if let second = session.history.last, second.status == .clarification {
            box.removeAll()
            box.add([green])
            session.answerClarification(second, choice: "", attachments: box.items)
            _ = await idle()
            check("REQ-005 an answer of an image alone is sent", editRequests().last?.prompt.contains("The person answered your question: "
                  + StudioPrompts.imageOnlyAnswer) == true && session.history.last?.attachedImages.count == 1)
        } else {
            check("REQ-005 an answer of an image alone is sent", false, session.history.last?.status.rawValue ?? "nil")
        }
    }

    // The history file holds the images of a turn, so they are shown again when the session is reopened.
    let stored = await waitUntil(5) { StudioStore.loadHistory(root).first { $0.id == sent.id }?.attachedImages == paths }
    check("REQ-005 the saved history keeps the images of the turn", stored, "\(StudioStore.loadHistory(root).first { $0.id == sent.id }?.attachedImages ?? [])")

    // Clear starts a new conversation and leaves the images where they are.
    session.clearConversation()
    check("REQ-005 Clear does not delete the images of the turns", session.conversation.isEmpty && paths.allSatisfy { fm.fileExists(atPath: file($0).path) })

    // When the images cannot be saved, the request is not sent: the turn says so.
    let folder = StudioStore.attachmentsFolder(root), aside = folder.deletingLastPathComponent().appendingPathComponent("attachments-aside")
    try? fm.moveItem(at: folder, to: aside)
    fm.createFile(atPath: folder.path, contents: Data("in the way".utf8))
    let requestsBefore = editRequests().count
    session.change("This one cannot be saved", attachments: [ImageAttachment(data: blue, image: NSImage(data: blue)!)])
    _ = await idle()
    let unsaved = session.history.last
    check("REQ-005 images that cannot be saved fail the turn and nothing is sent", unsaved?.request == "This one cannot be saved" && unsaved?.status == .failed
          && unsaved?.answer.contains("could not be saved") == true && unsaved?.attachments == nil && editRequests().count == requestsBefore
          && session.pendingTurn == nil, "\(unsaved?.status.rawValue ?? "nil") \(unsaved?.answer ?? "")")
    try? fm.removeItem(at: folder)
    try? fm.moveItem(at: aside, to: folder)
    check("REQ-005 the images saved before stay where they were", paths.allSatisfy { fm.fileExists(atPath: file($0).path) })
}

/// REQ-013 and DEC-010 in a real session: requests without a selection are about the page; a context change becomes a new
/// saved scenario that the page shows, with no source file written; a refused change is corrected once; Undo returns to
/// the scenario it was made from and keeps the new one; an answer changes nothing; a code change works without a selection.
@MainActor
private func contextChecks(_ session: StudioSession, web: URL, root: URL, assistant: Assistant, text: (String) async -> String?,
                   idle: () async -> Bool) async {
    watchdog.reached("REQ-013 context changes from the one request box")
    let page = """
    <!doctype html><html><head><meta charset="utf-8"><title>Context</title></head><body>
    <ul id="items"></ul>
    <button id="book" data-testid="open-booking" onclick="document.getElementById('booking-dialog').hidden = false">Book</button>
    <div id="booking-dialog" hidden>Booking</div>
    <button id="transient-button" onclick="document.getElementById('transient-screen').hidden = false; setTimeout(() => document.getElementById('transient-screen').hidden = true, 450)">Transient screen</button>
    <div id="transient-screen" hidden>Code entry</div>
    <button id="runtime-button" onclick="throw new Error('Screen verification fixture')">Runtime error</button>
    <script>
    fetch('/api/items').then(r => r.json()).then(items => {
      document.getElementById('items').innerHTML = items.map(i => '<li>' + i.name + '</li>').join('');
    });
    </script>
    </body></html>

    """
    try? page.write(to: web.appendingPathComponent("context.html"), atomically: true, encoding: .utf8)
    // A clean tree, so that what a request writes is all that `git status` shows.
    _ = shell("git add -A && git -c user.email=t@example.com -c user.name=Test commit -qm context", in: root)
    // The saved list of screens (REQ-021) is a file of its own, written when the screens are listed or opened: not part of what a request writes.
    func status() -> String {
        shell("git status --porcelain", in: root).1.split(separator: "\n").filter { !$0.contains(".markview/studio/screens") }.joined(separator: "\n")
    }
    func items() async -> String? { await text("return Array.from(document.querySelectorAll('#items li')).map(l => l.textContent).join(',');") }
    func editRequests() -> [CLICompletion.Request] { studioAssistant.requests.filter { $0.label == "ui-studio:edit" } }
    var base = session.scenario
    base.id = "context-base"
    base.name = "Context base"
    base.route = "/context.html"
    base.steps = []
    base.overrides = []
    base.data = nil
    session.activate(base)
    _ = await idle()
    session.clearSelection()
    _ = await waitUntil(5) { true }
    let baseline = await items()
    check("REQ-013 the context page shows the baseline records", baseline == "Alpha,Beta" && session.selection == nil, baseline ?? "nil")
    let savedBefore = session.savedScenarios.count

    let screenRows: [[String: Any]] = [
        ["name": "Booking", "route": "/context.html", "selector": "#booking-dialog", "description": "Booking form",
         "instructions": "Click [data-testid=open-booking].", "source": "web/context.html: booking-dialog"],
        ["name": "Transient", "route": "/context.html", "selector": "#transient-screen", "description": "Code entry",
         "instructions": "Click #transient-button.", "source": "web/context.html: transient-screen"]]
    let previousScreenAnswer = studioAssistant.answer
    studioAssistant.answer = { request in
        if request.label == "ui-studio:screens" {
            return try CLICompletion.Result(text: "", structured: ["screens": screenRows + [screenRows[0],
                ["name": "External", "route": "https://example.com", "selector": "body", "instructions": "Navigate", "source": "guess"]],
                "notes": ""], inputTokens: 10, outputTokens: 5, costUSD: 0)
        }
        return try assistant.respond(request)
    }
    // This part checks the request box's own path; the preparation ahead has its checks below (REQ-021).
    session.setPrepareScreens(false)
    session.discoverScreens()
    _ = await idle()
    studioAssistant.answer = previousScreenAnswer
    check("screen discovery keeps distinct same-route states and rejects duplicates and external routes",
          session.screens.count == 2 && session.scenario.id == base.id && session.savedScenarios.count == savedBefore)
    let discovery = studioAssistant.requests.last { $0.label == "ui-studio:screens" }
    check("screen discovery is read-only and includes the application folder",
          discovery?.readableFolder?.standardizedFileURL == root.standardizedFileURL
          && discovery?.prompt.contains("Application folder (relative to the project):") == true,
          discovery?.prompt ?? "nil")

    var ambiguousContext = contextPlan(name: "Main page")
    ambiguousContext["needsClarification"] = true
    ambiguousContext["question"] = "Which screen?"
    ambiguousContext["options"] = ["Code entry", "Invalid QR code"]
    assistant.lock.withLock { assistant.edits = [ambiguousContext] }
    session.change("Show the main page")
    _ = await idle()
    let contextQuestion = session.history.last
    check("ambiguous screen requests ask before changing or saving the scenario",
          contextQuestion?.kind == .context && contextQuestion?.status == .clarification
          && contextQuestion?.options == ["Code entry", "Invalid QR code"] && session.scenario.id == base.id
          && session.savedScenarios.count == savedBefore)
    if let contextQuestion {
        assistant.lock.withLock { assistant.edits = [answerPlan("Code entry is the verification form.")] }
        session.change(contextQuestion.request, clarification: "Code entry", replacing: contextQuestion)
        _ = await idle()
    }
    session.clearConversation()

    // An answer without a selection changes nothing: no scenario, no file, the same page.
    assistant.lock.withLock { assistant.edits = [answerPlan("The list shows the items from /api/items.")] }
    session.change("Where do these items come from?")
    _ = await idle()
    let answer = session.history.last
    let answerPrompt = editRequests().last?.prompt ?? ""
    let afterAnswer = await items()
    check("DEC-010 an answer request changes nothing", answer?.kind == .question && answer?.status == .answered
          && answer?.answer == "The list shows the items from /api/items." && session.scenario.id == base.id
          && session.savedScenarios.count == savedBefore && status().isEmpty && afterAnswer == "Alpha,Beta",
          "\(answer?.kind.rawValue ?? "nil") \(answer?.status.rawValue ?? "nil") \(status())")
    check("DEC-010 a request without a selection is about the page, with its picture", answerPrompt.hasPrefix("No element is selected")
          && answerPrompt.contains("Page route: /context.html") && answer?.selection == "page /context.html"
          && editRequests().last?.images.first.map { FileManager.default.fileExists(atPath: $0.path) } == true, String(answerPrompt.prefix(300)))
    check("REQ-013 the prompt lists the environment for a context change", answerPrompt.contains("- items (id field id, 2 records): name:string!")
          && answerPrompt.contains("Ids: 1, 2") && answerPrompt.contains("- list-items: GET /api/items → list items")
          && answerPrompt.contains("Current scenario \"Context base\"") && !answerPrompt.contains("markview-test-token"), answerPrompt)

    // A data request without a selection is a context change, not code edits: stray edits are never written.
    assistant.lock.withLock {
        assistant.edits = [contextPlan(name: "Random numbers", data: #"{"items":[{"id":1,"name":"417"},{"id":2,"name":"92"},{"id":3,"name":"3051"}]}"#,
                                       edits: [["path": "web/context.html", "search": "<title>Context</title>", "replace": "<title>Numbers</title>"]])]
    }
    session.change("Fill it with random numbers")
    _ = await idle()
    let filled = session.history.last
    let numbers = await items()
    let made = filled?.context?.scenarioId ?? ""
    let changed = status()
    check("DEC-010 a data request without a selection makes a context change, not code edits", filled?.kind == .context
          && filled?.status == .applied && filled?.files.isEmpty == true && filled?.patch.isEmpty == true
          && ((try? String(contentsOf: web.appendingPathComponent("context.html"), encoding: .utf8)) ?? "").contains("<title>Context</title>"),
          "\(filled?.kind.rawValue ?? "nil") \(filled?.status.rawValue ?? "nil") \(filled?.answer ?? "")")
    check("REQ-013 the context change is a new saved scenario, active, with the request as description", !made.isEmpty
          && session.scenario.id == made && session.scenario.name == "Random numbers" && session.scenario.description == "Fill it with random numbers"
          && session.savedScenarios.contains { $0.id == made } && filled?.context?.previousScenarioId == base.id
          && filled?.selection == "page /context.html", "\(made) \(session.scenario.id)")
    check("REQ-013 the page shows the new scenario's records", numbers == "417,92,3051", numbers ?? "nil")
    // BUG-087: a new session for the project opens on the scenario this one ended on, with the data the person asked for.
    try? await Task.sleep(nanoseconds: 400_000_000)
    let reopened = StudioSession(root: root)
    check("BUG-087 a new session opens on the scenario the last one ended on", reopened.scenario.id == made
          && reopened.scenario.name == "Random numbers" && reopened.scenario.description == "Fill it with random numbers",
          "\(reopened.scenario.id) \(reopened.scenario.name)")
    await reopened.close()
    StudioStore.saveActiveScenarioID("deleted-scenario", root: root)
    let fallback = StudioSession(root: root)
    check("BUG-087 a scenario that no longer exists opens the built-in one", fallback.scenario.id == "builtin-populated", fallback.scenario.id)
    await fallback.close()
    StudioStore.saveActiveScenarioID(made, root: root)
    // Besides the scenario, only the turn's tracking records (REQ-012) are written; no source file.
    check("REQ-013 only the new scenario's file is written", changed.contains(".markview/studio/scenarios/")
          && changed.split(separator: "\n").allSatisfy { $0.contains(".markview/studio/scenarios/") || $0.contains("docs/features/") },
          changed)
    check("REQ-013 the context change is verified and captured", filled?.checks.allSatisfy(\.passed) == true
          && filled?.checks.map(\.name) == ["Scenario saved", "Page loaded in the new scenario", "No runtime errors", "Project files unchanged"]
          && filled?.beforeCapture != nil && filled?.afterCapture != nil && filled?.context?.lines == ["Records: items 2 → 3"],
          filled?.checks.map { "\($0.name)=\($0.passed) \($0.detail)" }.joined(separator: "; ") ?? "nil")

    // Restoration steps open a page state; the new scenario is derived from the current one, its records included.
    assistant.lock.withLock {
        assistant.edits = [contextPlan(name: "Booking dialog", steps: [["action": "click", "selector": "[data-testid=open-booking]", "text": "", "ms": 0]])]
    }
    session.change("Show me the booking dialog")
    _ = await idle()
    let dialog = session.history.last
    let opened = await text("return String(document.getElementById('booking-dialog').hidden);")
    let dialogItems = await items()
    let dialogPrompt = editRequests().last?.prompt ?? ""
    check("REQ-013 restoration steps open the dialog in the new scenario", dialog?.status == .applied && opened == "false"
          && dialog?.context?.steps == ["click [data-testid=open-booking]"] && dialogItems == "417,92,3051"
          && dialog?.checks.contains { $0.name == "Restoration steps replayed" && $0.passed } == true,
          "\(opened ?? "nil") \(dialogItems ?? "nil") \(dialog?.checks.map { "\($0.name)=\($0.passed) \($0.detail)" } ?? [])")
    check("REQ-013 the next request remembers the context change", dialogPrompt.contains("(context change · page /context.html)")
          && dialogPrompt.contains("New scenario: Random numbers (made from Context base)"), String(dialogPrompt.suffix(1200)))

    let appOriginForCheck = URL(string: "http://localhost:1234/")!
    check("destination checks reject another origin and respect an explicitly requested query",
          !StudioSession.reached(expectedPath: "/account", url: URL(string: "https://other.example/account"), appURL: appOriginForCheck)
          && !StudioSession.reached(expectedPath: "/account?view=1", url: URL(string: "http://localhost:1234/account?view=2"), appURL: appOriginForCheck)
          && StudioSession.reached(expectedPath: "/account", url: URL(string: "http://localhost:1234/account?view=2"), appURL: appOriginForCheck))
    // A page request must reach its destination, not merely execute its clicks. Retry from the original scenario with
    // the observed result, and do not save a candidate that failed both attempts.
    let previousDestinationScenario = session.scenario
    let beforeDestination = session.scenario.id, beforeDestinationCount = session.savedScenarios.count
    let beforeDestinationRequests = editRequests().count
    assistant.lock.withLock {
        assistant.edits = [contextPlan(name: "Wrong page", expectedPath: "/not-reached"),
                           contextPlan(name: "Reached page", steps: [["action": "click", "selector": "[data-testid=open-booking]", "text": "", "ms": 0]],
                                       expectedPath: "/context.html", expectedSelector: "#booking-dialog")]
    }
    session.change("Open the booking dialog on the context page")
    _ = await idle()
    let destination = session.history.last
    let destinationRetry = editRequests().last?.prompt ?? ""
    check("a missed destination is retried using the observed path", editRequests().count == beforeDestinationRequests + 2
          && destinationRetry.contains("Expected page /not-reached") && destinationRetry.contains("/context.html"), destinationRetry.suffix(600).description)
    check("only the verified scenario is saved", destination?.status == .applied && session.scenario.name == "Reached page"
          && session.savedScenarios.count == beforeDestinationCount + 1 && !session.savedScenarios.contains { $0.name == "Wrong page" }
          && destination?.checks.contains { $0.name == "Requested page reached" && $0.passed } == true,
          "\(destination?.status.rawValue ?? "nil") \(session.scenario.name)")
    let reachedScenario = session.scenario.id, reachedCount = session.savedScenarios.count
    assistant.lock.withLock {
        assistant.edits = [contextPlan(name: "Unreachable", expectedPath: "/context.html", expectedSelector: "#missing"),
                           contextPlan(name: "Still unreachable", expectedPath: "/context.html", expectedSelector: "#missing")]
    }
    session.change("Open the missing page")
    _ = await idle()
    let missed = session.history.last
    check("a destination missed twice is reported as failed and the original scenario is restored", missed?.status == .failed
          && missed?.answer.contains("not reached") == true && missed?.answer.contains("#missing") == true && session.scenario.id == reachedScenario
          && session.savedScenarios.count == reachedCount && session.webView.url?.path == "/context.html",
          "\(missed?.status.rawValue ?? "nil") \(missed?.answer ?? "") \(session.webView.url?.path ?? "nil")")
    check("the failed trial did not replace the original scenario", beforeDestination != reachedScenario)
    // A selected screen remains the destination even if the assistant substitutes the current page's generic selector.
    let transientScreen = session.screens[1]
    assistant.lock.withLock {
        assistant.edits = [contextPlan(name: "Transient", steps: [["action": "click", "selector": "#transient-button"]],
                                       expectedPath: "/context.html", expectedSelector: "body"),
                           contextPlan(name: "Transient retry", steps: [["action": "click", "selector": "#transient-button"]],
                                       expectedPath: "/context.html", expectedSelector: "body")]
    }
    session.openScreen(transientScreen)
    _ = await idle()
    check("a fleeting screen cannot pass and a selected screen's selector cannot be weakened",
          session.history.last?.status == .failed && session.history.last?.answer.contains("#transient-screen") == true
          && session.scenario.id == reachedScenario && session.savedScenarios.count == reachedCount,
          session.history.last?.answer ?? "nil")
    session.activate(base)
    _ = await idle()
    assistant.lock.withLock {
        assistant.edits = [contextPlan(name: "Selected booking", steps: [["action": "click", "selector": "[data-testid=open-booking]"]])]
    }
    session.openScreen(session.screens[0])
    _ = await idle()
    check("opening a selected screen creates a scenario with enforced destination checks",
          session.history.last?.status == .applied && session.scenario.expectedSelector == "#booking-dialog"
          && session.scenario.expectedPath == "/context.html",
          "\(session.history.last?.status.rawValue ?? "nil"): \(session.history.last?.answer ?? "")")
    session.activate(session.savedScenarios.first { $0.id == reachedScenario } ?? previousDestinationScenario)
    _ = await idle()
    assistant.lock.withLock {
        assistant.edits = [contextPlan(name: "Unreachable answer", expectedPath: "/missing"), answerPlan("I could not open it.")]
    }
    session.change("Open another missing page")
    _ = await idle()
    let explainedMiss = session.history.last
    check("an explanation after a failed trial does not turn it into a successful answer", explainedMiss?.status == .failed
          && explainedMiss?.answer.contains("not reached") == true && explainedMiss?.answer.contains("I could not open it") == true
          && session.scenario.id == reachedScenario, explainedMiss?.answer ?? "nil")
    let beforeCombinedRetry = editRequests().count
    assistant.lock.withLock {
        assistant.edits = [contextPlan(name: "Invalid data", data: #"{"unknown":[{"id":1}]}"#),
                           contextPlan(name: "Wrong destination", expectedPath: "/missing"),
                           contextPlan(name: "Corrected destination", expectedPath: "/context.html", expectedSelector: "body")]
    }
    session.change("Open the context page")
    _ = await idle()
    check("a validation correction does not consume the destination correction", editRequests().count == beforeCombinedRetry + 3
          && session.history.last?.status == .applied && session.scenario.name == "Corrected destination",
          "\(session.history.last?.status.rawValue ?? "nil") \(session.scenario.name)")
    // DEC-015: a scenario naming a request that no rule serves gets the rule prepared, once, instead of being refused.
    assistant.lock.withLock {
        assistant.proposal = ["rules": [["id": "passport", "method": "GET", "path": "/api/passport", "operation": "respond",
                                         "responseStatus": 200, "responseBody": #"{"holder":"Ada"}"#,
                                         "evidence": [["kind": "observation", "detail": "Named by the scenario"]]]],
                              "assumptions": []]
        assistant.edits = [contextPlan(name: "Passport unavailable",
                                       overrides: [["ruleId": "", "method": "GET", "path": "/api/passport", "status": 503, "body": #"{"message":"down"}"#,
                                                    "empty": false, "hang": false, "delayMs": 0]])]
    }
    let preparedBefore = studioAssistant.requests.filter { $0.label == "ui-studio:prepare" }.count
    session.change("Make the passport service fail")
    _ = await idle()
    let named = session.history.last
    check("DEC-015 a scenario naming a request no rule serves has the rule prepared, not refused", named?.status == .applied
          && session.spec.rules.contains { $0.id == "passport" && $0.path == "/api/passport" } && session.scenario.name == "Passport unavailable"
          && session.scenario.overrides.contains { $0.path == "/api/passport" && $0.status == 503 }
          && studioAssistant.requests.filter { $0.label == "ui-studio:prepare" }.count == preparedBefore + 1,
          "\(named?.status.rawValue ?? "nil") \(named?.answer ?? "")")
    assistant.lock.withLock {
        assistant.proposal = [:]
        assistant.edits = [contextPlan(name: "Ghost unavailable",
                                       overrides: [["ruleId": "", "method": "GET", "path": "/api/ghost", "status": 503, "body": #"{"message":"down"}"#,
                                                    "empty": false, "hang": false, "delayMs": 0]]),
                           contextPlan(name: "Ghost unavailable again",
                                       overrides: [["ruleId": "", "method": "GET", "path": "/api/ghost", "status": 503, "body": #"{"message":"down"}"#,
                                                    "empty": false, "hang": false, "delayMs": 0]])]
    }
    session.change("Make the ghost service fail")
    _ = await idle()
    let refusedNamed = session.history.last
    check("DEC-015 when the rule cannot be prepared the scenario is refused as before", refusedNamed?.status == .failed
          && refusedNamed?.answer.contains("no rule serves") == true && session.scenario.name == "Passport unavailable",
          "\(refusedNamed?.status.rawValue ?? "nil") \(refusedNamed?.answer ?? "")")
    assistant.lock.withLock {
        assistant.edits = [contextPlan(name: "Runtime failure", steps: [["action": "click", "selector": "#runtime-button"]])]
    }
    session.change("Trigger the runtime error")
    _ = await idle()
    check("a saved scenario with a failed runtime check is not reported as applied",
          session.history.last?.status == .failed
          && session.history.last?.checks.contains { $0.name == "No runtime errors" && !$0.passed } == true,
          session.history.last?.answer ?? "nil")
    session.activate(previousDestinationScenario)
    _ = await idle()

    // A refused change is sent back once with its problems; refused twice, nothing changes.
    let current = session.scenario.id, saved = session.savedScenarios.count, sent = editRequests().count
    assistant.lock.withLock {
        assistant.edits = [contextPlan(name: "Users", data: #"{"users":[{"id":1,"name":"Ann"}]}"#),
                           contextPlan(name: "Users", data: #"{"items":[{"id":"x"}]}"#)]
    }
    session.change("Add some users")
    _ = await idle()
    let refused = session.history.last
    let retry = editRequests().last?.prompt ?? ""
    check("REQ-013 an invalid context change is retried once with its problems", editRequests().count == sent + 2
          && retry.contains("Your previous context change was not saved") && retry.contains("unknown entity users"), String(retry.suffix(600)))
    check("REQ-013 a context change refused twice changes nothing", refused?.kind == .context && refused?.status == .failed
          && refused?.answer.contains("was refused") == true && session.scenario.id == current && session.savedScenarios.count == saved,
          refused?.answer ?? "nil")

    // A refused change corrected on the retry is applied; added records join the current ones.
    assistant.lock.withLock {
        assistant.edits = [contextPlan(name: "One more", addData: #"{"items":[{"id":1,"name":"Again"}]}"#),
                           contextPlan(name: "One more", addData: #"{"items":[{"id":9,"name":"Nine"}]}"#)]
    }
    session.change("Add one more item")
    _ = await idle()
    let corrected = session.history.last
    let more = await items()
    check("REQ-013 a corrected context change is applied, and added records join the current ones", corrected?.status == .applied
          && more == "417,92,3051,Nine" && corrected?.context?.previousScenarioName == "Booking dialog", "\(more ?? "nil") \(corrected?.answer ?? "")")

    // Undo returns to the scenario the change was made from; the new scenario stays saved.
    if let filled {
        session.undo(filled.id)
        _ = await idle()
        let back = await items()
        check("REQ-013 Undo of a context change returns to the previous scenario", session.scenario.id == base.id && back == "Alpha,Beta"
              && session.history.first { $0.id == filled.id }?.status == .undone, "\(session.scenario.id) \(back ?? "nil")")
        check("REQ-013 Undo keeps the new scenario saved", session.savedScenarios.contains { $0.id == made }
              && FileManager.default.fileExists(atPath: StudioStore.scenariosFolder(root).appendingPathComponent(made + ".json").path)
              && (session.notice ?? "").contains("stays saved"), session.notice ?? "")
    }

    // A code change works without a selection too: the prompt has the page, the edit is written and verified.
    assistant.lock.withLock {
        assistant.edits = [edit("page", "<title>Context</title>", "<title>Context page</title>", path: "web/context.html")]
    }
    session.change("Rename the page title")
    _ = await idle()
    let code = session.history.last
    let codePrompt = editRequests().last?.prompt ?? ""
    check("DEC-010 a code change without a selection edits the source", code?.kind == .edit && code?.status == .applied
          && code?.files.map(\.path) == ["web/context.html"] && code?.selection == "page /context.html"
          && codePrompt.hasPrefix("No element is selected") && !codePrompt.contains("Selected element"), "\(code?.status.rawValue ?? "nil") \(code?.answer ?? "")")
    if let code {
        session.undo(code.id)
        _ = await idle()
    }
}

/// REQ-012 for the context turns that `contextChecks` made: an applied context change is a requirement of the
/// conversation's feature with the scenario it made, its Undo marks it rejected, and an answer or a refused change is not
/// recorded. Applied context changes can be exported, and nothing carries the test token.
@MainActor
private func contextTrackingChecks(_ session: StudioSession, store: FeatureStore) {
    func turn(_ request: String) -> StudioOperation? { session.history.last { $0.request == request } }
    func object(_ tracking: StudioOperation.Tracking?) -> FeatureStore.Written? {
        tracking.flatMap { tracking in store.objects.first { $0.slug == tracking.feature && $0.id == tracking.id } }
    }
    let filled = turn("Fill it with random numbers"), dialog = turn("Show me the booking dialog")
    let filledRecord = object(filled?.tracking), dialogRecord = object(dialog?.tracking)
    check("REQ-012 an applied context change is a requirement of the conversation's feature", dialog?.tracking?.isRecorded == true
          && dialog?.tracking?.isBug == false && dialog?.tracking?.feature == filled?.tracking?.feature && dialog?.changeKind == nil
          && dialogRecord?.title == "Scenario: Show me the booking dialog" && dialogRecord?.front.string("status") == "implemented"
          && dialogRecord?.body.contains("- New scenario: Booking dialog, made from Random numbers") == true
          && dialogRecord?.body.contains("- Steps: click [data-testid=open-booking]") == true
          && dialogRecord?.front.strings("sources").isEmpty == false, dialogRecord?.body ?? "\(dialog?.tracking.map { "\($0.id) \($0.feature)" } ?? "nil")")
    check("REQ-012 Undo of a context change marks its requirement rejected with a note", filled?.status == .undone
          && filledRecord?.front.string("status") == "rejected" && filledRecord?.body.contains("- Records: items 2 → 3") == true
          && filledRecord?.body.contains("## Reverted\n\nUndo in MarkView UI Studio returned to the scenario") == true,
          "\(filledRecord?.front.string("status") ?? "nil")\n\(filledRecord?.body ?? "")")
    check("REQ-012 an answer and a refused context change are not recorded",
          turn("Where do these items come from?")?.tracking == nil && turn("Add some users")?.tracking == nil)
    check("REQ-012 applied context changes can be exported with the code changes",
          session.exportableOperations.contains { $0.id == dialog?.id } && !session.exportableOperations.contains { $0.id == filled?.id })
    let records = store.objects.map { $0.title + "\n" + $0.front.join(body: $0.body) }
    check("REQ-012 no record carries the test token", records.allSatisfy { !$0.contains("markview-test-token") })
}

/// REQ-012 in a real session: the applied changes of a conversation are one feature with a requirement each and a repair
/// is a fixed bug linked to it, with the pictures; Switch moves a record and Undo marks it reverted, without deleting
/// anything; Clear starts the next feature; and the fake secret reaches no record.
@MainActor
private func trackingChecks(_ session: StudioSession, store: FeatureStore, assistant: Assistant, root: URL, idle: () async -> Bool) async {
    watchdog.reached("REQ-012 every change is tracked as a requirement or a bug")
    let fm = FileManager.default
    let css = root.appendingPathComponent("web/track.css")
    // Rules apart from each other, so that undoing one change never overlaps the next.
    let filler = (1...4).map { "/* spacer \($0) */" }.joined(separator: "\n")
    try? [".a { color: red; }", ".b { color: green; }", ".c { color: blue; }", ".d { color: gray; }"].map { $0 + "\n" + filler }
        .joined(separator: "\n").appending("\n").write(to: css, atomically: true, encoding: .utf8)
    let fake = "sk-" + "mvfake" + "Q7x9K2p4L8z3W6r1"
    func plan(_ search: String, _ replace: String, kind: String = "change", reason: String = "A new look", summary: String = "Restyled a rule") -> [String: Any] {
        ["scope": "theme", "scopeNote": "", "needsClarification": false, "question": "", "options": [], "summary": summary,
         "edits": [["path": "web/track.css", "search": search, "replace": replace]], "changeKind": kind, "changeReason": reason]
    }
    func change(_ request: String, _ plan: [String: Any]) async -> StudioOperation? {
        assistant.lock.withLock { assistant.edits = [plan] }
        session.change(request)
        _ = await idle()
        return session.history.last { $0.request == request }
    }
    func operation(_ id: String?) -> StudioOperation? { session.history.first { $0.id == id } }
    func requirements(_ slug: String) -> [FeatureStore.Written] { store.objects.filter { $0.slug == slug && $0.kind == .requirement } }
    func object(_ slug: String, _ id: String?) -> FeatureStore.Written? { store.objects.first { $0.slug == slug && $0.id == id } }
    func bugFile(_ id: String?) -> String {
        guard let id, !id.isEmpty else { return "" }
        return store.bugFiles.first { $0.lastPathComponent.hasPrefix(id + "-") }.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    session.clearConversation()
    let featuresBefore = Set(store.overviews.keys)
    let first = await change("Make the first rule darker", plan(".a { color: red; }", ".a { color: darkred; }"))
    let feature = first?.tracking?.feature ?? ""
    let overview = store.overviews[feature]
    check("REQ-012 the first change of a conversation creates a feature titled from its request",
          first?.status == .applied && !feature.isEmpty && !featuresBefore.contains(feature) && session.conversationFeature == feature
          && overview?.front.string("title") == "UI Studio: Make the first rule darker",
          "\(first?.status.rawValue ?? "nil") \(feature) \(session.notice ?? "")")
    check("REQ-012 the feature is a UI Studio intake being implemented", overview?.front.string("intake") == "ui-studio"
          && overview?.front.string("status") == "implementing" && overview?.body.contains("## UI Studio conversation") == true)
    let featureMoves = store.testTransitions.filter { $0.kind == .feature && $0.issue == feature && $0.phase == .applied }.map(\.to)
    check("lifecycle: the feature reaches implementing through the lifecycle: a specification stage, then the hand-off as start evidence",
          featureMoves.contains("draft") && featureMoves.contains("implementing"), "\(featureMoves)")
    let req1 = object(feature, first?.tracking?.id)
    check("REQ-012 a change is an implemented requirement with its request, element, scope, files, checks and patch",
          first?.tracking?.id == "REQ-001" && req1?.front.string("status") == "implemented"
          && ["- [x] Application rebuilt and reloaded", "- Request: Make the first rule darker", "- Element: `button.cta",
              "- Scope: Shared theme", "- Files: `web/track.css`", "```diff", "+.a { color: darkred; }"].allSatisfy { req1?.body.contains($0) == true },
          req1?.body ?? "nil")
    let sources = req1?.front.strings("sources") ?? []
    check("REQ-012 the before and after captures are the requirement's sources", sources.count == 2
          && sources.allSatisfy { id in store.objects.contains { $0.slug == feature && $0.kind == .source && $0.id == id && !$0.front.string("file").isEmpty } }
          && first?.tracking?.pictures.count == 2 && first?.tracking?.pictures.allSatisfy { fm.fileExists(atPath: root.appendingPathComponent($0).path) } == true,
          "\(sources) \(first?.tracking?.pictures ?? [])")

    let second = await change("Make the second rule lighter", plan(".b { color: green; }", ".b { color: lightgreen; }"))
    check("REQ-012 two changes make one feature with two requirements", second?.tracking?.feature == feature && second?.tracking?.id == "REQ-002"
          && requirements(feature).count == 2 && Set(store.overviews.keys).subtracting(featuresBefore) == [feature],
          "\(second?.tracking.map { "\($0.id) \($0.feature)" } ?? "nil") \(requirements(feature).count)")

    let third = await change("Fix the third rule; the debug key \(fake) shows over the price",
                             plan(".c { color: blue; }", ".c { color: blue; } /* api_key=\(fake) */", kind: "repair",
                                  reason: "The debug key \(fake) covered the price", summary: "Hid the key \(fake)"))
    let bugID = third?.tracking?.id
    let bug = bugFile(bugID)
    check("REQ-012 a repair is a fixed bug linked to the feature, not a requirement", third?.tracking?.isBug == true && third?.changeKind == .repair
          && bug.contains("status: fixed") && bug.contains("feature: \(feature)") && requirements(feature).count == 2, bug)
    let link = bug.range(of: #"\(\.\./[^)]+\.png\)"#, options: .regularExpression).map { String(bug[$0].dropFirst().dropLast()) }
    let linked = link.flatMap { store.bugsFolder?.appendingPathComponent($0).standardizedFileURL.path }
    check("REQ-012 the bug has steps, expected and actual from the request, and its pictures",
          ["## Steps to reproduce", "## Expected\n\nFix the third rule", "## Actual\n\nThe debug key", "![Before"].allSatisfy { bug.contains($0) }
          && linked.map { fm.fileExists(atPath: $0) } == true, "\(linked ?? "no picture link")\n\(bug)")

    session.switchTracking(third?.id ?? "")
    _ = await idle()
    let switched = operation(third?.id)
    let closedBug = bugFile(bugID)
    check("REQ-012 Switch moves a bug to a requirement and closes the bug with a note", switched?.tracking?.id == "REQ-003"
          && switched?.tracking?.feature == feature && switched?.changeKind == .change && closedBug.contains("status: closed")
          && closedBug.contains("Recorded as REQ-003 of \(feature) instead")
          && object(feature, "REQ-003")?.front.strings("sources") == third?.tracking?.sources
          && object(feature, "REQ-003")?.body.contains("Moved from \(bugID ?? "-")") == true,
          "\(switched?.tracking?.id ?? "nil") \(session.notice ?? "")\n\(closedBug)")
    session.switchTracking(second?.id ?? "")
    _ = await idle()
    let moved = operation(second?.id)
    let req2 = object(feature, "REQ-002")
    let movedBug = bugFile(moved?.tracking?.id)
    check("REQ-012 Switch moves a requirement to a bug and marks the requirement superseded", moved?.tracking?.isBug == true
          && req2?.front.string("status") == "superseded" && req2?.body.contains("Recorded as \(moved?.tracking?.id ?? "-") instead") == true
          && movedBug.contains("status: fixed") && movedBug.contains("Moved from REQ-002"), "\(moved?.tracking?.id ?? "nil")\n\(req2?.body ?? "")")
    let saved = await waitUntil(5) { StudioStore.loadHistory(root).first { $0.id == second?.id }?.tracking == moved?.tracking }
    check("REQ-012 the record ids are saved with the operation", saved && moved?.tracking != nil)

    session.undo(first?.id ?? "")
    _ = await idle()
    let req1After = object(feature, "REQ-001")
    check("REQ-012 Undo marks the requirement rejected with a note, and nothing is deleted",
          operation(first?.id)?.status == .undone && req1After?.front.string("status") == "rejected"
          && req1After?.body.contains("## Reverted") == true && requirements(feature).count == 3,
          "\(operation(first?.id)?.status.rawValue ?? "nil") \(req1After?.front.string("status") ?? "nil")")
    session.undo(second?.id ?? "")
    _ = await idle()
    let revertedBug = bugFile(moved?.tracking?.id)
    check("REQ-012 Undo marks the bug closed with a note, and nothing is deleted", operation(second?.id)?.status == .undone
          && revertedBug.contains("status: closed") && revertedBug.contains("## Reverted") && store.bugFiles.count == 2, revertedBug)

    session.clearConversation()
    check("REQ-012 Clear leaves the next change without a feature", session.conversationFeature == nil)
    let next = await change("Make the fourth rule bolder", plan(".d { color: gray; }", ".d { color: gray; font-weight: bold; }"))
    let nextFeature = next?.tracking?.feature ?? ""
    check("REQ-012 Clear followed by a change makes a new feature", !nextFeature.isEmpty && nextFeature != feature
          && next?.tracking?.id == "REQ-001" && store.overviews[nextFeature]?.front.string("title") == "UI Studio: Make the fourth rule bolder",
          "\(nextFeature) \(next?.tracking?.id ?? "nil")")

    let records = store.overviews.map { $0.key + "\n" + $0.value.front.join(body: $0.value.body) }
        + store.objects.map { $0.title + "\n" + $0.front.join(body: $0.body) }
        + store.bugFiles.map { $0.lastPathComponent + "\n" + ((try? String(contentsOf: $0, encoding: .utf8)) ?? "") }
    check("REQ-012 the fake secret appears in no record", !records.isEmpty && records.allSatisfy { !$0.contains("mvfake") },
          records.first { $0.contains("mvfake") }.map { String($0.prefix(600)) } ?? "")
}

/// REQ-008 in a real session: the scenario's browser settings reach the page and its uses are listed; kept cookies
/// (httpOnly included) and localStorage survive Reset, the kept localStorage is written once per generation, and
/// confidential entries are not kept.
@MainActor
private func browserChecks(_ session: StudioSession, web: URL, root: URL, text: (String) async -> String?, idle: () async -> Bool,
                   clickElement: (String) async -> Void) async {
    watchdog.reached("REQ-008 browser settings in a session")
    let selector = #selector(WKUIDelegate.webView(_:requestMediaCapturePermissionFor:initiatedByFrame:type:decisionHandler:))
    check("REQ-008 the session answers WebKit's camera and microphone requests (with a denial)", session.responds(to: selector))
    try? keepHTML.write(to: web.appendingPathComponent("keep.html"), atomically: true, encoding: .utf8)
    var keepScenario = session.scenario
    keepScenario.id = "keep"
    keepScenario.name = "Keep"
    keepScenario.route = "/keep.html"
    keepScenario.steps = []
    session.activate(keepScenario)
    _ = await idle()
    let chicago = StudioBrowserProfile.Place(latitude: 41.8781, longitude: -87.6298, accuracy: 30, label: "Chicago")
    session.setBrowserProfile(StudioBrowserProfile(location: .place(chicago), clipboardText: "SAVE20"))
    _ = await idle()
    let located = await text("""
        const p = await new Promise((resolve, reject) => navigator.geolocation.getCurrentPosition(resolve, reject));
        await navigator.clipboard.writeText('private text');
        return p.coords.latitude + ',' + p.coords.longitude + ' ' + await navigator.clipboard.readText();
        """)
    check("REQ-008 the scenario's place and clipboard reach the page", located == "41.8781,-87.6298 private text", located ?? "nil")
    _ = await waitUntil(5) { session.dependencies.contains { $0.id == "browser:clipboard" } }
    check("REQ-008 the page's uses are listed as browser dependencies of the session",
          session.dependencies.contains { $0.id == "browser:geolocation" && $0.mode == .simulated && $0.note.contains("Chicago") }
          && session.dependencies.contains { $0.id == "browser:clipboard" }, session.dependencies.map(\.id).joined(separator: ", "))
    check("REQ-008 a clipboard write is shown in Studio without its contents",
          session.events.contains { $0.kind == .browser && $0.detail == "clipboard: write (12 chars)" }
          && !session.events.contains { $0.detail.contains("private text") })
    check("REQ-008 the browser settings stay with the scenario", session.scenario.browser?.location == .place(chicago))

    // The consent banner comes back after every restore until its answer is kept.
    watchdog.reached("REQ-008 kept cookies and storage survive Reset")
    let bannerShown = await text("return String(document.querySelector('.consent') !== null);")
    await clickElement(".accept")
    try? await Task.sleep(nanoseconds: 300_000_000)
    let host = session.appURL?.host ?? "127.0.0.1"
    let store = session.webView.configuration.websiteDataStore.httpCookieStore
    if let serverCookie = HTTPCookie(properties: [.name: "prefs", .value: "compact", .domain: host, .path: "/",
                                                  .expires: Date().addingTimeInterval(86_400), HTTPCookiePropertyKey("HttpOnly"): "TRUE"]) {
        await store.setCookie(serverCookie)
    }
    session.keptData.keepBrowserData()
    _ = await idle()
    let kept = session.spec.keptBrowserData
    check("REQ-008 the page's cookies, httpOnly ones too, and its localStorage are kept",
          kept?.cookies.map(\.name).sorted() == ["cookie_consent", "prefs"] && kept?.cookies.first { $0.name == "prefs" }?.httpOnly == true
          && kept?.localStorage.map(\.key) == ["consent"], "\(kept?.cookies.map(\.name) ?? []) \(kept?.localStorage.map(\.key) ?? [])")
    check("REQ-008 confidential entries are not kept and are listed",
          session.keptData.keptSkipped.contains { $0.hasPrefix("cookie session_id ") } && session.keptData.keptSkipped.contains { $0.hasPrefix("localStorage auth-token ") },
          session.keptData.keptSkipped.joined(separator: " | "))
    func environmentFile() -> String { (try? String(contentsOf: StudioStore.environmentURL(root), encoding: .utf8)) ?? "" }
    _ = await waitUntil(3) { environmentFile().contains("cookie_consent") }
    let file = environmentFile()
    check("REQ-008 the kept data is in environment.json, without the confidential values",
          file.contains("cookie_consent") && file.contains("\"consent\"") && !file.contains(keepSessionID) && !file.contains("eyJhbGciOiJIUzI1NiJ9"))
    session.reset()
    _ = await idle()
    // Cookie names and one comparison only: test output never holds cookie values.
    let afterReset = await text("""
        const names = document.cookie.split('; ').map(c => c.split('=')[0]).filter(Boolean).sort().join(',');
        return [String(document.querySelector('.consent') === null), String(window.consentAtStart),
                String(document.cookie.split('; ').includes('cookie_consent=accepted')), names].join(' ');
        """)
    check("REQ-008 the banner shown while nothing was kept is gone after Reset: the kept answer is there before the page's scripts",
          bannerShown == "true" && afterReset == "true yes true cookie_consent", afterReset ?? "nil")
    let restored = await store.allCookies()
    check("REQ-008 a kept httpOnly cookie is set again", restored.contains { $0.name == "prefs" && $0.isHTTPOnly && $0.value == "compact" },
          restored.map(\.name).joined(separator: ","))

    // Once per generation: a reload of the same generation keeps what the application changed; Reset writes it again.
    watchdog.reached("REQ-008 kept localStorage is written once per generation")
    _ = await text("localStorage.setItem('consent', 'later'); return 'ok';")
    session.reload()
    _ = await idle()
    let reloaded = await text("return String(window.consentAtStart);")
    session.reset()
    _ = await idle()
    let again = await text("return String(window.consentAtStart);")
    check("REQ-008 a reload in the same generation keeps what the application changed; Reset writes the kept entry again",
          reloaded == "later" && again == "yes", "\(reloaded ?? "nil") \(again ?? "nil")")

    // A scenario switch keeps them too; forgetting brings the question back.
    var other = session.scenario
    other.id = "keep-other"
    other.name = "Keep other"
    session.activate(other)
    _ = await idle()
    let switched = await text("return String(document.querySelector('.consent') === null);")
    check("REQ-008 kept data survives a scenario switch", switched == "true", switched ?? "nil")
    session.keptData.forgetKeptStorage("consent")
    session.reset()
    _ = await idle()
    let forgotten = await text("return String(document.querySelector('.consent') !== null);")
    check("REQ-008 a forgotten entry is no longer set again", switched == "true" && forgotten == "true"
          && session.spec.keptBrowserData?.localStorage.isEmpty != false
          && session.spec.keptBrowserData?.cookies.isEmpty == false, forgotten ?? "nil")
    session.keptData.forgetKeptBrowserData()
    let removed = await waitUntil(3) { !environmentFile().contains("cookie_consent") }
    check("REQ-008 forgetting everything removes the kept data", session.spec.keptBrowserData == nil && removed
          && StudioStore.loadEnvironment(root)?.keptBrowserData == nil)
}

/// BUG-103 in a real session: a page that loads Stripe.js opens, the SDK is listed as a simulated dependency (not an unsupported
/// one, so the session is not degraded), nothing is reported as a failure, and the scenario decides whether the card is declined.
@MainActor
private func standInChecks(_ session: StudioSession, web: URL, text: (String) async -> String?, idle: () async -> Bool) async {
    watchdog.reached("BUG-103 stand-ins in a session")
    try? sdkHTML.write(to: web.appendingPathComponent("sdk.html"), atomically: true, encoding: .utf8)
    var pay = session.scenario
    pay.id = "sdk"
    pay.name = "SDK"
    pay.kind = .populated
    pay.route = "/sdk.html"
    pay.steps = []
    session.activate(pay)
    _ = await idle()
    _ = await waitUntil(5) { session.dependencies.contains { $0.id == "sdk:stripe" } }
    let paid = await text("""
        const stripe = await window.stripeReady;
        const elements = stripe.elements({ clientSecret: 'pi_41_secret_x' });
        elements.create('payment').mount('#pay');
        const r = await stripe.confirmPayment({ elements, redirect: 'if_required', confirmParams: { return_url: location.origin + '/done' } });
        return (r.paymentIntent ? r.paymentIntent.status : r.error.code) + ' ' + (document.querySelector('[data-markview-standin]') ? 'shown' : 'missing');
        """)
    check("BUG-103 a page that loads Stripe.js opens in a session and its payment succeeds", paid == "succeeded shown", paid ?? "nil")
    check("BUG-103 the SDK is a simulated dependency, never an unsupported one",
          session.dependencies.contains { $0.id == "sdk:stripe" && $0.mode == .simulated && $0.note.contains("no card is charged") }
          && !session.dependencies.contains { $0.mode == .unsupported && $0.id.contains("stripe") },
          session.dependencies.map { "\($0.id)=\($0.mode.rawValue)" }.joined(separator: ", "))
    check("BUG-103 no blocked script and no error is logged for it, so Fix data has nothing to be asked about",
          !session.events.contains { ($0.kind == .blocked || $0.kind == .runtimeError) && $0.detail.contains("Stripe") }
          && session.events.contains { $0.kind == .standIn && $0.detail.hasPrefix("stripe:") },
          session.events.map { "\($0.kind.rawValue): \($0.detail.prefix(80))" }.joined(separator: " | "))

    var failing = pay
    failing.id = "sdk-error"
    failing.name = "SDK error"
    failing.kind = .error
    session.activate(failing)
    _ = await idle()
    let declined = await text("""
        const stripe = await window.stripeReady;
        const elements = stripe.elements({ clientSecret: 'pi_42_secret_x' });
        elements.create('payment').mount('#pay');
        const r = await stripe.confirmPayment({ elements, redirect: 'if_required', confirmParams: { return_url: location.origin + '/done' } });
        return r.paymentIntent ? r.paymentIntent.status : r.error.code;
        """)
    check("BUG-103 an error scenario declines the card", declined == "card_declined", declined ?? "nil")
}

/// The loader of @stripe/stripe-js as it is written there, on a page of the project's own folder.
private let sdkHTML = """
<!doctype html><html><head><meta charset="utf-8"><title>Pay</title></head><body><div id="pay"></div>
<script>
window.stripeReady = new Promise(function (resolve, reject) {
  var s = document.createElement('script'); s.src = 'https://js.stripe.com/v3';
  s.addEventListener('load', function () { window.Stripe ? resolve(window.Stripe('pk_test_markview')) : reject(new Error('Stripe.js not available')); });
  s.addEventListener('error', function () { reject(new Error('Failed to load Stripe.js')); });
  document.head.appendChild(s);
});
</script></body></html>
"""

private let keepSessionID = "4f9a1c2e8b7d6a5f3e2d1c0b9a8f7e6d"
/// REQ-008: a consent banner shown until the answer is stored; accepting also stores a session cookie and a token, which
/// must not be kept.
private let keepHTML = """
<!doctype html><html><head><meta charset="utf-8"><title>Keep</title></head><body>
<p class="content">Content</p>
<script>
window.consentAtStart = localStorage.getItem('consent');
if (!localStorage.getItem('consent')) {
  const banner = document.createElement('section');
  banner.className = 'consent';
  banner.innerHTML = '<button class="accept">Accept all</button>';
  document.body.insertBefore(banner, document.body.firstChild);
  banner.querySelector('.accept').addEventListener('click', () => {
    localStorage.setItem('consent', 'yes');
    localStorage.setItem('auth-token', 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ0ZXN0In0.c2lnbmF0dXJlLXZhbHVlLWhlcmU');
    document.cookie = 'cookie_consent=accepted; path=/; max-age=31536000';
    document.cookie = 'session_id=\(keepSessionID); path=/';
    banner.remove();
  });
}
</script></body></html>
"""

@MainActor
private func finish(_ session: StudioSession, port: Int? = nil) async {
        // Closing stops the server the session started (AC-18).
        await session.close()
        if let port {
            let answering = await WebAppPreview.firstAnswering([port], timeout: 1)
            check("AC-18 closing the session stops the server it started", answering == nil && session.state == .stopped)
        }
        targetChecks()
}

/// A fresh checkout installs its local dependency before the actual development script starts.
@MainActor
private func dependencyInstallChecks() async {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("studio-install-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root.appendingPathComponent("dep"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let port = freePort()
    let package = """
    {"name":"studio-install-test","version":"1.0.0","scripts":{"dev":"node server.js"},"dependencies":{"local-dep":"file:dep"}}
    """
    try? package.write(to: root.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
    try? "{\"name\":\"local-dep\",\"version\":\"1.0.0\"}".write(to: root.appendingPathComponent("dep/package.json"), atomically: true, encoding: .utf8)
    try? "require('http').createServer((q,s)=>s.end('installed')).listen(\(port), '127.0.0.1')".write(to: root.appendingPathComponent("server.js"), atomically: true, encoding: .utf8)
    let session = StudioSession(root: root)
    session.start(WebAppTarget(folder: root, label: "fresh", command: "npm run dev", ports: [port]))
    let finished = await waitUntil(90) { session.state == .ready || session.state == .failed }
    check("fresh Node project installs dependencies and opens", finished && session.state == .ready
          && fm.fileExists(atPath: root.appendingPathComponent("node_modules/local-dep/package.json").path),
          "\(session.stateDetail) \(session.serverLog.suffix(400))")
    await session.close()
}

// MARK: - Application map (REQ-014)

/// The map fixture's page: the application's own session at once, the catalog's categories a moment later (while their
/// group is being prepared), and the catalog's bundles on demand.
private let mapPage = """
<!doctype html><html><head><meta charset="utf-8"><title>Map</title></head><body>
<p id="user"></p><p id="categories"></p>
<script src="app.js"></script>
</body></html>

"""
private let mapAppJS = """
fetch('/api/session').then(r => r.json()).then(s => { document.getElementById('user').textContent = s.user; });
function loadCategories() { return fetch('http://catalog.example.test/v1/categories').then(r => r.json()).then(list => {
  document.getElementById('categories').textContent = list.map(c => c.name).join(',');
}); }
setTimeout(loadCategories, 1500);
function bundles(category) { return fetch('http://catalog.example.test/v1/bundles/search?categoryId=' + category).then(r => r.json()); }
function bundle(id) { return fetch('http://catalog.example.test/v1/bundles/' + id).then(r => r.json()); }
function orders() { return fetch('http://catalog.example.test/v1/orders').then(r => r.json()); }

"""
/// Server code of the fixture: read by the inventory, not run by the static server.
private let mapServerJS = """
export async function cities() {
  const response = await fetch(`${process.env.CATALOG_URL}/cities`);
  return response.json();
}

"""

/// A project with browser and server call sites; returns its application folder.
private func mapFixture(_ root: URL, manualCategories: Bool = false) -> URL {
    let web = root.appendingPathComponent("web")
    try? FileManager.default.createDirectory(at: web.appendingPathComponent("server"), withIntermediateDirectories: true)
    try? mapPage.write(to: web.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    let appJS = manualCategories ? mapAppJS.replacingOccurrences(of: "setTimeout(loadCategories, 1500);", with: "") : mapAppJS
    try? appJS.write(to: web.appendingPathComponent("app.js"), atomically: true, encoding: .utf8)
    try? mapServerJS.write(to: web.appendingPathComponent("server/catalog.js"), atomically: true, encoding: .utf8)
    return web
}

/// The inventory of the fixture: groups of two give catalog/bundles, catalog/categories+cities, catalog/orders and app/session.
private let mapInventory: [String: Any] = [
    "services": [["name": "catalog", "baseURL": "http://catalog.example.test/v1", "variable": "CATALOG_URL", "side": "both"],
                 ["name": "app", "baseURL": "", "variable": "", "side": "browser"]],
    "endpoints": [
        ["service": "catalog", "resource": "categories", "method": "GET", "path": "/categories", "callSite": "web/app.js:2", "side": "browser"],
        ["service": "catalog", "resource": "cities", "method": "GET", "path": "${process.env.CATALOG_URL}/cities", "callSite": "web/server/catalog.js:2",
         "side": "server"],
        ["service": "catalog", "resource": "bundles", "method": "GET", "path": "/bundles/search?categoryId=${category}", "callSite": "web/app.js:5",
         "side": "browser"],
        ["service": "catalog", "resource": "bundles", "method": "GET", "path": "/bundles/${id}", "callSite": "web/app.js:6", "side": "browser"],
        ["service": "catalog", "resource": "orders", "method": "GET", "path": "/orders", "callSite": "web/app.js:7", "side": "browser"],
        ["service": "app", "resource": "session", "method": "GET", "path": "/api/session", "callSite": "web/app.js:1", "side": "browser"]],
    "notes": ["The server reads CATALOG_URL from the environment."],
    // Like vivaa's backend for frontend, which accepts only its own roles, not the default test user's `member`.
    "userRoles": ["names": ["customer", "master", "admin"], "ordinary": "customer"]]

/// A group's answer in the preparation schema. The bundles all fall in one category and one is in a city that does not
/// exist, like vivaa's first seed: the coherence check finds both.
private func mapGroupAnswer(_ id: String) -> [String: Any] {
    let base = "http://catalog.example.test/v1"
    func entity(_ name: String, _ fields: [[String: Any]]) -> [String: Any] { ["name": name, "idField": "id", "fields": fields] }
    func field(_ name: String, references: String = "") -> [String: Any] {
        ["name": name, "type": "string", "required": false, "enumValues": [], "references": references]
    }
    func rule(_ id: String, _ path: String, _ operation: String, entity: String = "", filters: [String] = [], body: String = "") -> [String: Any] {
        ["id": id, "method": "GET", "path": path, "operation": operation, "entity": entity, "envelope": "", "filters": filters, "include": [],
         "responseStatus": 200, "responseBody": body, "evidence": [["kind": "observation", "detail": "Called by the fixture"]]]
    }
    switch id {
    case "catalog/categories+cities":
        return ["entities": [entity("categories", [field("name")]), entity("cities", [field("name")])],
                "records": [["entity": "categories", "json": #"[{"id":"c1","name":"Spa"},{"id":"c2","name":"Food"},{"id":"c3","name":"Tours"}]"#],
                            ["entity": "cities", "json": #"[{"id":"tlv","name":"Tel Aviv"},{"id":"jlm","name":"Jerusalem"}]"#]],
                "rules": [rule("list-categories", base + "/categories", "list", entity: "categories"),
                          rule("list-cities", base + "/cities", "list", entity: "cities")],
                "unsupported": false, "reason": "", "assumptions": []]
    case "catalog/bundles":
        let bundles = (1...4).map { #"{"id":"b\#($0)","name":"Bundle \#($0)","categoryId":"c1","cityId":"\#($0 == 4 ? "haifa" : "tlv")"}"# }
        return ["entities": [entity("bundles", [field("name"), field("categoryId", references: "categories"), field("cityId")]),
                             entity("categories", [field("name")])],
                "records": [["entity": "categories", "json": #"[{"id":"c1","name":"Spa"}]"#],
                            ["entity": "bundles", "json": "[" + bundles.joined(separator: ",") + "]"]],
                "rules": [rule("search-bundles", base + "/bundles/search", "list", entity: "bundles", filters: ["categoryId", "limit"]),
                          rule("get-bundle", base + "/bundles/:id", "get", entity: "bundles")],
                "unsupported": false, "reason": "", "assumptions": []]
    case "catalog/orders":
        return ["entities": [entity("orders", [field("cityId", references: "cities")])],
                "records": [["entity": "orders", "json": #"[{"id":"o1","cityId":"tlv"},{"id":"o2","cityId":"jlm"}]"#]],
                "rules": [rule("list-orders", base + "/orders", "list", entity: "orders")],
                "unsupported": false, "reason": "", "assumptions": []]
    default:
        return ["entities": [], "records": [], "rules": [rule("session", "/api/session", "respond", body: #"{"user":"Dana"}"#)],
                "unsupported": false, "reason": "", "assumptions": []]
    }
}

/// New records of the entity a refill asks for: the bundles spread over every category and existing cities.
private func mapRefillAnswer(_ prompt: String) -> [String: Any] {
    var json = "[]"
    if prompt.contains("entity `bundles`") {
        json = "[" + ["c1", "c1", "c2", "c2", "c3", "c3"].enumerated().map { index, category in
            #"{"id":"b\#(index + 1)","name":"Bundle \#(index + 1)","categoryId":"\#(category)","cityId":"\#(index % 2 == 0 ? "tlv" : "jlm")"}"#
        }.joined(separator: ",") + "]"
    } else if prompt.contains("entity `categories`") {
        json = #"[{"id":"c1","name":"Spa days"},{"id":"c2","name":"Food tours"},{"id":"c3","name":"City tours"}]"#
    } else if prompt.contains("entity `cities`") {
        json = #"[{"id":"tlv","name":"Tel Aviv"},{"id":"jlm","name":"Jerusalem"}]"#
    } else if prompt.contains("entity `orders`") {
        json = #"[{"id":"o1","cityId":"tlv"},{"id":"o2","cityId":"jlm"},{"id":"o3","cityId":"tlv"}]"#
    }
    return ["json": json, "assumptions": ["Realistic catalog data."]]
}

/// The application map's stand-in assistant: the inventory, each group by the id its prompt names, and refills.
private final class MapAssistant: @unchecked Sendable {
    let lock = NSLock()
    /// Seconds a group takes, by id; others take `groupDelay`.
    var delays: [String: Double] = [:]
    var groupDelay = 0.2
    private(set) var groupCalls: [String] = []
    private(set) var groupPrompts: [String: String] = [:]
    private var heldGroups: Set<String> = []
    /// The inventory call fails, as when the assistant does not finish within its deadline.
    var inventoryFails = false

    static func groupID(_ prompt: String) -> String {
        prompt.components(separatedBy: "\n").first { $0.hasPrefix("Group: ") }.map { String($0.dropFirst(7)) } ?? ""
    }

    func respond(_ request: CLICompletion.Request) async throws -> CLICompletion.Result {
        var structured: [String: Any]
        switch request.label {
        case "ui-studio:map":
            if lock.withLock({ inventoryFails }) { throw NSError(domain: "map", code: 1, userInfo: [NSLocalizedDescriptionKey: "no inventory"]) }
            structured = mapInventory
        case "ui-studio:map-group":
            let id = Self.groupID(request.prompt)
            let delay = lock.withLock { () -> Double in
                groupCalls.append(id)
                groupPrompts[id] = request.prompt
                return delays[id] ?? groupDelay
            }
            while lock.withLock({ heldGroups.contains(id) }) {
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            structured = mapGroupAnswer(id)
        case "ui-studio:review":
            // DEC-015: the one-time review of a mapped environment has nothing to correct here.
            structured = Assistant.nothingToReview
        default:
            structured = mapRefillAnswer(request.prompt)
        }
        return try CLICompletion.Result(text: "", structured: structured, inputTokens: 10, outputTokens: 5, costUSD: 0)
    }

    func calls() -> [String] { lock.withLock { groupCalls } }
    func prompt(_ id: String) -> String { lock.withLock { groupPrompts[id] ?? "" } }
    func set(_ delays: [String: Double], other: Double = 0.2) { lock.withLock { self.delays = delays; groupDelay = other } }
    func hold(_ groups: Set<String>) { lock.withLock { heldGroups = groups } }
    func releaseGroups() { lock.withLock { heldGroups.removeAll() } }
}

/// REQ-014 in real sessions: the application is mapped once, in the background, from one inventory call; every group is
/// prepared and registered, with progress; the page works meanwhile; the coherence check's gaps are logged and refilled;
/// the map is saved and not redone; a closed session's map resumes; Cancel stops it; Map Again and Refill Data work.
@MainActor
private func environmentMapChecks() async {
    watchdog.reached("REQ-014 the application is mapped in the background")
    let fm = FileManager.default
    let previousAnswer = studioAssistant.answer
    defer {
        studioAssistant.mapAnswer = nil
        studioAssistant.answer = previousAnswer
    }
    let assistant = MapAssistant()
    studioAssistant.mapAnswer = { request in try await assistant.respond(request) }
    // The page's own requests are prepared one by one: /api/session comes before its group's turn.
    studioAssistant.answer = { _ in
        try await Task.sleep(nanoseconds: 300_000_000)
        return try CLICompletion.Result(text: "", structured: mapGroupAnswer("app/session"), inputTokens: 10, outputTokens: 5, costUSD: 0)
    }
    func mapCalls(since start: Int, _ label: String) -> [CLICompletion.Request] {
        studioAssistant.mapRequests.dropFirst(start).filter { $0.label == label }
    }
    func open(_ root: URL, web: URL) -> StudioSession {
        let session = StudioSession(root: root)
        session.mapping.limits.groupSize = 2
        let port = freePort()
        session.start(WebAppTarget(folder: web, label: "map", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
        return session
    }
    func logText(_ session: StudioSession) -> [String] { session.sessionLog.entries.filter { $0.kind == .preparation }.map(\.text) }
    func done(_ session: StudioSession) -> Bool { session.mapping.map?.status == .complete && !session.mapping.isRunning }

    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-map-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let web = mapFixture(root, manualCategories: true)
    assistant.set(["catalog/bundles": 4, "catalog/categories+cities": 2, "catalog/orders": 0.5])
    assistant.hold(["catalog/bundles", "catalog/categories+cities"])
    defer { assistant.releaseGroups() }
    let mapsBefore = studioAssistant.mapRequests.count
    let preparesBefore = studioAssistant.requests.count
    let session = open(root, web: web)
    func text(_ id: String) async -> String {
        ((try? await session.call("return document.getElementById('\(id)').textContent;")) as? String) ?? ""
    }
    var progress: [String] = []
    _ = await waitUntil(60) {
        if session.mapping.phase == .groups, progress.last != session.mapping.progressText { progress.append(session.mapping.progressText) }
        return [.ready, .degraded, .failed].contains(session.state) && session.busy == nil
    }
    let mappingWhileReady = session.mapping.isRunning
    var user = ""
    for _ in 0..<30 where user != "Dana" {
        user = await text("user")
        if user != "Dana" { try? await Task.sleep(nanoseconds: 200_000_000) }
    }
    check("REQ-014 the page works while the application is mapped: it is ready and its first request is prepared one by one",
          mappingWhileReady && user == "Dana", "mapping=\(mappingWhileReady) user=\(user) \(session.state) \(session.stateDetail)")
    let groupStarted = await waitUntil(30) { assistant.calls().contains("catalog/categories+cities") }
    check("REQ-014 the categories group is in progress before its page request", groupStarted)
    _ = try? await session.call("loadCategories(); return true;")
    let requestWaiting = await waitUntil(15) {
        session.requests.contains { $0.url.contains("/categories") && $0.outcome == "preparing" }
    }
    check("REQ-014 the categories request waits for its group", requestWaiting)
    assistant.releaseGroups()
    _ = await waitUntil(40) {
        if session.mapping.phase == .groups, progress.last != session.mapping.progressText { progress.append(session.mapping.progressText) }
        return done(session)
    }
    let categories = await text("categories")
    let prepares = studioAssistant.requests.dropFirst(preparesBefore).filter { $0.label == "ui-studio:prepare" }
    check("REQ-014 a request whose group is being prepared waits for it and is answered by its rule, with no call of its own",
          categories == "Spa,Food,Tours"
          && !prepares.contains { $0.prompt.contains("Unknown request seen by MarkView UI Studio: GET http://catalog.example.test/v1/categories") }
          && prepares.contains { $0.prompt.contains("/api/session") },
          "categories=\(categories) prepares=\(prepares.map { String($0.prompt.prefix(90)) })")
    let inventories = mapCalls(since: mapsBefore, "ui-studio:map")
    check("REQ-014 one inventory call, read-only and structured, for browser and server code and the project's own clients",
          inventories.count == 1 && inventories.first?.jsonSchema != nil && inventories.first?.allowWeb == false
          && inventories.first?.prompt.contains("`web`") == true && inventories.first?.systemPrompt?.contains("serviceFetch") == true
          && inventories.first?.systemPrompt?.contains("route handlers") == true, "\(inventories.count) calls")
    let environment = StudioStore.loadEnvironment(root)
    check("REQ-014 the test user gets the ordinary role the code checks, saved in the environment and logged",
          session.spec.testUserRole == "customer" && environment?.testUserRole == "customer" && session.scenario.role.roleName == "customer"
          && session.mapping.map?.userRoles == ["customer", "master", "admin"]
          && logText(session).contains { $0.hasPrefix("The test user's role member is not one the application checks (customer, master, admin)") }
          && assistant.prompt("catalog/orders").contains("User roles the code checks: customer, master, admin. The scenario's test user has the role customer"),
          "role=\(String(describing: session.spec.testUserRole)) scenario=\(session.scenario.role.roleName ?? "nil")")
    let map = session.mapping.map
    check("REQ-014 the inventory is split into groups that are all prepared",
          map?.groups.map(\.id) == ["catalog/bundles", "catalog/categories+cities", "catalog/orders", "app/session"]
          && map?.groups.allSatisfy { $0.status == .done } == true && map?.status == .complete,
          "\(map?.groups.map { "\($0.id) \($0.status) \($0.message)" } ?? [])")
    let uncovered = (map?.groups ?? []).flatMap { group in
        group.endpoints.filter { !StudioMapPlanner.isCovered($0, service: map?.service(group.service), rules: session.spec.rules) }
            .map { "\($0.method) \($0.path)" }
    }
    check("REQ-014 every endpoint of the map has a registered rule", uncovered.isEmpty
          && ["search-bundles", "get-bundle", "list-categories", "list-cities", "list-orders", "session"].allSatisfy { id in
              session.spec.rules.contains { $0.id == id } },
          "uncovered: \(uncovered) rules: \(session.spec.rules.map(\.id))")
    check("REQ-014 a group whose endpoints got their rules meanwhile asks nothing",
          assistant.calls().count == 3 && Set(assistant.calls()) == ["catalog/bundles", "catalog/categories+cities", "catalog/orders"], "\(assistant.calls())")
    let ordersPrompt = assistant.prompt("catalog/orders")
    check("REQ-014 a group's prompt lists the entities other groups registered, with their records' ids",
          ordersPrompt.contains("categories (id id)") && ordersPrompt.contains("c2 \"Food\"") && ordersPrompt.contains("tlv \"Tel Aviv\"")
          && ordersPrompt.contains("rule path `http://catalog.example.test/v1/orders`") && ordersPrompt.contains("2-4 records"),
          String(ordersPrompt.prefix(600)))
    let log = logText(session)
    check("REQ-014 the progress is shown and logged group by group",
          progress.contains { $0.hasPrefix("Mapping the application's APIs: ") && $0.hasSuffix(" of 4 groups") }
          && log.contains { $0.hasPrefix("Inventory after") && $0.contains("2 services, 6 endpoints in 4 groups") }
          && log.contains { $0.hasPrefix("Map group catalog/categories+cities: 2 rules after") && $0.hasSuffix("of 4 groups") }
          && log.contains { $0.hasPrefix("Map group app/session: every endpoint already had a rule") },
          "progress=\(progress) log=\(log)")
    check("REQ-014 the coherence check's gaps are logged",
          log.contains { $0.hasPrefix("Coherence check: 2 gaps") } && log.contains { $0.contains("bundles.cityId points at cities that do not exist: haifa") }
          && log.contains { $0.contains("No bundles with categoryId c2 (Food), c3 (Tours)") }, log.joined(separator: "\n"))
    let bundles = session.spec.seed["bundles"] ?? []
    check("REQ-014 the entity with gaps is refilled once and the check is clean after it",
          mapCalls(since: mapsBefore, "ui-studio:map-refill").count == 1 && log.contains { $0.hasPrefix("Refilled bundles: 6 records") }
          && log.contains { $0.hasPrefix("Coherence check after the refill: no gaps") }
          && Set(bundles.compactMap { $0["categoryId"]?.stringValue }) == ["c1", "c2", "c3"] && session.notice?.contains("Reset shows it") == true,
          "\(log.suffix(6)) notice=\(session.notice ?? "nil")")
    _ = await waitUntil(5) { StudioStore.loadEnvironment(root)?.map?.status == .complete }
    let saved = StudioStore.loadEnvironment(root)?.map
    check("REQ-014 the map is saved in the environment", saved?.status == .complete && saved?.groups.count == 4 && saved?.gaps.isEmpty == true
          && saved?.inventoryAttempts == 1 && saved?.services.first { $0.name == "catalog" }?.address == "http://catalog.example.test/v1",
          "\(String(describing: saved))")

    watchdog.reached("REQ-014 Map Again and Refill Data")
    let againStart = studioAssistant.mapRequests.count
    assistant.set([:], other: 0.3)
    session.mapAgain()
    let removed = !session.spec.rules.contains { $0.id == "search-bundles" } && session.spec.map == nil
    _ = await waitUntil(40) { done(session) && session.busy == nil }
    check("REQ-014 Map Again removes the prepared rules and maps from the start", removed
          && mapCalls(since: againStart, "ui-studio:map").count == 1 && session.mapping.map?.groups.allSatisfy { $0.status == .done } == true
          && session.spec.rules.contains { $0.id == "search-bundles" } && logText(session).contains { $0.hasPrefix("Mapping the application again:") },
          "removed=\(removed) \(session.mapping.map?.groups.map { "\($0.id) \($0.status)" } ?? [])")
    let refillStart = studioAssistant.mapRequests.count
    session.refillData()
    _ = await waitUntil(40) { !session.mapping.isRunning && session.busy == nil }
    let refills = mapCalls(since: refillStart, "ui-studio:map-refill")
    let names = (session.spec.seed["categories"] ?? []).compactMap { $0["name"]?.stringValue }
    check("REQ-014 Refill Data writes new records for every entity, keeps the rules and resets the scenario",
          refills.count == 4 && names == ["Spa days", "Food tours", "City tours"] && session.spec.rules.contains { $0.id == "search-bundles" }
          && logText(session).contains { $0.contains("The scenario is reset to show the refilled data") },
          "\(refills.count) calls, categories \(names), log \(logText(session).suffix(5))")
    await session.close()

    watchdog.reached("REQ-014 a completed map is not redone")
    let secondStart = studioAssistant.mapRequests.count
    let second = open(root, web: web)
    _ = await waitUntil(60) { [.ready, .degraded, .failed].contains(second.state) && second.busy == nil }
    try? await Task.sleep(nanoseconds: 500_000_000)
    check("REQ-014 a second session does not map the application again, and its test user starts with the saved role",
          studioAssistant.mapRequests.count == secondStart && !second.mapping.isRunning && second.mapping.map?.status == .complete
          && second.scenario.role.roleName == "customer",
          "\(studioAssistant.mapRequests.count - secondStart) map calls, \(String(describing: second.mapping.map?.status))")
    await second.close()

    watchdog.reached("REQ-014 a restart resumes the unfinished groups")
    let resumeRoot = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-map-resume-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: resumeRoot, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: resumeRoot) }
    let resumeWeb = mapFixture(resumeRoot)
    assistant.set(["catalog/bundles": 60], other: 0.3)
    let interrupted = open(resumeRoot, web: resumeWeb)
    _ = await waitUntil(40) {
        let groups = interrupted.mapping.map?.groups ?? []
        return groups.count == 4 && groups.filter { $0.status == .done }.count == 3 && groups.first?.status == .preparing
    }
    _ = await waitUntil(5) { StudioStore.loadEnvironment(resumeRoot)?.map?.groups.filter { $0.status == .done }.count == 3 }
    await interrupted.close()
    let left = StudioStore.loadEnvironment(resumeRoot)?.map
    check("REQ-014 a session that closes while mapping leaves the map to resume",
          left?.status == .mapping && left?.inventoried == true && left?.groups.first?.status == .preparing
          && left?.groups.dropFirst().allSatisfy { $0.status == .done } == true, "\(left?.groups.map { "\($0.id) \($0.status)" } ?? [])")
    let resumeStart = studioAssistant.mapRequests.count
    let callsBefore = assistant.calls().count
    assistant.set([:], other: 0.3)
    let resumed = open(resumeRoot, web: resumeWeb)
    _ = await waitUntil(40) { done(resumed) }
    check("REQ-014 a restart resumes only the unfinished groups, without a new inventory",
          mapCalls(since: resumeStart, "ui-studio:map").isEmpty && Array(assistant.calls().dropFirst(callsBefore)) == ["catalog/bundles"]
          && resumed.mapping.map?.groups.allSatisfy { $0.status == .done } == true
          && logText(resumed).contains { $0.hasPrefix("Resuming the application's map of web: 1 of 4 groups left") },
          "\(Array(assistant.calls().dropFirst(callsBefore))) \(logText(resumed).prefix(3))")
    await resumed.close()

    watchdog.reached("REQ-014 Cancel stops mapping")
    let cancelRoot = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-map-cancel-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: cancelRoot, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: cancelRoot) }
    let cancelWeb = mapFixture(cancelRoot)
    assistant.set(["catalog/bundles": 60, "catalog/categories+cities": 60], other: 0.3)
    let callsBeforeCancelTest = assistant.calls().count
    let cancelled = open(cancelRoot, web: cancelWeb)
    let preparing = await waitUntil(40) {
        (cancelled.mapping.map?.groups ?? []).filter { $0.status == .preparing }.count == 2
            && assistant.calls().count >= callsBeforeCancelTest + 2
    }
    let banner = cancelled.mapping.progressText
    let callsAtCancel = assistant.calls().count
    cancelled.cancelMapping()
    _ = await waitUntil(10) { !cancelled.mapping.isRunning }
    try? await Task.sleep(nanoseconds: 1_000_000_000)
    let stopped = StudioStore.loadEnvironment(cancelRoot)?.map
    check("REQ-014 Cancel stops mapping: no group is prepared after it, and the map waits for Resume",
          preparing && banner == "Mapping the application's APIs: 0 of 4 groups" && !cancelled.mapping.isRunning && assistant.calls().count == callsAtCancel
          && stopped?.status == .cancelled && stopped?.groups.allSatisfy { $0.status == .pending } == true && cancelled.mapping.canResume
          && logText(cancelled).contains { $0.hasPrefix("Mapping cancelled: 0 of 4 groups are prepared") },
          "banner=\(banner) calls=\(assistant.calls().count - callsAtCancel) \(stopped?.groups.map { "\($0.id) \($0.status)" } ?? [])")
    assistant.set([:], other: 0.2)
    cancelled.resumeMapping()
    _ = await waitUntil(40) { done(cancelled) }
    _ = await waitUntil(5) { StudioStore.loadEnvironment(cancelRoot)?.map?.status == .complete }
    check("REQ-014 Resume prepares the groups that were left", cancelled.mapping.map?.groups.allSatisfy { $0.status == .done } == true
          && StudioStore.loadEnvironment(cancelRoot)?.map?.status == .complete, "\(cancelled.mapping.map?.groups.map { "\($0.id) \($0.status)" } ?? [])")
    await cancelled.close()
}

/// A server that was already running is used and left running (AC-18).
@MainActor
private func externalServerCheck() async {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-external-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try? "<!doctype html><title>External</title><p>External</p>".write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    let port = freePort()
    let external = Process()
    external.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    external.arguments = ["python3", "-m", "http.server", String(port), "--bind", "127.0.0.1"]
    external.currentDirectoryURL = root
    external.standardOutput = FileHandle.nullDevice
    external.standardError = FileHandle.nullDevice
    try? external.run()
    var answering = false
    for _ in 0..<80 where !answering {
        answering = await WebAppPreview.firstAnswering([port], timeout: 0.5) != nil
        if !answering { try? await Task.sleep(nanoseconds: 250_000_000) }
    }
    check("the external server answers before the session opens", answering)
    let session = StudioSession(root: root)
    session.start(WebAppTarget(folder: root, label: "external", command: "python3 -m http.server \(port)", ports: [port]))
    _ = await waitUntil(60) { [.ready, .degraded, .failed].contains(session.state) }
    check("AC-18 an already running server is used, not started again", session.appURL != nil && !session.ownsServer,
          "\(session.state) \(session.stateDetail) owns=\(session.ownsServer)")
    await session.close()
    let still = await WebAppPreview.firstAnswering([port], timeout: 1)
    check("AC-18 closing the session leaves an external server running", still != nil)
    external.terminate()
}

/// REQ-007, DEC-006: a server-rendered target whose server calls another service itself. The server loads `.env.local` like
/// dotenv (the environment wins), calls `API_URL/rates` with `Bearer $API_SECRET` and renders the rate; it writes only booleans
/// about what it saw to `seen.json`. REQ-011: `/account` answers 307 to the sign-in page `/auth/login`, and with `verbose` the
/// server prints the file's real secret in the shapes a log line takes (alone, as a bearer value, in a query).
private let ratesServer = #"""
import json, os, sys, urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer
from_file = {}
for line in open('.env.local'):
    line = line.strip()
    if line and not line.startswith('#') and '=' in line:
        key, value = line.split('=', 1)
        from_file[key.strip()] = value.strip()
        os.environ.setdefault(key.strip(), value.strip())
if sys.argv[2:] == ['verbose']:
    real = from_file.get('API_SECRET', '')
    print('loaded the key ' + real + ' from .env.local', flush=True)
    print('Authorization: Bearer ' + real, flush=True)
    print('calling ' + from_file.get('API_URL', '') + '/rates?key=' + real, flush=True)
    print('Error: the rates service is not configured for ' + real, flush=True)
class Handler(BaseHTTPRequestHandler):
    def page(self, status, body, location=None):
        self.send_response(status)
        if location:
            self.send_header('Location', location)
        self.send_header('Content-Type', 'text/html; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def do_GET(self):
        if self.path.startswith('/account'):
            return self.page(307, b'', '/auth/login')
        if self.path.startswith('/auth/login'):
            return self.page(200, b'<!doctype html><html><head><title>Sign in</title></head><body><p id="login">Sign in</p></body></html>')
        base = os.environ.get('API_URL', '')
        try:
            request = urllib.request.Request(base + '/rates', headers={'Authorization': 'Bearer ' + os.environ.get('API_SECRET', '')})
            with urllib.request.urlopen(request, timeout=3) as answer:
                rate = str(json.loads(answer.read()).get('rate'))
        except Exception:
            rate = 'error'
        with open('renders.log', 'a') as renders:
            renders.write(self.path + '\n')
        with open('seen.json', 'w') as seen:
            json.dump({'simulated': base.startswith('http://127.0.0.1:'), 'testSecret': os.environ.get('API_SECRET', '').startswith('markview-test-'),
                       'clock': bool(os.environ.get('MARKVIEW_STUDIO_CLOCK')), 'noProxy': '127.0.0.1' in os.environ.get('NO_PROXY', '')}, seen)
        body = ('<!doctype html><html><head><title>Rates</title></head><body><p id="rate">%s</p><p id="pid">%d</p></body></html>' % (rate, os.getpid())).encode()
        self.send_response(200)
        self.send_header('Content-Type', 'text/html; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *args):
        pass
HTTPServer(('127.0.0.1', int(sys.argv[1])), Handler).serve_forever()
"""#

/// The real value of the rates server's `API_SECRET` in its `.env.local`; it must reach no prompt, log or saved file.
private let fakeServerSecret = "real-secret-do-not-leak-4711"

@MainActor
private func serverRequestChecks() async {
    watchdog.reached("The development server's own requests are simulated")
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-server-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let secret = fakeServerSecret
    try? ratesServer.write(to: root.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
    try? "API_URL=http://rates.example.test/v2\nAPI_SECRET=\(secret)\n".write(to: root.appendingPathComponent(".env.local"), atomically: true, encoding: .utf8)
    let assistant = Assistant()
    assistant.proposal = ["rules": [["id": "rates", "method": "GET", "path": "http://rates.example.test/v2/rates", "operation": "respond",
                                     "responseStatus": 200, "responseBody": #"{"rate":1.23}"#,
                                     "evidence": [["kind": "observation", "detail": "Requested by the server"]]]],
                          "assumptions": ["The rates service returns a rate."]]
    // The agent needs longer than the server gives its call (3 s): a rule prepared when the request arrives comes too late
    // for that render, so the page must be prepared ahead (BUG-074).
    studioAssistant.answer = { request in
        try await Task.sleep(nanoseconds: 4_000_000_000)
        return try assistant.respond(request)
    }
    let promptsBefore = studioAssistant.requests.count
    let port = freePort()
    let session = StudioSession(root: root)
    func text(_ script: String) async -> String? { (try? await session.call(script)) as? String }
    func seen() -> [String: Bool] {
        (try? Data(contentsOf: root.appendingPathComponent("seen.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Bool] } ?? [:]
    }
    session.start(WebAppTarget(folder: root, label: "rates", command: "python3 server.py \(port)", ports: [port]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    check("REQ-007 the server MarkView starts is found and opened", session.ownsServer && session.appURL != nil, "\(session.state) \(session.stateDetail)")
    check("REQ-007 the service address is found in the env file", session.serverConnections.map(\.variable) == ["API_URL"]
          && session.serverConnections.first?.origin == "http://rates.example.test" && session.serverConnections.first?.basePath == "/v2",
          "\(session.serverConnections)")
    // The page's services were prepared before it loaded, so its first render is already simulated (BUG-074).
    let rate = await text("return document.getElementById('rate') ? document.getElementById('rate').textContent : '';")
    // The server was found listening: no probe rendered the page (and made its requests) before the first load (BUG-076).
    let renders = ((try? String(contentsOf: root.appendingPathComponent("renders.log"), encoding: .utf8)) ?? "").split(separator: "\n")
    check("BUG-076 the server is found without rendering the page: one render, the first load", renders.count == 1,
          renders.joined(separator: " "))
    check("BUG-074 the first render is simulated although the agent is slower than the server's own deadline", rate == "1.23", rate ?? "nil")
    let ahead = studioAssistant.requests.dropFirst(promptsBefore).filter { $0.label == "ui-studio:prepare" }
    check("BUG-074 the page is prepared ahead, with the service's address and variable", ahead.first?.prompt.contains("before it loads") == true
          && ahead.first?.prompt.contains("API_URL → http://rates.example.test/v2") == true, ahead.first.map { String($0.prompt.prefix(400)) } ?? "no prompt")
    check("BUG-074 the prepared route is saved, so later sessions do not ask again",
          StudioStore.loadEnvironment(root)?.preparedRoutes == ["/"], "\(String(describing: StudioStore.loadEnvironment(root)?.preparedRoutes))")
    let callsAfterStart = studioAssistant.requests.count
    session.reset()
    _ = await waitUntil(60) { session.busy == nil && [.ready, .degraded, .failed].contains(session.state) }
    check("BUG-074 a Reset does not prepare the page again", studioAssistant.requests.count == callsAfterStart,
          "\(studioAssistant.requests.count - callsAfterStart) more calls")
    let view = seen()
    check("REQ-007 the server ran with the gateway address, a test secret, no proxy and the clock file",
          view["simulated"] == true && view["testSecret"] == true && view["noProxy"] == true && view["clock"] == true, "\(view)")
    check("REQ-007 the request keeps the service's address and is shown as the server's",
          session.requests.contains { $0.transport == "server" && $0.contract == "GET http://rates.example.test/v2/rates" },
          session.requests.map { "\($0.transport) \($0.contract)" }.joined(separator: " | "))
    let prompts = studioAssistant.requests.dropFirst(promptsBefore).filter { $0.label == "ui-studio:prepare" }
    check("REQ-007 the assistant is told the server makes the requests", prompts.contains { $0.prompt.contains("The development server renders this page")
          && $0.prompt.contains("API_URL") }, prompts.last.map { String($0.prompt.prefix(300)) } ?? "no prompt")
    let environment = (try? String(contentsOf: StudioStore.environmentURL(root), encoding: .utf8)) ?? ""
    let everything = studioAssistant.requests.map(\.prompt).joined() + session.requests.map(\.url).joined() + session.serverLog + environment
        + session.serverNotes.joined() + "\(session.serverConnections)"
    check("REQ-007 the real secret appears in no prompt, log or saved file", !everything.contains(secret))

    // An error scenario reaches the server's request too.
    var failing = session.scenario
    failing.id = "rates-error"
    failing.name = "Rates fail"
    failing.overrides = [StudioOverride(ruleId: "rates", status: 500)]
    session.activate(failing)
    _ = await waitUntil(60) { session.busy == nil }
    let failed = await text("return document.getElementById('rate') ? document.getElementById('rate').textContent : '';")
    check("REQ-007 a scenario's error answers the server's request", failed == "error", failed ?? "nil")

    // Switching the address to Real restarts the server MarkView started, without the gateway.
    let oldPid = Int32(await text("return document.getElementById('pid').textContent;") ?? "") ?? 0
    session.setConnectionMode("API_URL", .real)
    _ = await waitUntil(90) { session.busy == nil && [.ready, .degraded, .failed].contains(session.state) }
    let newPid = Int32(await text("return document.getElementById('pid') ? document.getElementById('pid').textContent : '';") ?? "") ?? 0
    check("REQ-007 switching to Real restarts the server, and the old one is gone", oldPid > 0 && newPid > 0 && newPid != oldPid
          && kill(oldPid, 0) != 0, "\(oldPid) → \(newPid)")
    check("REQ-007 a real address is not redirected", seen()["simulated"] == false && session.state != .failed, "\(seen()) \(session.state)")
    check("REQ-007 the choice is kept in the environment", StudioStore.loadEnvironment(root)?.serverConnections?.first?.mode == .real)
    await session.close()
}

/// BUG-074: a server request the page ahead did not cover gets its rule after its page rendered without it (the server
/// gave up after 3 s); the rule is kept and the page reloads once by itself, so it shows the simulation without a Reset.
@MainActor
private func lateRuleChecks() async {
    watchdog.reached("Rules that arrive after the server gave up reload the page")
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-late-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try? ratesServer.write(to: root.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
    try? "API_URL=http://rates.example.test/v2\nAPI_SECRET=late-secret-4712\n".write(to: root.appendingPathComponent(".env.local"), atomically: true, encoding: .utf8)
    let rates: [String: Any] = ["rules": [["id": "rates", "method": "GET", "path": "http://rates.example.test/v2/rates", "operation": "respond",
                                           "responseStatus": 200, "responseBody": #"{"rate":4.56}"#,
                                           "evidence": [["kind": "observation", "detail": "Requested by the server"]]]], "assumptions": []]
    // The page ahead finds nothing; the request itself is prepared, slower than the server waits.
    studioAssistant.answer = { request in
        if request.prompt.contains("before it loads") {
            return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
        }
        try await Task.sleep(nanoseconds: 4_000_000_000)
        return try CLICompletion.Result(text: "", structured: rates, inputTokens: 1, outputTokens: 1, costUSD: 0)
    }
    let promptsBefore = studioAssistant.requests.count
    let port = freePort()
    let session = StudioSession(root: root)
    func text(_ script: String) async -> String? { (try? await session.call(script)) as? String }
    session.start(WebAppTarget(folder: root, label: "rates", command: "python3 server.py \(port)", ports: [port]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    var rate = ""
    let deadline = Date().addingTimeInterval(30)
    while Date() < deadline {
        rate = await text("return document.getElementById('rate') ? document.getElementById('rate').textContent : '';") ?? ""
        if rate == "4.56" { break }
        try? await Task.sleep(nanoseconds: 300_000_000)
    }
    check("BUG-074 a rule that arrives after the server gave up reloads the page, which then shows the simulation", rate == "4.56"
          && !session.rulesArrivedLate, "\(rate) \(session.state) \(session.stateDetail)")
    let prompts = studioAssistant.requests.dropFirst(promptsBefore).filter { $0.label == "ui-studio:prepare" }
    check("REQ-007 the assistant is told the server made the request", prompts.contains { $0.prompt.contains("Made by the development server")
          && $0.prompt.contains("API_URL") }, prompts.map { String($0.prompt.prefix(120)) }.joined(separator: " | "))
    check("BUG-074 the late rule is kept for later sessions", StudioStore.loadEnvironment(root)?.rules.contains { $0.id == "rates" } == true)
    await session.close()
}

/// DEC-006: a Node server MarkView starts renders with the scenario's clock, the same clock the page has, so a date it
/// renders (a footer's year) matches the page's and hydration does not fail.
private let clockServer = #"""
const http = require('http');
http.createServer((req, res) => {
  res.setHeader('Content-Type', 'text/html; charset=utf-8');
  res.end('<!doctype html><title>Clock</title><p id="server">' + Date.now() + '</p><p id="year">' + new Date().getFullYear() + '</p>');
}).listen(Number(process.argv[2]), '127.0.0.1');
"""#

@MainActor
private func serverClockChecks() async {
    let fm = FileManager.default
    guard shell("command -v node", in: fm.temporaryDirectory).0 == 0 else {
        print("skip DEC-006 server clock checks: node is not installed")
        return
    }
    watchdog.reached("The development server runs on the scenario's clock")
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-clock-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try? clockServer.write(to: root.appendingPathComponent("server.js"), atomically: true, encoding: .utf8)
    let port = freePort()
    let session = StudioSession(root: root)
    func number(_ script: String) async -> Double? { (try? await session.call(script)) as? Double }
    session.start(WebAppTarget(folder: root, label: "clock", command: "node server.js \(port)", ports: [port]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    let testTime = session.scenario.testTime.timeIntervalSince1970 * 1000
    let server = await number("return Number(document.getElementById('server').textContent);") ?? 0
    let page = await number("return Date.now();") ?? 0
    check("DEC-006 the Node server renders with the scenario's test time", abs(server - testTime) < 120_000,
          "\(Int(server)) vs test \(Int(testTime)), \(session.state) \(session.stateDetail)")
    check("DEC-006 the server's clock and the page's clock agree", server > 0 && abs(page - server) < 30_000, "\(Int(page)) vs \(Int(server))")
    // A restore moves the server's clock back with the page's.
    try? await Task.sleep(nanoseconds: 2_000_000_000)
    session.reset()
    _ = await waitUntil(60) { session.busy == nil }
    let again = await number("return Number(document.getElementById('server').textContent);") ?? 0
    check("DEC-006 a restore moves the server's clock back to the test time", again > 0 && again - testTime < server - testTime + 1_500,
          "\(Int(again - testTime)) after vs \(Int(server - testTime)) before")
    await session.close()
}

/// Which projects UI Studio opens and what it says it cannot simulate (REQ-001).
private func targetChecks() {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-targets-\(UUID().uuidString)").resolvingSymlinksInPath()
    defer { try? fm.removeItem(at: base) }
    func project(_ name: String, _ package: [String: Any], files: [String: String] = [:]) -> URL {
        let folder = base.appendingPathComponent(name)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: package) { try? data.write(to: folder.appendingPathComponent("package.json")) }
        for (path, text) in files {
            let url = folder.appendingPathComponent(path)
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
        return folder
    }

    let svelte = project("svelte-webpack", ["scripts": ["dev": "webpack serve --port 8085"],
                                            "dependencies": ["svelte": "^4.0.0"], "devDependencies": ["webpack": "^5.0.0"]])
    let svelteTarget = WebAppPreview.targets(root: svelte).first
    check("REQ-001 a project without React or Vite is opened (Svelte with webpack)",
          svelteTarget != nil && svelteTarget?.ports.first == 8085 && svelteTarget?.isElectron == false,
          "\(String(describing: svelteTarget))")
    check("REQ-001 a client-rendered target has nothing to disclose", svelteTarget.map(StudioTargetLimits.disclosures(for:))?.isEmpty == true)

    let next = project("next-app", ["scripts": ["dev": "next dev"], "dependencies": ["next": "15.0.0", "react": "19.0.0"]])
    let nextTarget = WebAppPreview.targets(root: next).first
    let nextNotes = nextTarget.map(StudioTargetLimits.disclosures(for:)) ?? []
    check("REQ-001 a framework that renders on the server is still opened", nextTarget != nil)
    check("REQ-001 server rendering is disclosed with what is simulated and what is not", nextNotes.contains { $0.contains("renders on the server")
          && $0.contains("Server connections") && $0.contains("not simulated") },
          nextNotes.joined(separator: " | "))

    let electron = project("electron-app", ["main": "main.js", "scripts": ["dev": "electron .", "dev:web": "vite --port 5199"],
                                            "devDependencies": ["electron": "^33.0.0", "vite": "^6.0.0"]],
                           files: ["src/preload.ts": "import { contextBridge } from 'electron'\ncontextBridge.exposeInMainWorld('desktop', { open: () => 1 })\n"])
    let electronTarget = WebAppPreview.targets(root: electron).first
    let electronNotes = electronTarget.map(StudioTargetLimits.disclosures(for:)) ?? []
    check("REQ-001 an Electron app runs its renderer as a web page, without Electron",
          electronTarget?.isElectron == true && electronTarget?.command.contains("dev:web") == true
            && electronTarget?.command.contains("electron .") == false, "\(String(describing: electronTarget))")
    check("REQ-016 the main process and preload are disclosed as not running, their bridge as simulated, synchronous IPC as not",
          electronNotes.contains { $0.contains("main process, preload scripts and native modules do not run")
              && $0.contains("simulated like any other API") && $0.contains("http://electron.ipc/") && $0.contains("(sendSync) and native modules are not simulated") },
          electronNotes.joined(separator: " | "))
    check("REQ-016 the preload's globals are simulated under their real names", StudioTargetLimits.electronGlobals(in: electron) == ["desktop"])

    let django = base.appendingPathComponent("django")
    try? fm.createDirectory(at: django, withIntermediateDirectories: true)
    try? "".write(to: django.appendingPathComponent("manage.py"), atomically: true, encoding: .utf8)
    let djangoNotes = WebAppPreview.targets(root: django).first.map(StudioTargetLimits.disclosures(for:)) ?? []
    check("REQ-001 server-rendered pages disclose that the database is not simulated and the clock follows only Node servers",
          djangoNotes.contains { $0.contains("its database is not") && $0.contains("only Node servers") }, djangoNotes.joined(separator: " | "))
}

// Constants live above the entry point below: a top-level `let` after it is not initialized yet when `run()` starts.
/// REQ-020: an application that sends every page to its sign-in page until the form is submitted (a cookie then signs the user in).
private let signInServer = #"""
import http.server, sys
class Handler(http.server.BaseHTTPRequestHandler):
    def page(self, status, body, location=None):
        self.send_response(status)
        if location:
            self.send_header('Location', location)
        self.send_header('Content-Type', 'text/html; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def do_GET(self):
        signed = 'session=ok' in (self.headers.get('Cookie') or '')
        if self.path.startswith('/auth/login'):
            return self.page(200, b'<!doctype html><html><head><title>Sign in</title></head><body><input id="email"><input id="password" type="password"><button id="go" type="button" onclick="document.cookie=\'session=ok; path=/\'; location.href=\'/dashboard\'">Sign in</button></body></html>')
        if not signed:
            return self.page(302, b'', '/auth/login')
        self.page(200, b'<!doctype html><html><head><title>Dashboard</title></head><body><p id="dash">Dashboard</p></body></html>')
    def log_message(self, *args):
        pass
http.server.HTTPServer(('127.0.0.1', int(sys.argv[1])), Handler).serve_forever()
"""#



/// REQ-011: the session log shows what could not be seen before: a server redirect to the sign-in page, rule preparations that
/// ran out of time and the server's output, in the drawer and in `.dde/studio/session.log`, and never the project's real
/// secret, which the server prints.
@MainActor
private func logChecks() async {
    watchdog.reached("The session log keeps redirects, preparations and server output, without the secret")
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-log-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try? ratesServer.write(to: root.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
    try? "API_URL=http://rates.example.test/v2\nAPI_SECRET=\(fakeServerSecret)\n".write(to: root.appendingPathComponent(".env.local"), atomically: true, encoding: .utf8)
    // The agent takes longer than the session's preparation deadline: the preparation ahead of the page and the one for the
    // server's request both time out.
    studioAssistant.answer = { _ in
        try await Task.sleep(nanoseconds: 4_000_000_000)
        return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
    }
    let limits = StudioSession.preparationLimits
    StudioSession.preparationLimits = StudioPreparationLimits(deadline: 1, aheadDeadline: 1, queueWait: 10, maxAttempts: 1, maxConcurrent: 2, maxContracts: 40)
    let port = freePort()
    let session = StudioSession(root: root)
    StudioSession.preparationLimits = limits
    func logFile() -> String { (try? String(contentsOf: StudioStore.logURL(root), encoding: .utf8)) ?? "" }
    session.start(WebAppTarget(folder: root, label: "rates", command: "python3 server.py \(port) verbose", ports: [port]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    check("REQ-011 the session with a slow agent opens", session.appURL != nil, "\(session.state) \(session.stateDetail)")
    // The first render ends when the server's request was answered without a rule.
    var rate = ""
    for _ in 0..<150 where rate.isEmpty {
        rate = ((try? await session.call("return document.getElementById('rate') ? document.getElementById('rate').textContent : '';")) as? String) ?? ""
        if rate.isEmpty { try? await Task.sleep(nanoseconds: 200_000_000) }
    }
    check("REQ-011 the page renders without the rule that timed out", rate == "error", rate)

    // The server sends the page elsewhere; the person sees only the sign-in page.
    let account = URL(string: "/account", relativeTo: session.appURL)?.absoluteString ?? ""
    _ = try? await session.call("location.href = target; return true;", ["target": account])
    let redirected = await waitUntil(30) { logFile().contains("Server redirect") }
    let redirect = logFile().split(separator: "\n").first { $0.contains("Server redirect") }.map(String.init) ?? ""
    check("REQ-011 the log file has the server redirect from the page to the sign-in page", redirected
          && redirect.contains("/account → ") && redirect.contains("/auth/login") && redirect.contains(StudioLogFormat.tag(.navigation, problem: true)), redirect)
    check("REQ-011 the drawer has the redirect, counted as a problem", session.sessionLog.entries.contains {
        $0.kind == .navigation && $0.problem && $0.text.contains("/auth/login") } && session.sessionLog.problems > 0)

    _ = await waitUntil(30) { logFile().contains("GET http://rates.example.test/v2/rates: timedOut") }
    let lines = logFile().split(separator: "\n").map(String.init)
    func tagged(_ kind: StudioLogEntry.Kind, _ problem: Bool, _ text: String) -> Bool {
        lines.contains { $0.contains(StudioLogFormat.tag(kind, problem: problem) + text) }
    }
    let ahead = lines.first { $0.contains("Page /: server requests: timedOut after") } ?? ""
    check("REQ-011 the log has the preparation ahead of the page timing out, with its message", ahead.contains(StudioLogFormat.tag(.preparation, problem: true))
          && ahead.contains("did not finish within 1 s"), lines.filter { $0.contains("preparation") }.joined(separator: "\n"))
    check("REQ-011 the log has the start of a preparation", tagged(.preparation, false, "Preparing Page /: server requests"))
    check("REQ-011 the log has the server request's preparation timing out",
          tagged(.preparation, true, "GET http://rates.example.test/v2/rates: timedOut after"))
    check("REQ-011 the log has the server's own request and how it was answered",
          tagged(.request, false, "GET http://rates.example.test/v2/rates · server · preparing"))
    check("REQ-011 the log has the page loads", tagged(.navigation, false, "Loading http://"))
    check("REQ-011 the log has the server's output, an error line as a problem", tagged(.server, false, "loaded the key ")
          && tagged(.server, true, "Error: the rates service is not configured"), lines.filter { $0.contains(" server ") }.joined(separator: "\n"))
    let everything = logFile() + session.sessionLog.entries.map(\.text).joined(separator: "\n")
    check("REQ-011 the real secret the server printed reaches neither the log file nor the drawer", !everything.contains(fakeServerSecret)
          && lines.contains { $0.contains("loaded the key [redacted:API_SECRET] from .env.local") }
          && lines.contains { $0.contains("/rates?key=[redacted:API_SECRET]") }, lines.filter { $0.contains("key") }.joined(separator: "\n"))
    await session.close()
}

// MARK: - Fix data (REQ-017)

/// The answers the stand-in assistant gives Fix data, in order; none queued is a not-data answer.
private final class FixAnswers: @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [[String: Any]] = []
    func set(_ answers: [[String: Any]]) { lock.withLock { queue = answers } }
    func next() -> [String: Any] {
        lock.withLock {
            queue.isEmpty ? ["kind": "not_data", "summary": "Nothing to correct.", "codePointer": "", "changes": []] : queue.removeFirst()
        }
    }
}

private func fixAnswer(_ ids: [String], status: String = "editable", reason: String = "app.js reads LABELS[status]") -> [String: Any] {
    ["kind": "data", "summary": "The code knows editable and locked.", "codePointer": "",
     "changes": ids.map { ["entity": "bundles", "id": $0, "field": "status", "valueJSON": "\"\(status)\"", "reason": reason] }]
}

@MainActor
private func fixDataChecks() async {
    watchdog.reached("REQ-017 Fix data repairs the simulated data a page error came from")
    let fixPage = """
    <!doctype html><html><head><meta charset="utf-8"><title>Bundles</title></head><body>
    <ul id="list"></ul>
    <script>
    const LABELS = { editable: 'Editable', locked: 'Locked' };
    (async () => {
      const bundles = await (await fetch('/api/bundles')).json();
      document.getElementById('list').innerHTML = bundles.map(b => '<li>' + LABELS[b.status].toUpperCase() + '</li>').join('');
    })();
    </script></body></html>
    """
    // A page whose code knows two bundle statuses and fails on the simulated `draft` (the vivaa case, BUG-080). A top-level
    // constant would not exist yet when run() starts (main.swift initializes globals in order).
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-fix-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try? fixPage.write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    func bundle(_ id: Int, _ name: String, _ status: String = "draft") -> StudioJSON {
        .object(["id": .number(Double(id)), "name": .string(name), "status": .string(status)])
    }
    var env = StudioEnvironmentSpec()
    env.entities = [StudioEntity(name: "bundles", fields: [StudioField(name: "name", type: "string", required: true), StudioField(name: "status", type: "string")])]
    env.rules = [StudioRule(id: "list-bundles", method: "GET", path: "/api/bundles", operation: .list, entity: "bundles")]
    env.seed = ["bundles": [bundle(1, "One"), bundle(2, "Two"), bundle(3, "Three")]]
    env.map = StudioEnvironmentMap(status: .complete, appFolder: ".", inventoried: true)
    // This part checks the person's click; Studio's own repair is switched off for it (REQ-020 has its own checks below).
    env.autoRepair = false
    try? StudioStore.saveEnvironment(env, root: root)
    var mine = StudioScenario(id: "mine", name: "Mine", kind: .custom)
    mine.data = ["bundles": [bundle(1, "Mine one"), bundle(7, "Only mine")]]
    mine.contractFingerprint = StudioScenarioCompatibility.fingerprint(mine, spec: env)
    try? StudioStore.saveScenario(mine, root: root)

    let answers = FixAnswers()
    studioAssistant.answer = { request in
        if request.label == "ui-studio:fix-data" {
            return try CLICompletion.Result(text: "", structured: answers.next(), inputTokens: 10, outputTokens: 5, costUSD: 0)
        }
        return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
    }
    func fixRequests() -> [CLICompletion.Request] { studioAssistant.requests.filter { $0.label == "ui-studio:fix-data" } }
    let port = freePort()
    let session = StudioSession(root: root)
    session.start(WebAppTarget(folder: root, label: "bundles", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    check("REQ-017 the session opens", session.appURL != nil, "\(session.state) \(session.stateDetail)")
    func listText() async -> String {
        ((try? await session.call("return Array.from(document.querySelectorAll('#list li')).map(l => l.textContent).join(',');")) as? String) ?? ""
    }
    func environmentFile() -> String { (try? String(contentsOf: StudioStore.environmentURL(root), encoding: .utf8)) ?? "" }

    // AC1: the error is offered in the banner (fixableErrors) and on its row in the Log, and nothing runs without a click.
    let offered = await waitUntil(30) { !session.repair.fixableErrors.isEmpty }
    let error = session.repair.fixableErrors.first
    check("REQ-017 a page error caused by the simulated data is offered Fix data", offered && error?.key.contains("LABELS") == true, "\(session.repair.fixableErrors.map(\.key))")
    check("REQ-017 its row in the Log carries the action", session.sessionLog.entries.contains { $0.errorKey == error?.key && $0.kind == .page && $0.problem })
    try? await Task.sleep(nanoseconds: 1_000_000_000)
    check("REQ-017 with the automatic repair off nothing is sent to the assistant without a click", fixRequests().isEmpty)

    // AC3: an error that data did not cause changes nothing, and the same error is offered again.
    let seedBefore = session.spec.seed
    let fileBefore = environmentFile()
    answers.set([["kind": "not_data", "summary": "The label table has no entry for the status.", "codePointer": "index.html:9", "changes": []]])
    session.repair.fixData()
    _ = await waitUntil(120) { session.busy == nil }
    check("REQ-017 one call is made per click", fixRequests().count == 1, "\(fixRequests().count)")
    let first = fixRequests().first
    let prompt = first?.prompt ?? ""
    check("REQ-017 the assistant reads the project read-only, with a strict schema", first?.readableFolder?.standardizedFileURL.path == session.root.path
          && first?.jsonSchema != nil && first?.systemPrompt?.contains("You are read-only") == true && first?.allowWeb == false)
    check("REQ-017 the prompt has the error, the route, what the page was answered with and the records",
          prompt.contains("LABELS") && prompt.contains("Route: /") && prompt.contains("GET /api/bundles (rule list-bundles, list) → 200")
          && prompt.contains(#""status":"draft""#) && prompt.contains("- bundles (id field id, 3 records)") && prompt.contains(".markview/studio/environment.json"), prompt)
    check("REQ-017 a not-data answer changes nothing and points at the code", session.spec.seed == seedBefore && environmentFile() == fileBefore
          && session.notice?.contains("data did not cause this error") == true && session.notice?.contains("index.html:9") == true
          && session.notice?.contains("Nothing was changed") == true, session.notice ?? "nil")
    check("REQ-017 the error is still there, so Fix data is offered again", session.repair.fixableErrors.contains { $0.key == error?.key })

    // AC3 + guards: a refused answer is sent back once with its reasons; the corrected answer is applied.
    answers.set([fixAnswer(["404"]), fixAnswer(["1", "2", "3"])])
    session.repair.fixData()
    _ = await waitUntil(180) { session.busy == nil }
    let requests = fixRequests()
    check("REQ-017 a refused answer is asked for again once", requests.count == 3, "\(requests.count)")
    let retried = requests.last?.prompt ?? ""
    check("REQ-017 the second request names why the first was refused", retried.contains("Your previous corrections were refused") && retried.contains("id 404"), retried.suffix(400).description)

    // AC4: validated, saved in environment.json, logged, and the page reloads on the corrected data.
    check("REQ-017 the corrections are in the seed", session.spec.seed["bundles"]?.allSatisfy { $0["status"] == .string("editable") } == true
          && session.spec.seed["bundles"]?.map { $0["name"]?.stringValue ?? "" } == ["One", "Two", "Three"], "\(session.spec.seed)")
    let saved = await waitUntil(15) { environmentFile().contains("editable") && !environmentFile().contains("draft") }
    check("REQ-017 the corrected records are saved in .markview/studio/environment.json", saved, environmentFile().prefix(300).description)
    let logged = session.sessionLog.entries.map(\.text)
    check("REQ-017 the log says what was fixed and why", logged.contains("Fixed data: bundles.status draft → editable in 3 records")
          && logged.contains { $0.hasPrefix("Reason: app.js reads LABELS[status]") }, logged.suffix(12).joined(separator: "\n"))
    var shown = ""
    for _ in 0..<100 where shown != "EDITABLE,EDITABLE,EDITABLE" {
        shown = await listText()
        if shown != "EDITABLE,EDITABLE,EDITABLE" { try? await Task.sleep(nanoseconds: 200_000_000) }
    }
    check("REQ-017 the page reloads and shows the corrected data", shown == "EDITABLE,EDITABLE,EDITABLE", shown)
    check("REQ-017 the fixed error is not offered again", session.repair.fixableErrors.isEmpty, "\(session.repair.fixableErrors.map(\.key))")
    try? await Task.sleep(nanoseconds: 1_500_000_000)
    check("REQ-017 nothing more is sent without another click", fixRequests().count == 3, "\(fixRequests().count)")

    // A scenario with its own records: its record and the seed's are corrected, the scenario file is saved again.
    session.activate(mine)
    _ = await waitUntil(120) { session.busy == nil }
    let again = await waitUntil(30) { !session.repair.fixableErrors.isEmpty }
    check("REQ-017 the same error on another scenario's data is offered again", again && session.repair.fixableErrors.first?.key.contains("LABELS") == true)
    answers.set([fixAnswer(["1", "7"])])
    session.repair.fixData()
    _ = await waitUntil(180) { session.busy == nil }
    check("REQ-017 the scenario's own records are corrected", session.scenario.data?["bundles"]?.allSatisfy { $0["status"] == .string("editable") } == true
          && session.scenario.revision == 2, "\(String(describing: session.scenario.data)) \(session.scenario.revision)")
    let file = StudioStore.loadScenarios(root).first { $0.id == "mine" }
    check("REQ-017 the scenario file is saved with the corrected records", file?.data?["bundles"]?.allSatisfy { $0["status"] == .string("editable") } == true
          && file?.data?["bundles"]?.count == 2 && file?.revision == 2, "\(String(describing: file?.data))")
    shown = ""
    for _ in 0..<100 where shown != "EDITABLE,EDITABLE" {
        shown = await listText()
        if shown != "EDITABLE,EDITABLE" { try? await Task.sleep(nanoseconds: 200_000_000) }
    }
    check("REQ-017 the page shows the scenario's corrected records", shown == "EDITABLE,EDITABLE", shown)
    check("REQ-017 the seed of the other scenarios stays corrected too", session.spec.seed["bundles"]?.allSatisfy { $0["status"] == .string("editable") } == true)
    await session.close()
}

// MARK: - Automatic repair (REQ-020, DEC-013)

/// The page of the Fix data checks, with Studio's own repair on (the default): the error is repaired at open, shown with Undo, never
/// repeated, and what the person undid is not repaired again; an error the assistant judges not caused by data is asked about once.
/// DEC-015: an environment prepared before envelopes and state-following lists existed is reviewed once, and the page then works.
@MainActor
private func environmentReviewChecks() async {
    watchdog.reached("DEC-015 an environment prepared before envelopes existed is reviewed once and the page then works")
    let page = """
    <!doctype html><html><head><meta charset="utf-8"><title>Review</title></head><body>
    <ul id="list"></ul><div id="dialog"></div><button id="done">I'm done</button>
    <script>
    async function call(url, body) {
      const r = await fetch(url, body ? { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) } : {});
      const j = await r.json();
      if (!j.ok) throw new Error('envelope: ' + (j.error ? j.error.code : 'no ok'));
      return j.result;
    }
    async function load() {
      try {
        const items = await call('/api/items');
        document.getElementById('list').innerHTML = items.map(i => '<li>' + i.name + '</li>').join('');
        const pending = await call('/api/pending');
        document.getElementById('dialog').textContent = pending.length ? 'Pending: ' + pending.length : 'Clear';
      } catch (e) { document.getElementById('list').textContent = 'ERROR ' + e.message; }
    }
    document.getElementById('done').onclick = async () => {
      const pending = await call('/api/pending');
      if (pending.length) { await call('/api/pending/answer', { id: pending[0].id, answer: 'done' }); }
      await load();
    };
    load();
    </script></body></html>
    """
    let fm = FileManager.default
    func makeRoot(_ name: String, reviewed: Bool) -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-\(name)-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? page.write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        func record(_ id: Int, _ name: String) -> StudioJSON { .object(["id": .number(Double(id)), "name": .string(name)]) }
        func fixed(_ result: StudioJSON) -> StudioFixedResponse { StudioFixedResponse(status: 200, body: .object(["ok": .bool(true), "result": result])) }
        var env = StudioEnvironmentSpec()
        env.entities = [StudioEntity(name: "items", fields: [StudioField(name: "name", type: "string", required: true)])]
        var list = StudioRule(id: "list-items", method: "GET", path: "/api/items", operation: .list, entity: "items")
        list.envelope = #"{"ok":true,"result":{{data}}}"#
        env.rules = [list,
                     StudioRule(id: "pending-fixed", method: "GET", path: "/api/pending", operation: .respond,
                                response: fixed(.array([record(1, "Solve the CAPTCHA"), record(2, "Confirm the email")]))),
                     StudioRule(id: "answer-fixed", method: "POST", path: "/api/pending/answer", operation: .respond, response: fixed(.null))]
        env.seed = ["items": [record(1, "Atlas"), record(2, "Borealis")]]
        env.map = StudioEnvironmentMap(status: .complete, appFolder: ".", inventoried: true)
        env.prepareScreens = false
        if reviewed { env.envelopes = [] }
        try? StudioStore.saveEnvironment(env, root: root)
        return root
    }
    let answer: [String: Any] = [
        "unsupported": false, "reason": "", "assumptions": [],
        "entities": [["name": "pending", "idField": "id", "fields": [["name": "name", "type": "string", "required": false, "enumValues": [], "references": ""]]]],
        "records": [["entity": "pending", "json": #"[{"id":1,"name":"Solve the CAPTCHA"},{"id":2,"name":"Confirm the email"}]"#]],
        "rules": [["id": "pending-list", "method": "GET", "path": "/api/pending", "operation": "list", "entity": "pending", "envelope": "", "idParam": "",
                   "filters": [], "include": [], "responseStatus": 0, "responseBody": "", "evidence": [["kind": "contract", "detail": "the page lists them"]]],
                  ["id": "pending-answer", "method": "POST", "path": "/api/pending/answer", "operation": "delete", "entity": "pending", "envelope": "",
                   "idParam": "id", "filters": [], "include": [], "responseStatus": 0, "responseBody": "", "evidence": [["kind": "contract", "detail": "the dialog's button"]]]],
        "envelopes": [["prefix": "/api/", "resultKey": "result", "successFields": #"{"ok": true}"#, "failure": ""]],
        "replaces": ["pending-fixed", "answer-fixed"], "links": [], "notes": "The answers are wrapped in ok/result; the pending list is state.",
    ]
    let previous = studioAssistant.answer
    defer { studioAssistant.answer = previous }
    studioAssistant.answer = { request in
        if request.label == "ui-studio:review" { return try CLICompletion.Result(text: "", structured: answer, inputTokens: 10, outputTokens: 5, costUSD: 0.01) }
        return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
    }
    func reviews() -> [CLICompletion.Request] { studioAssistant.requests.filter { $0.label == "ui-studio:review" } }

    let root = makeRoot("review", reviewed: false)
    defer { try? fm.removeItem(at: root) }
    let before = reviews().count
    let port = freePort()
    let session = StudioSession(root: root)
    session.start(WebAppTarget(folder: root, label: "review", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    check("DEC-015 the session opens", session.appURL != nil, "\(session.state) \(session.stateDetail)")
    let reviewed = await waitUntil(120) { session.spec.envelopes != nil && session.busy == nil }
    check("DEC-015 the environment is reviewed once at open, with one assistant call", reviewed && reviews().count == before + 1,
          "\(reviews().count - before) \(session.sessionLog.entries.suffix(4).map(\.text).joined(separator: " | "))")
    let request = reviews().last
    check("DEC-015 the review is read-only and shows the rules and the fixed bodies", request?.allowWeb == false
          && request?.prompt.contains("pending-fixed") == true && request?.prompt.contains("[fixed: ") == true,
          String(request?.prompt.prefix(300) ?? "nil"))
    check("DEC-015 the review's work is in the environment: envelope, state, no fixed answers, cleaned template",
          session.spec.envelopes?.first?.prefix == "/api/" && session.spec.rules.contains { $0.id == "pending-answer" && $0.idParam == "id" }
            && !session.spec.rules.contains { $0.id == "pending-fixed" } && session.spec.rules.first { $0.id == "list-items" }?.envelope == nil,
          "\(session.spec.rules.map(\.id))")
    check("DEC-015 the log says what was reviewed", session.sessionLog.entries.contains { $0.text.hasPrefix("Reviewed how the application reads responses") },
          session.sessionLog.entries.suffix(5).map(\.text).joined(separator: " | "))
    func shown(_ id: String) async -> String { ((try? await session.call("return document.getElementById('\(id)').textContent;")) as? String) ?? "" }
    var list = ""
    for _ in 0..<100 where list != "AtlasBorealis" {
        list = await shown("list")
        if list != "AtlasBorealis" { try? await Task.sleep(nanoseconds: 200_000_000) }
    }
    check("DEC-015 the page that showed an envelope error lists the items", list == "AtlasBorealis", list)
    let dialog = await shown("dialog")
    check("DEC-015 the pending dialog shows both questions", dialog == "Pending: 2", dialog)
    _ = try? await session.call("document.getElementById('done').click(); return true;")
    var afterOne = ""
    for _ in 0..<50 where afterOne != "Pending: 1" {
        afterOne = await shown("dialog")
        if afterOne != "Pending: 1" { try? await Task.sleep(nanoseconds: 200_000_000) }
    }
    check("DEC-015 pressing I'm done removes that question", afterOne == "Pending: 1", afterOne)
    _ = try? await session.call("document.getElementById('done').click(); return true;")
    var cleared = ""
    for _ in 0..<50 where cleared != "Clear" {
        cleared = await shown("dialog")
        if cleared != "Clear" { try? await Task.sleep(nanoseconds: 200_000_000) }
    }
    check("DEC-015 the dialog is gone once every question is answered", cleared == "Clear", cleared)
    let saved = StudioStore.loadEnvironment(root)
    check("DEC-015 the review is saved with the project", saved?.envelopes?.count == 1 && saved?.rules.contains { $0.id == "pending-answer" } == true)
    await session.close()

    // Opened again: it is not asked again.
    let againPort = freePort()
    let again = StudioSession(root: root)
    again.start(WebAppTarget(folder: root, label: "review", command: "python3 -m http.server \(againPort) --bind 127.0.0.1", ports: [againPort]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(again.state) && again.busy == nil }
    try? await Task.sleep(nanoseconds: 4_000_000_000)
    check("DEC-015 a reviewed environment is not reviewed again", reviews().count == before + 1, "\(reviews().count - before)")
    await again.close()

    // An environment that says it was looked at ("none") is left alone, and so is one where the person turned the automation off.
    let seen = makeRoot("review-seen", reviewed: true)
    defer { try? fm.removeItem(at: seen) }
    let off = makeRoot("review-off", reviewed: false)
    defer { try? fm.removeItem(at: off) }
    var offSpec = StudioStore.loadEnvironment(off) ?? StudioEnvironmentSpec()
    offSpec.autoRepair = false
    try? StudioStore.saveEnvironment(offSpec, root: off)
    for folder in [seen, off] {
        let otherPort = freePort()
        let other = StudioSession(root: folder)
        other.start(WebAppTarget(folder: folder, label: "review", command: "python3 -m http.server \(otherPort) --bind 127.0.0.1", ports: [otherPort]))
        _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(other.state) && other.busy == nil }
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        await other.close()
    }
    check("DEC-015 an environment already looked at, or with automatic repair off, is not reviewed", reviews().count == before + 1, "\(reviews().count - before)")
}

@MainActor
private func autoRepairChecks() async {
    watchdog.reached("REQ-020 Studio repairs a page error caused by the simulated data by itself, with Undo")
    let fixPage = """
    <!doctype html><html><head><meta charset="utf-8"><title>Bundles</title></head><body>
    <ul id="list"></ul>
    <script>
    const LABELS = { editable: 'Editable', locked: 'Locked' };
    (async () => {
      const bundles = await (await fetch('/api/bundles')).json();
      document.getElementById('list').innerHTML = bundles.map(b => '<li>' + LABELS[b.status].toUpperCase() + '</li>').join('');
    })();
    </script></body></html>
    """
    let fm = FileManager.default
    func makeRoot(_ name: String, autoRepair: Bool? = nil) -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-\(name)-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? fixPage.write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        func bundle(_ id: Int, _ name: String) -> StudioJSON { .object(["id": .number(Double(id)), "name": .string(name), "status": .string("draft")]) }
        var env = StudioEnvironmentSpec()
        env.entities = [StudioEntity(name: "bundles", fields: [StudioField(name: "name", type: "string", required: true), StudioField(name: "status", type: "string")])]
        env.rules = [StudioRule(id: "list-bundles", method: "GET", path: "/api/bundles", operation: .list, entity: "bundles")]
        env.seed = ["bundles": [bundle(1, "One"), bundle(2, "Two"), bundle(3, "Three")]]
        env.map = StudioEnvironmentMap(status: .complete, appFolder: ".", inventoried: true)
        env.autoRepair = autoRepair
        try? StudioStore.saveEnvironment(env, root: root)
        return root
    }
    let answers = FixAnswers()
    let previous = studioAssistant.answer
    defer { studioAssistant.answer = previous }
    studioAssistant.answer = { request in
        if request.label == "ui-studio:fix-data" {
            return try CLICompletion.Result(text: "", structured: answers.next(), inputTokens: 10, outputTokens: 5, costUSD: 0)
        }
        return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
    }
    func fixRequests() -> [CLICompletion.Request] { studioAssistant.requests.filter { $0.label == "ui-studio:fix-data" } }

    // At open, with the answer the assistant gives for the vivaa case.
    let root = makeRoot("auto")
    defer { try? fm.removeItem(at: root) }
    func environmentFile() -> String { (try? String(contentsOf: StudioStore.environmentURL(root), encoding: .utf8)) ?? "" }
    answers.set([fixAnswer(["1", "2", "3"])])
    let before = fixRequests().count
    let port = freePort()
    let session = StudioSession(root: root)
    session.start(WebAppTarget(folder: root, label: "bundles", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    check("REQ-020 the session opens", session.appURL != nil, "\(session.state) \(session.stateDetail)")
    func listText() async -> String {
        ((try? await session.call("return Array.from(document.querySelectorAll('#list li')).map(l => l.textContent).join(',');")) as? String) ?? ""
    }
    let repaired = await waitUntil(180) { session.repair.repairUndo != nil && session.busy == nil }
    check("REQ-020 the error is repaired by itself, with one assistant call", repaired && fixRequests().count == before + 1, "\(fixRequests().count - before) \(session.notice ?? "nil")")
    check("REQ-020 the repair is marked automatic and says what it did",
          session.repair.repairUndo?.automatic == true && session.repair.repairUndo?.summary.contains("bundles.status") == true, session.repair.repairUndo?.summary ?? "nil")
    let logged = session.sessionLog.entries.map(\.text)
    check("REQ-020 the log says that Studio repaired it by itself",
          logged.contains { $0.hasPrefix("Repairing by itself:") } && logged.contains { $0.hasPrefix("Repaired by itself:") } && logged.contains("Fixed data: bundles.status draft → editable in 3 records"),
          logged.suffix(14).joined(separator: "\n"))
    var shown = ""
    for _ in 0..<100 where shown != "EDITABLE,EDITABLE,EDITABLE" {
        shown = await listText()
        if shown != "EDITABLE,EDITABLE,EDITABLE" { try? await Task.sleep(nanoseconds: 200_000_000) }
    }
    check("REQ-020 the page shows the repaired data", shown == "EDITABLE,EDITABLE,EDITABLE", shown)
    check("REQ-020 the repaired data is saved", environmentFile().contains("editable") && !environmentFile().contains("draft"))
    try? await Task.sleep(nanoseconds: 4_500_000_000)
    check("REQ-020 nothing is repeated once the page is clean", fixRequests().count == before + 1 && session.repair.fixableErrors.isEmpty, "\(fixRequests().count - before)")

    // Undo: the old values are back, the page shows the error again, and the person's decision stands.
    session.repair.undoRepair()
    _ = await waitUntil(120) { session.busy == nil }
    check("REQ-020 Undo writes the records back as they were", session.spec.seed["bundles"]?.allSatisfy { $0["status"] == .string("draft") } == true
          && environmentFile().contains("draft") && !environmentFile().contains("editable") && session.repair.repairUndo == nil, environmentFile().prefix(200).description)
    let erred = await waitUntil(30) { !session.repair.fixableErrors.isEmpty }
    check("REQ-020 the undone error is reported again by the page", erred)
    try? await Task.sleep(nanoseconds: 5_500_000_000)
    check("REQ-020 what the person undid is not repaired again by itself", fixRequests().count == before + 1, "\(fixRequests().count - before)")
    check("REQ-020 the Log still offers the click", session.repair.repairItems(automatic: false).contains { $0.kind == .dataError })

    // Fix problems is the click, and it repairs what the person asked for although Studio would not.
    answers.set([fixAnswer(["1", "2", "3"])])
    session.repair.fixProblems()
    _ = await waitUntil(180) { session.busy == nil && fixRequests().count == before + 2 }
    _ = await waitUntil(30) { session.repair.repairUndo != nil && session.busy == nil }
    check("REQ-019 Fix problems repairs the error on the click", fixRequests().count == before + 2 && session.repair.repairUndo?.automatic == false
          && session.spec.seed["bundles"]?.allSatisfy { $0["status"] == .string("editable") } == true, "\(fixRequests().count - before)")

    // The switch: off means nothing by itself, and the choice is saved with the project.
    session.setAutoRepair(false)
    let switchSaved = await waitUntil(15) { environmentFile().contains("\"autoRepair\" : false") }
    check("REQ-020 the switch is saved in the environment", session.spec.autoRepair == false && switchSaved, environmentFile().prefix(200).description)
    session.repair.undoRepair()
    _ = await waitUntil(120) { session.busy == nil }
    _ = await waitUntil(30) { !session.repair.fixableErrors.isEmpty }
    try? await Task.sleep(nanoseconds: 4_500_000_000)
    check("REQ-020 with the switch off nothing is repaired by itself", fixRequests().count == before + 2, "\(fixRequests().count - before)")
    await session.close()

    // An error the assistant judges not caused by data is asked about once, and says where to look.
    let second = makeRoot("notdata")
    defer { try? fm.removeItem(at: second) }
    answers.set([["kind": "not_data", "summary": "The label table has no entry for the status.", "codePointer": "index.html:9", "changes": []]])
    let askedBefore = fixRequests().count
    let secondPort = freePort()
    let other = StudioSession(root: second)
    other.start(WebAppTarget(folder: second, label: "bundles", command: "python3 -m http.server \(secondPort) --bind 127.0.0.1", ports: [secondPort]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(other.state) && other.busy == nil }
    let asked = await waitUntil(120) { fixRequests().count == askedBefore + 1 && other.busy == nil }
    check("REQ-020 an error is asked about once at open", asked, "\(fixRequests().count - askedBefore)")
    try? await Task.sleep(nanoseconds: 5_500_000_000)
    check("REQ-020 a not-data answer is never asked again by itself", fixRequests().count == askedBefore + 1, "\(fixRequests().count - askedBefore)")
    check("REQ-020 nothing was changed and no Undo is offered", other.repair.repairUndo == nil && other.spec.seed["bundles"]?.allSatisfy { $0["status"] == .string("draft") } == true)
    let key = other.sessionLog.entries.compactMap(\.errorKey).first ?? ""
    check("REQ-019 the Log marks the row as not caused by data", !key.isEmpty && other.repair.notDataKeys.contains(key)
          && StudioProblem.classify(kind: .page, problem: true, text: "runtimeError: x", errorKey: key, notData: other.repair.notDataKeys) == .notData, "\(other.repair.notDataKeys)")
    check("REQ-019 the click is still allowed", other.repair.repairItems(automatic: false).isEmpty == false || other.repair.fixableKeys.contains(key))
    await other.close()
}

/// A hash-routed application: moving between its screens changes only the fragment, which WebKit treats as a navigation inside the
/// same document. The page must still start again, or its requests are rejected as stale and the load never finishes.
@MainActor
private func hashRouteChecks() async {
    watchdog.reached("REQ-020 a hash-routed application starts a fresh page for every scenario")
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-hash-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try? """
        <!doctype html><html><head><meta charset="utf-8"><title>Hash</title></head><body>
        <p id="where"></p><p id="data">loading</p>
        <script>
        document.getElementById('where').textContent = location.hash;
        fetch('/api/items').then(r => r.json()).then(items => { document.getElementById('data').textContent = 'items:' + items.length; })
          .catch(e => { document.getElementById('data').textContent = 'failed:' + e.message; });
        </script></body></html>
        """.write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    var env = StudioEnvironmentSpec()
    env.entities = [StudioEntity(name: "items", fields: [StudioField(name: "name", type: "string")])]
    env.rules = [StudioRule(id: "list-items", method: "GET", path: "/api/items", operation: .list, entity: "items")]
    env.seed = ["items": [.object(["id": .number(1), "name": .string("a")]), .object(["id": .number(2), "name": .string("b")])]]
    env.map = StudioEnvironmentMap(status: .complete, appFolder: ".", inventoried: true)
    env.autoRepair = false
    try? StudioStore.saveEnvironment(env, root: root)
    func scenario(_ id: String, _ route: String) -> StudioScenario {
        var made = StudioScenario(id: id, name: id, kind: .custom)
        made.route = route
        made.contractFingerprint = StudioScenarioCompatibility.fingerprint(made, spec: env)
        try? StudioStore.saveScenario(made, root: root)
        return made
    }
    let attention = scenario("attention", "/#/attention")
    let accounts = scenario("accounts", "/#/accounts")
    let port = freePort()
    let session = StudioSession(root: root)
    session.start(WebAppTarget(folder: root, label: "hash", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    func page() async -> String {
        ((try? await session.call("return document.getElementById('where').textContent + '|' + document.getElementById('data').textContent;")) as? String) ?? ""
    }
    session.activate(attention)
    _ = await waitUntil(120) { session.busy == nil && session.scenario.id == "attention" }
    var shown = ""
    for _ in 0..<60 where shown != "#/attention|items:2" {
        shown = await page()
        if shown != "#/attention|items:2" { try? await Task.sleep(nanoseconds: 250_000_000) }
    }
    check("REQ-020 the first hash route loads and its request is answered", shown == "#/attention|items:2", shown)
    let generation = session.pageGeneration
    session.activate(accounts)
    _ = await waitUntil(120) { session.busy == nil && session.scenario.id == "accounts" }
    shown = ""
    for _ in 0..<60 where shown != "#/accounts|items:2" {
        shown = await page()
        if shown != "#/accounts|items:2" { try? await Task.sleep(nanoseconds: 250_000_000) }
    }
    check("REQ-020 another hash route starts the page again, so its script runs and its request is answered", shown == "#/accounts|items:2", shown)
    check("REQ-020 the new page has a new generation", session.pageGeneration > generation, "\(generation) → \(session.pageGeneration)")
    check("REQ-020 the session is ready, not waiting for a load that never finishes", session.state == .ready
          && !session.sessionLog.entries.contains { $0.text.contains("did not finish loading") }, "\(session.state) \(session.stateDetail)")
    check("REQ-020 the log says why an empty page was loaded first",
          session.sessionLog.entries.contains { $0.text.contains("differs from the page's only by its fragment") })
    check("REQ-019 no rejection of an earlier generation is counted as a problem",
          !session.sessionLog.entries.contains { $0.problem && $0.text.contains("of an earlier generation") })
    await session.close()
}

// MARK: - Main screens ready (REQ-021, DEC-014)

/// Counts the stand-in assistant's calls for the screens, and how many ran at once.
private final class ScreenCalls: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var listed = 0
    private(set) var prepared: [String] = []
    private(set) var running = 0
    private(set) var peak = 0
    func list() { lock.withLock { listed += 1 } }
    func begin(_ name: String) { lock.withLock { prepared.append(name); running += 1; peak = max(peak, running) } }
    func end() { lock.withLock { running -= 1 } }
}


private final class SignInCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var prompts: [String] = []
    func add(_ prompt: String) { lock.withLock { prompts.append(prompt) } }
    var all: [String] { lock.withLock { prompts } }
}

@MainActor
private func signInRepairChecks() async {
    watchdog.reached("REQ-020 a sign-in page nobody asked for is repaired by itself, through a signed-in scenario")
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-signin-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try? signInServer.write(to: root.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
    var env = StudioEnvironmentSpec()
    env.map = StudioEnvironmentMap(status: .complete, appFolder: ".", inventoried: true)
    env.prepareScreens = false
    try? StudioStore.saveEnvironment(env, root: root)
    let calls = SignInCalls()
    let previous = studioAssistant.answer
    defer { studioAssistant.answer = previous }
    studioAssistant.answer = { request in
        if request.label == "ui-studio:edit" {
            calls.add(request.prompt)
            let plan = contextPlan(name: "Signed in", steps: [["action": "type", "selector": "#email", "text": "test@example.com", "ms": 0],
                                                            ["action": "type", "selector": "#password", "text": "simulated", "ms": 0],
                                                            ["action": "click", "selector": "#go", "text": "", "ms": 0]],
                                   expectedPath: "/dashboard", expectedSelector: "#dash")
            return try CLICompletion.Result(text: "", structured: plan, inputTokens: 10, outputTokens: 5, costUSD: 0)
        }
        return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
    }
    func scenarioFiles() -> [String] {
        ((try? fm.contentsOfDirectory(atPath: StudioStore.scenariosFolder(root).path)) ?? []).filter { $0.hasSuffix(".json") }
    }
    let port = freePort()
    let session = StudioSession(root: root)
    let window = hostPageInvisibly(session)
    defer { window.orderOut(nil) }
    session.start(WebAppTarget(folder: root, label: "portal", command: "python3 server.py \(port)", ports: [port]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    check("REQ-020 the session opens on the sign-in page the application sent it to", session.appURL != nil, "\(session.state) \(session.stateDetail)")
    let repaired = await waitUntil(120) { scenarioFiles().count == 1 && session.busy == nil && session.scenario.name == "Signed in" }
    check("REQ-020 the sign-in is repaired by itself, with one assistant call", repaired && calls.all.count == 1, "\(calls.all.count) \(scenarioFiles())")
    check("REQ-020 the request names the sign-in page and asks for the application's own form",
          calls.all.first.map { $0.contains("/auth/login") && $0.contains("sign-in form") } == true, calls.all.first.map { String($0.prefix(160)) } ?? "none")
    var shown = ""
    for _ in 0..<40 where shown != "Dashboard" {
        shown = ((try? await session.call("return document.getElementById('dash') ? document.getElementById('dash').textContent : '';")) as? String) ?? ""
        if shown != "Dashboard" { try? await Task.sleep(nanoseconds: 250_000_000) }
    }
    check("REQ-020 the page after the sign-in is shown", shown == "Dashboard", shown)
    check("REQ-020 the sign-in is a saved scenario with the form's steps", session.savedScenarios.first { $0.name == "Signed in" }.map { $0.steps.count == 3 } == true)
    check("REQ-020 no sign-in page is offered any more", session.repair.signInWall == nil && !session.repair.repairItems(automatic: false).contains { $0.kind == .signInRedirect },
          "\(session.repair.signInWall ?? "nil")")
    try? await Task.sleep(nanoseconds: 4_500_000_000)
    check("REQ-020 nothing more is asked once the page is signed in", calls.all.count == 1, "\(calls.all.count)")
    check("REQ-020 the log says that Studio repaired the sign-in by itself", session.sessionLog.entries.contains { $0.text.hasPrefix("Repaired by itself") })

    // The next open replays the sign-in: the scenario the session ended on is the signed-in one.
    await session.close()
    let again = StudioSession(root: root)
    let secondWindow = hostPageInvisibly(again)
    defer { secondWindow.orderOut(nil) }
    let secondPort = freePort()
    again.start(WebAppTarget(folder: root, label: "portal", command: "python3 server.py \(secondPort)", ports: [secondPort]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(again.state) && again.busy == nil }
    var next = ""
    for _ in 0..<40 where next != "Dashboard" {
        next = ((try? await again.call("return document.getElementById('dash') ? document.getElementById('dash').textContent : '';")) as? String) ?? ""
        if next != "Dashboard" { try? await Task.sleep(nanoseconds: 250_000_000) }
    }
    check("REQ-020 the next open replays the saved sign-in and needs no assistant call", next == "Dashboard" && calls.all.count == 1, "\(next) \(calls.all.count)")
    await again.close()
}


/// REQ-021: a screen whose address has a placeholder (`/items/<id>`) cannot be reached by a scenario with no steps, so it is not saved as
/// prepared (found on a real project, where such a scenario never reached its page).
@MainActor
private func placeholderScreenChecks() async {
    watchdog.reached("REQ-021 a screen whose address has a placeholder is not saved as prepared")
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-placeholder-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try? "<!doctype html><html><head><meta charset=\"utf-8\"><title>Desk</title></head><body><div id=\"item\">Item</div></body></html>\n"
        .write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    var env = StudioEnvironmentSpec()
    env.map = StudioEnvironmentMap(status: .complete, appFolder: ".", inventoried: true)
    env.autoRepair = false
    try? StudioStore.saveEnvironment(env, root: root)
    let row: [String: Any] = ["name": "Item", "route": "/items/<id>", "selector": "#item", "description": "One item", "instructions": "Open it.",
                              "source": "index.html: item", "main": true]
    let previous = studioAssistant.answer
    defer { studioAssistant.answer = previous }
    studioAssistant.answer = { request in
        switch request.label {
        case "ui-studio:screens":
            return try CLICompletion.Result(text: "", structured: ["screens": [row], "notes": ""], inputTokens: 10, outputTokens: 5, costUSD: 0.01)
        case "ui-studio:screen":
            return try CLICompletion.Result(text: "", structured: contextPlan(name: "Item", expectedPath: "/items/<id>", expectedSelector: "#item"), inputTokens: 10, outputTokens: 5, costUSD: 0.02)
        default:
            return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
        }
    }
    let port = freePort()
    let session = StudioSession(root: root)
    session.start(WebAppTarget(folder: root, label: "desk", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    let tried = await waitUntil(120) { session.screenBook.entries.count == 1 && session.screenBook.entries.first?.status == .failed && session.screenWork == nil }
    let entry = session.screenBook.entries.first
    check("REQ-021 the screen is marked failed, not prepared", tried, "\(entry?.status.map(\.rawValue) ?? "nil")")
    check("REQ-021 the reason names the placeholder", entry?.failure?.contains("placeholder") == true, entry?.failure ?? "nil")
    let scenarios = ((try? fm.contentsOfDirectory(atPath: StudioStore.scenariosFolder(root).path)) ?? []).filter { $0.hasPrefix("screen-") }
    check("REQ-021 no scenario is saved for it", scenarios.isEmpty, "\(scenarios)")
    check("REQ-021 the menu offers it as failed, to be opened through the assistant", session.state(of: StudioScreen(name: "Item", route: "/items/<id>", selector: "#item", description: "One item", instructions: "Open it.", source: "index.html: item", main: true)) == .failed)
    await session.close()
}

@MainActor
private func screenPreparationChecks() async {
    watchdog.reached("REQ-021 the main screens are prepared ahead and open without the assistant")
    let fm = FileManager.default
    func makeRoot(_ name: String, prepareScreens: Bool? = nil) -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-\(name)-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? "<!doctype html><html><head><meta charset=\"utf-8\"><title>Desk</title></head><body><div id=\"home\">Home</div></body></html>\n"
            .write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try? "<!doctype html><html><head><meta charset=\"utf-8\"><title>Accounts</title></head><body><div id=\"accounts\">Accounts</div></body></html>\n"
            .write(to: root.appendingPathComponent("accounts.html"), atomically: true, encoding: .utf8)
        var env = StudioEnvironmentSpec()
        // A seed that breaks its own entity (a record without the required field), as the seed of a real project often does: that is a
        // problem of the environment, not a reason to distrust a scenario made just now, so the prepared screens must open all the same.
        env.entities = [StudioEntity(name: "items", fields: [StudioField(name: "name", type: "string", required: true)])]
        env.seed = ["items": [.object(["id": .number(1)])]]
        env.map = StudioEnvironmentMap(status: .complete, appFolder: ".", inventoried: true)
        env.autoRepair = false
        env.prepareScreens = prepareScreens
        try? StudioStore.saveEnvironment(env, root: root)
        return root
    }
    let calls = ScreenCalls()
    let rows: [[String: Any]] = [
        ["name": "Home", "route": "/index.html", "selector": "#home", "description": "The home screen", "instructions": "Open it.", "source": "index.html: home", "main": true],
        ["name": "Accounts", "route": "/accounts.html", "selector": "#accounts", "description": "The accounts list", "instructions": "Open it.", "source": "accounts.html: accounts", "main": true],
        ["name": "Ghost", "route": "/index.html", "selector": "#ghost", "description": "A screen no page shows", "instructions": "Open it.", "source": "index.html: ghost", "main": true],
        ["name": "About", "route": "/index.html", "selector": "#about", "description": "Not a main screen", "instructions": "Open it.", "source": "index.html: about", "main": false]]
    let previous = studioAssistant.answer
    defer { studioAssistant.answer = previous }
    studioAssistant.answer = { request in
        switch request.label {
        case "ui-studio:screens":
            calls.list()
            return try CLICompletion.Result(text: "", structured: ["screens": rows, "notes": ""], inputTokens: 10, outputTokens: 5, costUSD: 0.01)
        case "ui-studio:screen":
            let name = rows.compactMap { $0["name"] as? String }.first { request.prompt.contains("Show the application screen \"\($0)\"") } ?? "?"
            calls.begin(name)
            defer { calls.end() }
            try await Task.sleep(nanoseconds: 400_000_000)
            let row = rows.first { ($0["name"] as? String) == name }
            return try CLICompletion.Result(text: "", structured: contextPlan(name: name, expectedPath: row?["route"] as? String ?? "", expectedSelector: row?["selector"] as? String ?? ""),
                                        inputTokens: 10, outputTokens: 5, costUSD: 0.02)
        case "ui-studio:edit":
            return try CLICompletion.Result(text: "", structured: answerPlan("Nothing to change."), inputTokens: 1, outputTokens: 1, costUSD: 0)
        default:
            return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
        }
    }
    func requests(_ label: String) -> Int { studioAssistant.requests.filter { $0.label == label }.count }
    func screensFile(_ root: URL) -> StudioScreenBook? { StudioStore.loadScreenBook(root, appFolder: "") }

    let root = makeRoot("screens")
    defer { try? fm.removeItem(at: root) }
    let port = freePort()
    let session = StudioSession(root: root)
    let window = hostPageInvisibly(session)
    defer { window.orderOut(nil) }
    let baseID = session.scenario.id
    let listedBefore = requests("ui-studio:screens"), preparedBefore = requests("ui-studio:screen")
    session.start(WebAppTarget(folder: root, label: "desk", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    check("REQ-021 the session opens", session.appURL != nil, "\(session.state) \(session.stateDetail)")
    let generation = session.pageGeneration

    // Ahead of the click: the assistant lists the screens once and prepares each main one, side by side, without the page.
    let done = await waitUntil(240) { session.screenBook.entries.count == 4 && session.screenBook.main.allSatisfy { $0.status == .prepared } && session.screenWork == nil }
    check("REQ-021 the screens are listed and every main one is prepared in the background", done,
          session.screenBook.entries.map { "\($0.screen.name):\($0.status?.rawValue ?? "-")" }.joined(separator: " "))
    check("REQ-021 the list is asked for once and one call is made per main screen",
          requests("ui-studio:screens") == listedBefore + 1 && requests("ui-studio:screen") == preparedBefore + 3 && Set(calls.prepared) == ["Home", "Accounts", "Ghost"],
          "\(calls.prepared)")
    check("REQ-021 the screens are prepared side by side, never more than CLICompletion.sideBySide at once",
          calls.peak > 1 && calls.peak <= CLICompletion.sideBySide, "\(calls.peak)")
    check("REQ-021 preparing screens does not touch the page or the scenario", session.pageGeneration == generation && session.scenario.id == baseID && session.busy == nil,
          "\(generation) → \(session.pageGeneration) \(session.scenario.id)")
    check("REQ-021 the screen that is not main is not prepared", session.screenBook.entries.first { $0.screen.name == "About" }?.status == nil)
    let saved = await waitUntil(15) { screensFile(root)?.entries.count == 4 && screensFile(root)?.main.allSatisfy { $0.status == .prepared } == true }
    check("REQ-021 the list and its statuses are saved in .markview/studio/screens.json", saved, "\(String(describing: screensFile(root)?.entries.map(\.status)))")
    let homeEntry = session.screenBook.entries.first { $0.screen.name == "Home" }
    let homeScenario = session.savedScenarios.first { $0.id == homeEntry?.scenarioID }
    check("REQ-021 each prepared screen is an ordinary saved scenario with its destination",
          homeScenario?.route == "/index.html" && homeScenario?.expectedPath == "/index.html" && homeScenario?.expectedSelector == "#home"
            && homeScenario?.id.hasPrefix("screen-home-") == true && homeScenario?.kind == .custom, "\(String(describing: homeScenario?.route)) \(String(describing: homeScenario?.id))")
    check("REQ-021 the menu says prepared", session.screens.map { session.state(of: $0) } == [.prepared, .prepared, .prepared, .notPrepared])

    // The click: no assistant, the page proves the scenario, and the screen is then ready.
    let accounts = session.screens[1]
    let beforeClick = studioAssistant.requests.count
    session.openScreen(accounts)
    _ = await waitUntil(120) { session.busy == nil && session.screenBook.entry(for: accounts)?.status == .verified }
    let shown = (try? await session.call("return !!document.querySelector('#accounts');")) as? Bool
    check("REQ-021 a prepared screen opens on the page without the assistant", studioAssistant.requests.count == beforeClick && shown == true,
          "\(studioAssistant.requests.count - beforeClick) new requests, shown \(String(describing: shown))")
    check("REQ-021 the opened scenario is the screen's own and the screen is ready", session.scenario.id == session.screenBook.entry(for: accounts)?.scenarioID
          && session.state(of: accounts) == .ready)
    let verified = await waitUntil(15) { screensFile(root)?.entries.first { $0.screen.name == "Accounts" }?.status == .verified }
    check("REQ-021 the verification is saved", verified)

    // A prepared scenario that does not reach its screen falls back to the assistant's own path and says so.
    let ghost = session.screens[2]
    let editsBefore = requests("ui-studio:edit")
    session.openScreen(ghost)
    _ = await waitUntil(180) { session.busy == nil && requests("ui-studio:edit") > editsBefore }
    _ = await waitUntil(60) { session.busy == nil }
    check("REQ-021 a prepared scenario that does not reach its screen is opened through the assistant instead", requests("ui-studio:edit") > editsBefore
          && session.sessionLog.entries.contains { $0.problem && $0.text.contains("did not reach the screen") },
          session.sessionLog.entries.suffix(6).map(\.text).joined(separator: "\n"))
    check("REQ-021 a screen that never reached its page is not marked ready", session.state(of: ghost) != .ready)

    // A changed source file asks for a new preparation; a restart keeps the list and asks for nothing.
    try? "<!doctype html><html><head><meta charset=\"utf-8\"><title>Desk</title></head><body><div id=\"home\">Home v2</div></body></html>\n"
        .write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    await session.refreshScreenHashes()
    check("REQ-021 a changed source file makes the screens made from it need a refresh",
          session.state(of: session.screens[0]) == .needsRefresh && session.state(of: session.screens[1]) == .ready, "\(session.screens.map { session.state(of: $0).rawValue })")
    await session.close()

    let again = StudioSession(root: root)
    let secondPort = freePort()
    let listedAfter = requests("ui-studio:screens")
    again.start(WebAppTarget(folder: root, label: "desk", command: "python3 -m http.server \(secondPort) --bind 127.0.0.1", ports: [secondPort]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(again.state) && again.busy == nil }
    check("REQ-021 a new session starts with the saved list and its statuses", again.screenBook.entries.count == 4 && again.screenBook.discovered != nil
          && again.screenBook.entry(for: again.screens[1])?.status == .verified, again.screenBook.entries.map { "\($0.screen.name):\($0.status?.rawValue ?? "-")" }.joined(separator: " "))
    _ = await waitUntil(240) { again.screenWork == nil && again.preparingScreens.isEmpty && again.screenTask == nil && again.state(of: again.screens[0]) != .needsRefresh }
    check("REQ-021 the list is not asked for again, and only the screen whose source changed is prepared again",
          requests("ui-studio:screens") == listedAfter && calls.prepared.filter { $0 == "Home" }.count == 2 && calls.prepared.filter { $0 == "Accounts" }.count == 1,
          "\(calls.prepared)")
    await again.close()

    // The switch: off means the assistant is not asked for anything ahead.
    let quiet = makeRoot("screens-off", prepareScreens: false)
    defer { try? fm.removeItem(at: quiet) }
    let quietPort = freePort()
    let off = StudioSession(root: quiet)
    let listedBeforeOff = requests("ui-studio:screens")
    off.start(WebAppTarget(folder: quiet, label: "desk", command: "python3 -m http.server \(quietPort) --bind 127.0.0.1", ports: [quietPort]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(off.state) && off.busy == nil }
    try? await Task.sleep(nanoseconds: 4_500_000_000)
    check("REQ-021 with the switch off nothing is listed or prepared ahead", requests("ui-studio:screens") == listedBeforeOff && off.screens.isEmpty && off.screenWork == nil)
    await off.close()
}

/// What the stand-in assistant saw of screen requests that may run side by side: the screen of each (by its element), in the order
/// they started and answered, and how many ran at once; `release` lets a request the test holds answer.
private final class SideBySideScreenCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var startedSelectors: [String] = []
    private var answeredSelectors: [String] = []
    private var runningCount = 0
    private var peakCount = 0
    private var releasedFlag = false
    var started: [String] { lock.withLock { startedSelectors } }
    var answered: [String] { lock.withLock { answeredSelectors } }
    var running: Int { lock.withLock { runningCount } }
    var peak: Int { lock.withLock { peakCount } }
    var released: Bool { lock.withLock { releasedFlag } }
    func release() { lock.withLock { releasedFlag = true } }
    func begin(_ selector: String) {
        lock.withLock {
            startedSelectors.append(selector)
            runningCount += 1
            peakCount = max(peakCount, runningCount)
        }
    }
    func answer(_ selector: String) { lock.withLock { answeredSelectors.append(selector) } }
    func end() { lock.withLock { runningCount -= 1 } }
}

/// REQ-021: the main screens are prepared side by side, `CLICompletion.sideBySide` requests at a time, by the background work and by the
/// menu's Prepare Main Screens alike. The answers are saved in the list's order, so the second of two screens named Home is saved as
/// "Home 2" though it answered first; an answer that waits for its turn while a source file changes is not saved; Cancel while
/// requests run starts no other request and marks nothing.
@MainActor
private func sideBySideScreenChecks() async {
    watchdog.reached("REQ-021 the main screens are prepared side by side and saved in the list's order")
    let fm = FileManager.default
    func makeRoot(_ name: String, prepareScreens: Bool? = nil) -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-\(name)-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? "<!doctype html><html><head><meta charset=\"utf-8\"><title>Desk</title></head><body><div id=\"home\">Home</div></body></html>\n"
            .write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        var env = StudioEnvironmentSpec()
        env.map = StudioEnvironmentMap(status: .complete, appFolder: ".", inventoried: true)
        env.autoRepair = false
        env.prepareScreens = prepareScreens
        try? StudioStore.saveEnvironment(env, root: root)
        return root
    }
    // Two main screens share a name and differ by their element, which tells their requests apart.
    let rows: [[String: Any]] = [
        ["name": "Home", "route": "/index.html", "selector": "#home", "description": "The home screen", "instructions": "Open it.", "source": "index.html: home", "main": true],
        ["name": "Home", "route": "/index.html", "selector": "#home-empty", "description": "The home screen with nothing in it", "instructions": "Open it.", "source": "index.html: home", "main": true],
        ["name": "Accounts", "route": "/accounts.html", "selector": "#accounts", "description": "The accounts list", "instructions": "Open it.", "source": "index.html: accounts", "main": true],
        ["name": "Reports", "route": "/reports.html", "selector": "#reports", "description": "The reports", "instructions": "Open it.", "source": "index.html: reports", "main": true],
        ["name": "Settings", "route": "/settings.html", "selector": "#settings", "description": "The settings", "instructions": "Open it.", "source": "index.html: settings", "main": true]]
    let selectors = rows.compactMap { $0["selector"] as? String }
    let previous = studioAssistant.answer
    defer { studioAssistant.answer = previous }
    func requests() -> Int { studioAssistant.requests.filter { $0.label == "ui-studio:screen" }.count }

    // In the background: every slot is taken before a request answers, and later screens answer first.
    let calls = SideBySideScreenCalls()
    studioAssistant.answer = { request in
        switch request.label {
        case "ui-studio:screens":
            return try CLICompletion.Result(text: "", structured: ["screens": rows, "notes": ""], inputTokens: 10, outputTokens: 5, costUSD: 0.01)
        case "ui-studio:screen":
            let position = selectors.firstIndex { request.prompt.contains("visible screen-specific element: \($0).\n") } ?? 0
            let selector = selectors[position]
            calls.begin(selector)
            defer { calls.end() }
            let deadline = Date().addingTimeInterval(3)
            while Date() < deadline, calls.running < CLICompletion.sideBySide, calls.started.count < selectors.count {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            try await Task.sleep(nanoseconds: UInt64(selectors.count - 1 - position) * 200_000_000)
            calls.answer(selector)
            let row = rows[position]
            let plan = contextPlan(name: row["name"] as? String ?? "", expectedPath: row["route"] as? String ?? "", expectedSelector: selector)
            return try CLICompletion.Result(text: "", structured: plan, inputTokens: 10, outputTokens: 5, costUSD: 0.02)
        default:
            return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
        }
    }
    let root = makeRoot("screens-side-by-side")
    defer { try? fm.removeItem(at: root) }
    let session = StudioSession(root: root)
    let window = hostPageInvisibly(session)
    defer { window.orderOut(nil) }
    let port = freePort()
    let preparedBefore = requests()
    session.start(WebAppTarget(folder: root, label: "desk", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    check("REQ-021 the session opens", session.appURL != nil, "\(session.state) \(session.stateDetail)")
    let done = await waitUntil(120) {
        session.screenBook.entries.count == rows.count && session.screenBook.main.allSatisfy { $0.status == .prepared }
            && session.screenWork == nil && session.screenTask == nil
    }
    check("REQ-021 every main screen is prepared in the background, and the banner is gone", done && session.preparingScreens.isEmpty,
          session.screenBook.entries.map { "\($0.screen.selector):\($0.status?.rawValue ?? "-")" }.joined(separator: " "))
    check("REQ-021 one request is made per main screen", requests() == preparedBefore + rows.count && calls.started.sorted() == selectors.sorted(), "\(calls.started)")
    check("REQ-021 the screens are prepared CLICompletion.sideBySide at a time", calls.peak == CLICompletion.sideBySide, "\(calls.peak)")
    let firstHome = calls.answered.firstIndex(of: "#home") ?? -1, secondHome = calls.answered.firstIndex(of: "#home-empty") ?? -1
    check("REQ-021 the second Home answered before the first", secondHome >= 0 && firstHome > secondHome, "\(calls.answered)")
    func savedName(_ selector: String) -> String? {
        let entry = session.screenBook.entries.first { $0.screen.selector == selector }
        return session.savedScenarios.first { $0.id == entry?.scenarioID }?.name
    }
    check("REQ-021 the answers are saved in the list's order: the first Home is Home, the second Home 2",
          savedName("#home") == "Home" && savedName("#home-empty") == "Home 2",
          "\(String(describing: savedName("#home"))) \(String(describing: savedName("#home-empty")))")
    let marker = " is prepared as the scenario "
    let savedLines = session.sessionLog.entries.map(\.text).filter { $0.hasPrefix("The screen ") && $0.contains(marker) }
    let savedNames = savedLines.compactMap { $0.components(separatedBy: marker).last }
    check("REQ-021 the screens are saved, and logged, in the list's order", savedNames == ["Home", "Home 2", "Accounts", "Reports", "Settings"],
          savedLines.joined(separator: "\n"))
    await session.close()

    // An answer that waits for the screens before it is checked against the project's files when it is saved: Reports answers at once,
    // a source file changes while Accounts, before it in the list, is still asked, so Reports must not be saved as prepared.
    let pair = [rows[2], rows[3]]
    let late = SideBySideScreenCalls()
    studioAssistant.answer = { request in
        switch request.label {
        case "ui-studio:screens":
            return try CLICompletion.Result(text: "", structured: ["screens": pair, "notes": ""], inputTokens: 10, outputTokens: 5, costUSD: 0.01)
        case "ui-studio:screen":
            let selector = ["#accounts", "#reports"].first { request.prompt.contains("visible screen-specific element: \($0).\n") } ?? "?"
            late.begin(selector)
            defer { late.end() }
            let deadline = Date().addingTimeInterval(30)
            while selector == "#accounts", !late.released, Date() < deadline {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            late.answer(selector)
            let row = pair.first { ($0["selector"] as? String) == selector } ?? pair[0]
            let plan = contextPlan(name: row["name"] as? String ?? "", expectedPath: row["route"] as? String ?? "", expectedSelector: selector)
            return try CLICompletion.Result(text: "", structured: plan, inputTokens: 10, outputTokens: 5, costUSD: 0.02)
        default:
            return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
        }
    }
    let changing = makeRoot("screens-late-change")
    defer { try? fm.removeItem(at: changing) }
    let waiting = StudioSession(root: changing)
    let waitingWindow = hostPageInvisibly(waiting)
    defer { waitingWindow.orderOut(nil) }
    let waitingPort = freePort()
    waiting.start(WebAppTarget(folder: changing, label: "desk", command: "python3 -m http.server \(waitingPort) --bind 127.0.0.1", ports: [waitingPort]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(waiting.state) && waiting.busy == nil }
    let reportsAnswered = await waitUntil(60) { late.answered == ["#reports"] && late.running == 1 }
    // Time for the answer to be read and to wait for its turn.
    try? await Task.sleep(nanoseconds: 1_000_000_000)
    try? "<!doctype html><html><head><meta charset=\"utf-8\"><title>Desk</title></head><body><div id=\"home\">Home v2</div></body></html>\n"
        .write(to: changing.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    late.release()
    let settled = await waitUntil(60) {
        waiting.screenBook.entries.count == 2 && waiting.screenBook.entries.allSatisfy { $0.status != nil }
            && waiting.screenWork == nil && waiting.screenTask == nil
    }
    let reports = waiting.screenBook.entries.first { $0.screen.selector == "#reports" }
    let reportsFiles = ((try? fm.contentsOfDirectory(atPath: StudioStore.scenariosFolder(changing).path)) ?? []).filter { $0.hasPrefix("screen-reports-") }
    check("REQ-021 an answer that waited while a source file changed is marked failed with that reason, not prepared",
          reportsAnswered && settled && reports?.status == .failed && reports?.failure?.contains("files changed while the assistant worked") == true
            && reportsFiles.isEmpty,
          waiting.screenBook.entries.map { "\($0.screen.selector):\($0.status?.rawValue ?? "-"):\($0.failure ?? "")" }.joined(separator: " "))
    await waiting.close()

    // The menu's Prepare Main Screens runs side by side too; Cancel while its requests run starts no other and marks nothing.
    let held = SideBySideScreenCalls()
    studioAssistant.answer = { request in
        switch request.label {
        case "ui-studio:screens":
            return try CLICompletion.Result(text: "", structured: ["screens": rows, "notes": ""], inputTokens: 10, outputTokens: 5, costUSD: 0.01)
        case "ui-studio:screen":
            let selector = selectors.first { request.prompt.contains("visible screen-specific element: \($0).\n") } ?? "?"
            held.begin(selector)
            defer { held.end() }
            // Held until Cancel stops it.
            try await Task.sleep(nanoseconds: 60_000_000_000)
            return try CLICompletion.Result(text: "", structured: contextPlan(name: "Late", expectedSelector: selector), inputTokens: 10, outputTokens: 5, costUSD: 0.02)
        default:
            return try CLICompletion.Result(text: "", structured: ["rules": [], "assumptions": []], inputTokens: 1, outputTokens: 1, costUSD: 0)
        }
    }
    let quiet = makeRoot("screens-cancel", prepareScreens: false)
    defer { try? fm.removeItem(at: quiet) }
    let menu = StudioSession(root: quiet)
    let menuWindow = hostPageInvisibly(menu)
    defer { menuWindow.orderOut(nil) }
    let menuPort = freePort()
    menu.start(WebAppTarget(folder: quiet, label: "desk", command: "python3 -m http.server \(menuPort) --bind 127.0.0.1", ports: [menuPort]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(menu.state) && menu.busy == nil }
    menu.discoverScreens()
    let listed = await waitUntil(60) { menu.screens.count == rows.count && menu.busy == nil }
    check("REQ-021 with the switch off the screens are listed on request and nothing is prepared ahead", listed && held.started.isEmpty && menu.screenWork == nil,
          "\(menu.screens.count) \(held.started)")
    menu.prepareMainScreens()
    let full = await waitUntil(15) { held.running == CLICompletion.sideBySide }
    // Time for a request beyond the limit to show.
    try? await Task.sleep(nanoseconds: 500_000_000)
    check("REQ-021 Prepare Main Screens asks CLICompletion.sideBySide screens at once and no more", full && held.started.count == CLICompletion.sideBySide
          && held.peak == CLICompletion.sideBySide && menu.preparingScreens.count == CLICompletion.sideBySide && menu.screenWork != nil,
          "\(held.started) peak \(held.peak) preparing \(menu.preparingScreens.count)")
    menu.cancelScreenWork()
    let stopped = await waitUntil(15) { held.running == 0 }
    // Time for a request started by a slot that Cancel freed to show.
    try? await Task.sleep(nanoseconds: 1_000_000_000)
    check("REQ-021 Cancel stops the requests that run and starts no other", stopped && held.started.count == CLICompletion.sideBySide, "\(held.started)")
    let scenarioFiles = ((try? fm.contentsOfDirectory(atPath: StudioStore.scenariosFolder(quiet).path)) ?? []).filter { $0.hasPrefix("screen-") }
    check("REQ-021 a cancelled preparation marks no screen failed and saves no scenario",
          menu.screenBook.entries.allSatisfy { $0.status == nil } && scenarioFiles.isEmpty
            && !menu.sessionLog.entries.contains { $0.text.contains("was not prepared") },
          menu.screenBook.entries.map { $0.status?.rawValue ?? "-" }.joined(separator: " ") + " \(scenarioFiles)")
    check("REQ-021 Cancel clears the banner, the screens being prepared and the task",
          menu.preparingScreens.isEmpty && menu.screenWork == nil && menu.screenTask == nil,
          "\(menu.preparingScreens) \(String(describing: menu.screenWork))")
    await menu.close()
}

// MARK: - Electron preload bridge (REQ-016)

/// An Electron renderer in a real session: its completed map of version 1 is extended with the preload bridge (only the
/// new endpoints are prepared), a bridge call the map did not list is prepared like an unknown request, and a callback the
/// page registered before its channel existed gets the record a later save writes.
@MainActor
private func ipcSessionChecks() async {
    watchdog.reached("REQ-016 an older map of an Electron renderer is extended with its preload bridge")
    let fm = FileManager.default
    let previousAnswer = studioAssistant.answer
    defer {
        studioAssistant.mapAnswer = nil
        studioAssistant.answer = previousAnswer
    }
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-ipc-\(UUID().uuidString)").resolvingSymlinksInPath()
    let web = root.appendingPathComponent("web")
    try? fm.createDirectory(at: web.appendingPathComponent("src"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try? "<!doctype html><html><head><meta charset=\"utf-8\"><title>Desk</title></head><body><p id=\"desk\">Desk</p></body></html>\n"
        .write(to: web.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    try? """
        import { contextBridge, ipcRenderer } from 'electron'
        contextBridge.exposeInMainWorld('desk', {
          settings: {
            getDocument: () => ipcRenderer.invoke('settings:get-document'),
            saveDocument: (doc) => ipcRenderer.invoke('settings:save-document', doc),
            getBrokers: () => ipcRenderer.invoke('settings:get-brokers'),
            onDocumentApplied: (cb) => { const h = (_e, d) => cb(d); ipcRenderer.on('settings:document-applied', h); return () => ipcRenderer.removeListener('settings:document-applied', h) },
          },
        })

        """.write(to: web.appendingPathComponent("src/preload.js"), atomically: true, encoding: .utf8)
    // The map made before REQ-016: complete, without a version, its group and rule kept.
    var spec = StudioEnvironmentSpec()
    spec.rules = [StudioRule(id: "session", method: "GET", path: "/api/session", operation: .respond,
                             response: StudioFixedResponse(status: 200, body: .object(["user": .string("Dana")])))]
    spec.map = StudioEnvironmentMap(status: .complete, appFolder: "web", inventoried: true, inventoryAttempts: 1,
                                    services: [StudioMapService(name: "app", address: "")],
                                    groups: [StudioMapGroup(id: "app/session", service: "app", resource: "session",
                                                            endpoints: [StudioMapEndpoint(method: "GET", path: "/api/session", resource: "session")],
                                                            status: .done, rules: ["session"])],
                                    version: 1)
    try? StudioStore.saveEnvironment(spec, root: root)

    let brokers = #"[{"id":"b1","name":"Alpaca"},{"id":"b2","name":"Tastytrade"}]"#
    studioAssistant.mapAnswer = { request in
        let structured: [String: Any]
        switch request.label {
        case "ui-studio:map":
            structured = ["services": [["name": "app", "baseURL": "", "variable": "", "side": "browser"],
                                       ["name": "electron-ipc", "baseURL": "http://electron.ipc", "variable": "", "side": "browser"]],
                          "endpoints": [["service": "app", "resource": "session", "method": "GET", "path": "/api/session", "callSite": "web/app.js:1", "side": "browser"],
                                        ["service": "electron-ipc", "resource": "brokers", "method": "GET", "path": "/desk/settings/getBrokers",
                                         "callSite": "web/src/preload.js:6", "side": "browser"]],
                          "notes": ["onDocumentApplied(cb) is a subscription"], "userRoles": ["names": [], "ordinary": ""]]
        case "ui-studio:map-group":
            structured = ["entities": [["name": "brokers", "idField": "id", "fields": [["name": "name", "type": "string", "required": true,
                                                                                         "enumValues": [], "references": ""]]]],
                          "records": [["entity": "brokers", "json": brokers]],
                          "rules": [["id": "get-brokers", "method": "GET", "path": "http://electron.ipc/desk/settings/getBrokers", "operation": "list",
                                     "entity": "brokers", "envelope": "", "filters": [], "include": [], "responseStatus": 200, "responseBody": "",
                                     "evidence": [["kind": "contract", "detail": "ipcMain.handle('settings:get-brokers')"]]]],
                          "unsupported": false, "reason": "", "assumptions": []]
        default:
            structured = ["json": "[]", "assumptions": []]
        }
        return try CLICompletion.Result(text: "", structured: structured, inputTokens: 10, outputTokens: 5, costUSD: 0)
    }
    studioAssistant.answer = { request in
        var structured: [String: Any] = ["rules": [], "assumptions": [], "channels": "[]", "graphql": "[]"]
        if request.prompt.contains("seen by MarkView UI Studio: GET http://electron.ipc/desk/settings/getDocument") {
            structured["rules"] = [["id": "get-document", "method": "GET", "path": "http://electron.ipc/desk/settings/getDocument", "operation": "respond",
                                    "responseStatus": 200, "responseBody": #"{"theme":"dark"}"#,
                                    "evidence": [["kind": "contract", "detail": "ipcMain.handle('settings:get-document')"]]]]
        } else if request.prompt.contains("seen by MarkView UI Studio: PUT http://electron.ipc/desk/settings/saveDocument") {
            structured["entities"] = [["name": "documents", "idField": "id", "fields": [["name": "theme", "type": "string", "required": false,
                                                                                          "enumValues": [], "references": ""]]]]
            structured["rules"] = [["id": "save-document", "method": "PUT", "path": "http://electron.ipc/desk/settings/saveDocument", "operation": "create",
                                    "entity": "documents", "evidence": [["kind": "contract", "detail": "ipcMain.handle('settings:save-document')"]]]]
            structured["channels"] = #"[{"id":"document-applied","path":"http://electron.ipc/desk/settings/onDocumentApplied","protocol":"raw","links":[{"entity":"documents","on":["create"],"message":{"data":"{{record}}"}}],"evidence":[{"kind":"contract","detail":"webContents.send('settings:document-applied')"}]}]"#
        }
        return try CLICompletion.Result(text: "", structured: structured, inputTokens: 10, outputTokens: 5, costUSD: 0)
    }

    let mapsBefore = studioAssistant.mapRequests.count
    let preparesBefore = studioAssistant.requests.count
    let session = StudioSession(root: root)
    let port = freePort()
    session.start(WebAppTarget(folder: web, label: "desk (web only)", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port],
                               isElectron: true))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    check("REQ-016 the Electron renderer's session opens", session.appURL != nil, "\(session.state) \(session.stateDetail)")
    _ = await waitUntil(60) { session.mapping.map?.status == .complete && !session.mapping.isRunning }
    let maps = studioAssistant.mapRequests.dropFirst(mapsBefore)
    let inventory = maps.filter { $0.label == "ui-studio:map" }
    let groupCalls = maps.filter { $0.label == "ui-studio:map-group" }
    check("REQ-016 a completed map of version 1 is inventoried again, asking for the preload bridge",
          inventory.count == 1 && inventory.first?.prompt.contains("This is an Electron renderer") == true
          && inventory.first?.systemPrompt?.contains("`electron-ipc`") == true, "\(inventory.count) inventories")
    let map = session.mapping.map
    check("REQ-016 the extended map keeps its old group and prepares only the bridge's new endpoints",
          map?.version == StudioEnvironmentMap.currentVersion && map?.groups.map(\.id) == ["app/session", "electron-ipc/brokers"]
          && map?.groups.allSatisfy { $0.status == .done } == true && groupCalls.count == 1
          && groupCalls.first?.prompt.contains("http://electron.ipc/desk/settings/getBrokers") == true
          && session.spec.rules.contains { $0.id == "session" } && session.spec.rules.contains { $0.id == "get-brokers" },
          "\(map?.groups.map { "\($0.id) \($0.status)" } ?? []) \(groupCalls.count) group calls")
    _ = await waitUntil(5) { StudioStore.loadEnvironment(root)?.map?.version == StudioEnvironmentMap.currentVersion }
    check("REQ-016 the extended map is saved with the current version", StudioStore.loadEnvironment(root)?.map?.version == StudioEnvironmentMap.currentVersion)

    watchdog.reached("REQ-016 bridge calls in the session")
    func text(_ script: String) async -> String { ((try? await session.call(script)) as? String) ?? "nil" }
    let listed = await text("return (await window.desk.settings.getBrokers()).map(b => b.name).join(',');")
    check("REQ-016 a bridge method the map prepared is answered by its rule without a preparation",
          listed == "Alpaca,Tastytrade" && studioAssistant.requests.dropFirst(preparesBefore).filter { $0.label == "ui-studio:prepare" }.isEmpty, listed)
    let document = await text("return JSON.stringify(await window.desk.settings.getDocument());")
    let prepares = studioAssistant.requests.dropFirst(preparesBefore).filter { $0.label == "ui-studio:prepare" }
    check("REQ-016 an unknown bridge call is prepared like an unknown request, then answered", document == #"{"theme":"dark"}"#
          && prepares.count == 1 && prepares.first?.prompt.contains("Unknown request seen by MarkView UI Studio: GET http://electron.ipc/desk/settings/getDocument") == true
          && prepares.first?.prompt.contains("A call of the Electron preload bridge") == true
          && prepares.first?.prompt.contains(StudioIPC.argumentsHeader + ": []") == true
          && prepares.first?.systemPrompt?.contains("ipcMain.handle") == true, document + " " + (prepares.first.map { String($0.prompt.prefix(400)) } ?? "no prompt"))
    let again = await text("return JSON.stringify(await window.desk.settings.getDocument());")
    check("REQ-016 the prepared bridge method serves later calls without the model", again == document
          && studioAssistant.requests.dropFirst(preparesBefore).filter { $0.label == "ui-studio:prepare" }.count == 1)
    check("REQ-016 the bridge's calls are in the request log", session.requests.contains { $0.url == "http://electron.ipc/desk/settings/getDocument"
          && $0.outcome == "simulated" && $0.status == 200 })

    let subscribed = await text("""
        window.__applied = [];
        window.__off = window.desk.settings.onDocumentApplied(doc => window.__applied.push(doc.theme));
        return typeof window.__off;
        """)
    _ = await waitUntil(5) { session.sessionLog.entries.contains { $0.text.contains("onDocumentApplied · page · listening") } }
    let applied = await text("""
        const saved = await window.desk.settings.saveDocument({ id: 'current', theme: 'light' });
        for (let i = 0; i < 40 && !window.__applied.length; i++) await new Promise(r => setTimeout(r, 100));
        return saved.theme + ' ' + window.__applied.join(',');
        """)
    check("REQ-016 a callback registered before its channel existed gets the record a later save writes",
          subscribed == "function" && applied == "light light", "\(subscribed) \(applied)")
    check("REQ-016 the Environment panel shows the bridge as simulated, with its methods",
          StudioIPC.summary(session.spec, globals: session.electronGlobals) == "simulated (4 methods) · window.desk"
          && session.disclosures.contains { $0.contains("simulated like any other API") },
          StudioIPC.summary(session.spec, globals: session.electronGlobals))
    await session.close()
}


/// BUG-090: the application's own route handlers are read from its code, so the map has them when the assistant's inventory fails.
@MainActor
private func routeMapChecks() async {
    watchdog.reached("BUG-090 the map is made of the route handlers read from the code when the assistant's inventory fails")
    let fm = FileManager.default
    let previousAnswer = studioAssistant.answer
    defer {
        studioAssistant.mapAnswer = nil
        studioAssistant.answer = previousAnswer
    }
    let assistant = MapAssistant()
    assistant.lock.withLock { assistant.inventoryFails = true }
    assistant.set([:], other: 0.1)
    studioAssistant.mapAnswer = { request in try await assistant.respond(request) }
    studioAssistant.answer = { _ in
        try await Task.sleep(nanoseconds: 100_000_000)
        return try CLICompletion.Result(text: "", structured: mapGroupAnswer("app/session"), inputTokens: 10, outputTokens: 5, costUSD: 0)
    }
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-routes-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let web = mapFixture(root)
    func write(_ path: String, _ text: String) {
        let url = web.appendingPathComponent(path)
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
    write("app/api/admin/work/queue/route.ts", "export async function GET() { return Response.json([]) }\n")
    write("app/api/admin/users/[id]/route.ts", "export async function PATCH() {}\nexport async function DELETE() {}\n")
    write("app/api/v1/[...path]/route.ts", "export async function GET() {}\n")
    let session = StudioSession(root: root)
    session.mapping.limits.groupSize = 2
    let port = freePort()
    session.start(WebAppTarget(folder: web, label: "routes", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
    let finished = await waitUntil(90) { session.mapping.map?.status == .complete && !session.mapping.isRunning }
    let endpoints = (session.mapping.map?.groups ?? []).flatMap(\.endpoints).map { $0.method + " " + $0.path }
    check("BUG-090 the map is complete although the assistant's inventory failed", finished && session.mapping.map?.inventoried == true,
          "\(session.mapping.map?.status.rawValue ?? "nil") \(session.mapping.map?.message ?? "")")
    check("BUG-090 every route handler of the code is an endpoint of the map, the catch-all proxy is not",
          Set(endpoints) == ["GET /api/admin/work/queue", "PATCH /api/admin/users/:id", "DELETE /api/admin/users/:id"], endpoints.joined(separator: ", "))
    check("BUG-090 the log says the list was read from the code", session.sessionLog.entries.contains { $0.text.contains("route handlers from its code") }
          && session.sessionLog.entries.contains { $0.text.contains("endpoints read from the code") })
    await session.close()
}


/// A configured server with an ephemeral port reports JSON readiness, and the session owns and stops it.
@MainActor
private func dynamicServerChecks() async {
    watchdog.reached("A configured server with an ephemeral port")
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("markview-studio-dynamic-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root.appendingPathComponent(".markview"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let config = #"{"command":"python3 server.py","ports":[],"reuseRunningServer":false}"#
    try? config.write(to: root.appendingPathComponent(".markview/preview.json"), atomically: true, encoding: .utf8)
    let python = """
    import http.server, json
    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            is_api = self.path == '/api/value'
            body = b'{"value":"separate database"}' if is_api else b'<html><body><h1>Dynamic server</h1></body></html>'
            self.send_response(200)
            self.send_header('Content-Type', 'application/json' if is_api else 'text/html')
            self.end_headers()
            self.wfile.write(body)
    server = http.server.HTTPServer(('127.0.0.1', 0), Handler)
    print(json.dumps({'ready': True, 'port': server.server_port}), flush=True)
    server.serve_forever()
    """
    try? python.write(to: root.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
    let session = StudioSession(root: root)
    guard var target = WebAppPreview.targets(root: root).first else { check("dynamic server is discovered", false); return }
    target.usesIsolatedBackend = true
    session.start(target)
    let ready = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) }
    let text = (try? await session.call("return document.querySelector('h1')?.textContent;")) as? String
    let value = (try? await session.call("return (await (await fetch('/api/value')).json()).value;")) as? String
    let port = session.appURL?.port
    check("an owned isolated backend serves its API", value == "separate database" && session.requests.contains { $0.contract == "GET /api/value" && $0.outcome == "allowed" })
    check("a discovered dynamic server opens its page", ready && session.state != .failed && session.ownsServer && text == "Dynamic server",
          "\(session.state) \(session.stateDetail) \(text ?? "nil")")
    if let port {
        let second = StudioSession(root: root)
        var busy = target
        busy.ports = [port]
        second.start(busy)
        let failed = await waitUntil(10) { second.state == .failed }
        check("a non-reusing target refuses an occupied port", failed && !second.ownsServer && second.stateDetail.contains("already in use"))
        await second.close()
    }
    await session.close()
    if let port {
        let listening = await WebAppPreview.isListening(port)
        check("the dynamic server stops when the session closes", !listening)
    } else { check("the dynamic server reported its port", false) }
}

/// BUG-155: UI Studio opens a project whose `.markview/preview.json` names one "port", the word its own message uses,
/// and a file it cannot use is named with the reason instead of being asked for again.
@MainActor
private func previewConfigurationChecks() async {
    watchdog.reached("A preview.json with one port")
    let fm = FileManager.default
    // Only the served project has a page: an index.html alone would be found as a static site.
    func project(_ name: String, config: String?, page: Bool = false) -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("markview-studio-\(name)-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root.appendingPathComponent(".markview"), withIntermediateDirectories: true)
        if page { try? "<!doctype html><title>One port</title><h1>One port</h1>".write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8) }
        if let config { try? config.write(to: root.appendingPathComponent(".markview/preview.json"), atomically: true, encoding: .utf8) }
        return root
    }
    let port = freePort()
    let root = project("one-port", config: #"{"command": "python3 -m http.server \#(port) --bind 127.0.0.1", "port": \#(port)}"#, page: true)
    defer { try? fm.removeItem(at: root) }
    let session = StudioSession(root: root)
    session.start()
    let settled = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) }
    let heading = (try? await session.call("return document.querySelector('h1')?.textContent;")) as? String
    check("BUG-155 a preview.json with one \"port\" starts its command and opens the page",
          settled && session.state != .failed && session.ownsServer && session.appURL?.port == port && heading == "One port",
          "\(session.state) \(session.stateDetail) \(heading ?? "nil")")
    await session.close()
    let stopped = await WebAppPreview.isListening(port)
    check("BUG-155 the server it started stops with the session", !stopped)

    let broken = project("broken-port", config: #"{"command": "node server/dev.js", "port": "3000"}"#)
    defer { try? fm.removeItem(at: broken) }
    let refused = StudioSession(root: broken)
    refused.start()
    let failed = await waitUntil(20) { refused.state == .failed }
    check("BUG-155 a preview.json that cannot be used is named with its reason and the expected form",
          failed && refused.stateDetail.contains("\"port\" is not a number") && refused.stateDetail.contains(WebAppPreview.configurationExample)
          && !refused.stateDetail.contains("No web application"), refused.stateDetail)
    await refused.close()

    let bare = project("no-config", config: nil)
    defer { try? fm.removeItem(at: bare) }
    let none = StudioSession(root: bare)
    none.start()
    let missing = await waitUntil(20) { none.state == .failed }
    check("BUG-155 without a preview.json the message shows the form to write",
          missing && none.stateDetail.contains("No web application") && none.stateDetail.contains(WebAppPreview.configurationExample), none.stateDetail)
    await none.close()
}

/// BUG-156: a server another project runs on the port this project expects is not reused, and the project's own server never
/// shares that port number: like `next dev`, the project's server listens on IPv6 and IPv4 and would take the port on IPv6 beside
/// the other project's 127.0.0.1, where "localhost" would reach it from both windows. It is started with a free port in PORT and
/// in place of the port its command or its package script declares (`PORT=3000 node …`, `next dev --port 3000`); a server whose
/// port is fixed where MarkView cannot change it is stopped and the other project named.
@MainActor
private func foreignServerChecks() async {
    watchdog.reached("A server of another project on the same port")
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("markview-studio-foreign-\(UUID().uuidString)").resolvingSymlinksInPath()
    let other = base.appendingPathComponent("other"), project = base.appendingPathComponent("project")
    try? fm.createDirectory(at: other, withIntermediateDirectories: true)
    try? fm.createDirectory(at: project.appendingPathComponent(".markview"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: base) }
    try? "<!doctype html><title>Other</title><h1>Other project</h1>".write(to: other.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    let port = freePort()
    let foreign = Process()
    foreign.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    foreign.arguments = ["python3", "-m", "http.server", String(port), "--bind", "127.0.0.1"]
    foreign.currentDirectoryURL = other
    foreign.standardOutput = FileHandle.nullDevice
    foreign.standardError = FileHandle.nullDevice
    try? foreign.run()
    defer { foreign.terminate() }
    var listening = false
    for _ in 0..<80 where !listening {
        listening = await WebAppPreview.isListening(port)
        if !listening { try? await Task.sleep(nanoseconds: 250_000_000) }
    }
    check("the other project's server listens before the session opens", listening)
    func localhost(_ port: Int) async -> String {
        guard let url = URL(string: "http://localhost:\(port)/"), let (data, _) = try? await URLSession.shared.data(from: url) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
    // Like `next dev`: PORT when it is set, IPv6 and IPv4 on one socket, the address printed; "ignore" stands for a server
    // whose port is fixed in its own configuration.
    let server = """
    import http.server, os, socket, sys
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
            super().server_bind()
    server = Server(('::', port), Handler)
    print('  - Local:   http://localhost:%d' % port, flush=True)
    server.serve_forever()
    """
    try? server.write(to: project.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
    let config = project.appendingPathComponent(".markview/preview.json")
    try? #"{"command": "python3 server.py \#(port)", "port": \#(port)}"#.write(to: config, atomically: true, encoding: .utf8)
    let session = StudioSession(root: project)
    session.start()
    let settled = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) }
    let heading = (try? await session.call("return document.querySelector('h1')?.textContent;")) as? String
    let ownPort = session.appURL?.port ?? 0
    check("BUG-156 the other project's server is not reused: this project's own server is started on a free port and shown",
          settled && session.state != .failed && session.ownsServer && ownPort != port && heading == "This project",
          "\(session.state) \(session.stateDetail) port=\(ownPort) heading=\(heading ?? "nil")")
    check("BUG-156 the free port is given to the server in PORT and the log says why",
          session.sessionLog.entries.contains { $0.text.contains("Port \(port) is used by Python in") && $0.text.contains("started on port \(ownPort) (PORT=\(ownPort))") },
          session.sessionLog.entries.suffix(12).map(\.text).joined(separator: " | "))
    let otherPage = await localhost(port)
    check("BUG-156 localhost on the other project's port still reaches the other project", otherPage.contains("Other project"), otherPage)
    await session.close()

    try? #"{"command": "python3 server.py \#(port) ignore", "port": \#(port)}"#.write(to: config, atomically: true, encoding: .utf8)
    let fixed = StudioSession(root: project)
    fixed.start()
    let failed = await waitUntil(90) { [.ready, .degraded, .failed].contains(fixed.state) }
    check("BUG-156 a server that takes the other project's port anyway is stopped and the other project named",
          failed && fixed.state == .failed && fixed.stateDetail.contains("which Python in") && fixed.stateDetail.contains(other.path.split(separator: "/").suffix(2).joined(separator: "/")),
          "\(fixed.state) \(fixed.stateDetail)")
    let afterStop = await localhost(port)
    check("BUG-156 after it stopped localhost reaches the other project again", afterStop.contains("Other project"), afterStop)
    await fixed.close()

    // The port declared in the command itself (apartment-tracker's preview.json): PORT=3000 there overrides the one MarkView gives.
    try? #"{"command": "PORT=\#(port) python3 server.py \#(port)", "port": \#(port)}"#.write(to: config, atomically: true, encoding: .utf8)
    let declared = StudioSession(root: project)
    declared.start()
    let declaredSettled = await waitUntil(90) { [.ready, .degraded, .failed].contains(declared.state) }
    let declaredHeading = (try? await declared.call("return document.querySelector('h1')?.textContent;")) as? String
    let declaredPort = declared.appURL?.port ?? 0
    check("BUG-156 a port the command declares is replaced by the free one, and this project's page is shown",
          declaredSettled && declared.state != .failed && declaredPort != port && declaredHeading == "This project"
          && declared.sessionLog.entries.contains { $0.text.contains("`PORT=\(declaredPort) python3 server.py \(port)`") },
          "\(declared.state) \(declared.stateDetail) port=\(declaredPort) | " + declared.sessionLog.entries.suffix(6).map(\.text).joined(separator: " | "))
    await declared.close()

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
    let scriptedSettled = await waitUntil(90) { [.ready, .degraded, .failed].contains(scripted.state) }
    let scriptedHeading = (try? await scripted.call("return document.querySelector('h1')?.textContent;")) as? String
    let scriptedPort = scripted.appURL?.port ?? 0
    check("BUG-156 a port the package script declares is replaced by the free one, the script run the way npm runs it",
          scriptedSettled && scripted.state != .failed && scriptedPort != port && scriptedHeading == "This project"
          && scripted.sessionLog.entries.contains { $0.text.contains("/bin/sh -c 'npm run predev && next dev --port \(scriptedPort)'") },
          "\(scripted.state) \(scripted.stateDetail) port=\(scriptedPort) | " + scripted.sessionLog.entries.suffix(6).map(\.text).joined(separator: " | "))
    check("BUG-156 the script npm runs before it ran first", fm.fileExists(atPath: app.appendingPathComponent("predev-ran").path))
    await scripted.close()

    // Whose server it is: the listening process's working folder, compared with the project folder as the app names it.
    let unresolved = fm.temporaryDirectory.appendingPathComponent(base.lastPathComponent).appendingPathComponent("other")
    let ownPorts = await WebAppPreview.projectPorts([port], root: other)
    let throughLink = await WebAppPreview.projectPorts([port], root: unresolved)
    let foreignPorts = await WebAppPreview.projectPorts([port], root: project)
    let inner = await WebAppPreview.projectPorts([port], root: other.appendingPathComponent("sub"))
    let sibling = await WebAppPreview.projectPorts([port], root: base.appendingPathComponent("oth"))
    check("BUG-156 a server started from the project folder is the project's", ownPorts == [port], "\(ownPorts)")
    check("BUG-156 the project folder may be named through a symbolic link (/var → /private/var)", throughLink == [port], "\(unresolved.path) \(throughLink)")
    check("BUG-156 a server of another folder, of a folder above, or of a folder that only starts with the same name is not the project's",
          foreignPorts.isEmpty && inner.isEmpty && sibling.isEmpty, "\(foreignPorts) \(inner) \(sibling)")
    let named = await WebAppPreview.otherServer(on: port, root: project)
    let own = await WebAppPreview.otherServer(on: port, root: other)
    check("BUG-156 another project's server is named by its process and folder; the project's own is not another",
          named?.hasPrefix("Python in ") == true && named?.hasSuffix("/other") == true && own == nil, "\(named ?? "nil") \(own ?? "nil")")
    let free = await WebAppPreview.freePort(after: port)
    let freeListening = await WebAppPreview.isListening(free ?? port)
    check("BUG-156 the free port is another port nothing listens on", free != nil && free != port && !freeListening, "\(free ?? 0)")
    let closedPort = freePort()
    let none = await WebAppPreview.projectPorts([closedPort], root: other)
    let nobody = await WebAppPreview.otherServer(on: closedPort, root: project)
    check("BUG-156 a port nobody listens on is nobody's", none.isEmpty && nobody == nil)
}

private let authServer = #"""
import base64, hashlib, hmac, json, os, sys, urllib.error, urllib.parse, urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer
for line in open('.env.local'):
    line = line.strip()
    if line and not line.startswith('#') and '=' in line:
        key, value = line.split('=', 1)
        os.environ.setdefault(key.strip(), value.strip())
SUPABASE = os.environ.get('NEXT_PUBLIC_SUPABASE_URL', '').rstrip('/')
ANON = os.environ.get('NEXT_PUBLIC_SUPABASE_ANON_KEY', '')
SECRET = os.environ.get('SUPABASE_JWT_SECRET', '')
COOKIE = 'sb-api-auth-token'
CHUNK = 3180

def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b'=').decode()

def unb64url(text):
    return base64.urlsafe_b64decode(text + '=' * (-len(text) % 4))

def cookies_of(header):
    found = {}
    for part in (header or '').split(';'):
        if '=' in part:
            name, value = part.strip().split('=', 1)
            found[name] = value
    return found

def session_from(cookies):
    # @supabase/ssr keeps the session in one cookie or in chunks NAME.0, NAME.1...
    raw = cookies.get(COOKIE)
    chunks = 1
    if raw is None:
        parts = []
        while '%s.%d' % (COOKIE, len(parts)) in cookies:
            parts.append(cookies['%s.%d' % (COOKIE, len(parts))])
        raw, chunks = ''.join(parts), len(parts)
    if not raw.startswith('base64-'):
        return None, 0
    try:
        return json.loads(unb64url(raw[len('base64-'):])), chunks
    except Exception:
        return None, 0

def session_cookies(session):
    value = 'base64-' + b64url(json.dumps(session).encode())
    if len(value) <= CHUNK:
        return ['%s=%s; Path=/; SameSite=Lax' % (COOKIE, value)]
    count = (len(value) + CHUNK - 1) // CHUNK
    return ['%s.%d=%s; Path=/; SameSite=Lax' % (COOKIE, i, value[i * CHUNK:(i + 1) * CHUNK]) for i in range(count)]

def verified(token):
    parts = token.split('.')
    if len(parts) != 3 or not SECRET:
        return False
    mac = hmac.new(SECRET.encode(), (parts[0] + '.' + parts[1]).encode(), hashlib.sha256).digest()
    return hmac.compare_digest(b64url(mac), parts[2])

def supabase(method, path, token=None, body=None):
    headers = {'apikey': ANON, 'Content-Type': 'application/json'}
    if token:
        headers['Authorization'] = 'Bearer ' + token
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(SUPABASE + '/auth/v1' + path, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=5) as answer:
            return answer.status, json.loads(answer.read() or b'null')
    except urllib.error.HTTPError as error:
        return error.code, None
    except Exception:
        return 0, None

LOGIN = '''<!doctype html><html><head><title>Sign in</title></head><body><p id="login">Sign in</p>
<button id="password" onclick="signIn()">Sign in</button> <button id="google" onclick="google()">Google</button>
<button id="external" onclick="external()">Example IdP</button>
<script>
const SUPABASE = %s, KEY = %s, COOKIE = 'sb-api-auth-token';
const next = new URLSearchParams(location.search).get('redirect') || '/account';
function b64url(text) { return btoa(unescape(encodeURIComponent(text))).replace(/\\+/g, '-').replace(/\\//g, '_').replace(/=+$/, ''); }
function store(session) {
  const value = 'base64-' + b64url(JSON.stringify(session)), size = 3180;
  if (value.length <= size) { document.cookie = COOKIE + '=' + value + '; path=/'; return; }
  for (let i = 0; i * size < value.length; i++) document.cookie = COOKIE + '.' + i + '=' + value.slice(i * size, (i + 1) * size) + '; path=/';
}
async function signIn() {
  // Like applications which validate Supabase's public configuration before invoking its SDK.
  const jwt = KEY.split('.');
  if (!(jwt.length === 3 && jwt.every(Boolean)) && !(KEY.startsWith('sb_publishable_') && KEY.length > 'sb_publishable_'.length)) {
    document.getElementById('login').textContent = 'Invalid public key'; return;
  }
  const answer = await fetch(SUPABASE + '/auth/v1/token?grant_type=password', { method: 'POST',
    headers: { 'content-type': 'application/json', apikey: KEY }, body: JSON.stringify({ email: 'nobody@nowhere.test', password: 'not-it' }) });
  if (answer.status !== 200) { document.getElementById('login').textContent = 'Refused ' + answer.status; return; }
  store(await answer.json());
  location.href = next;
}
function google() {
  document.cookie = COOKIE + '-code-verifier=fixture-verifier; path=/';
  const back = location.origin + '/auth/callback?redirect=' + encodeURIComponent(next);
  location.href = SUPABASE + '/auth/v1/authorize?provider=google&redirect_to=' + encodeURIComponent(back)
    + '&code_challenge=fixture-challenge&code_challenge_method=s256';
}
function external() {
  location.href = 'https://accounts.idp.example/authorize?response_type=code&client_id=fixture&state=st-42&redirect_uri='
    + encodeURIComponent(location.origin + '/oauth/callback');
}
</script></body></html>'''

class Handler(BaseHTTPRequestHandler):
    def send(self, status, body=b'', location=None, cookies=()):
        self.send_response(status)
        if location:
            self.send_header('Location', location)
        for cookie in cookies:
            self.send_header('Set-Cookie', cookie)
        self.send_header('Content-Type', 'text/html; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        query = dict(urllib.parse.parse_qsl(url.query))
        cookies = cookies_of(self.headers.get('Cookie'))
        if url.path == '/account':
            # The middleware: no session, or one the auth server does not know, goes to the sign-in page.
            session, chunks = session_from(cookies)
            token = (session or {}).get('access_token', '')
            status, user = supabase('GET', '/user', token) if token else (0, None)
            if status != 200 or not user:
                return self.send(307, location='/auth/login?redirect=/account')
            role = (user.get('app_metadata') or {}).get('role', '')
            body = '<!doctype html><title>Account</title><p id="email">%s</p><p id="verified">%s</p><p id="role">%s</p><p id="chunks">%d</p>' % (
                user.get('email', ''), verified(token), role, chunks)
            return self.send(200, body.encode())
        if url.path == '/auth/login':
            return self.send(200, (LOGIN % (json.dumps(SUPABASE), json.dumps(ANON))).encode())
        if url.path == '/auth/server-oauth':
            # A server action's signInWithOAuth: the verifier cookie, then a redirect to /authorize.
            back = 'http://%s/auth/callback?redirect=/account' % self.headers.get('Host')
            target = SUPABASE + '/auth/v1/authorize?provider=github&code_challenge=c&code_challenge_method=s256&redirect_to=' + urllib.parse.quote(back, safe='')
            return self.send(307, location=target, cookies=[COOKIE + '-code-verifier=server-verifier; Path=/'])
        if url.path == '/auth/callback':
            verifier = cookies.get(COOKIE + '-code-verifier', '')
            with open('callbacks.log', 'a') as log:
                log.write(json.dumps({'code': query.get('code', ''), 'verifier': verifier}) + '\n')
            status, session = supabase('POST', '/token?grant_type=pkce', body={'auth_code': query.get('code', ''), 'code_verifier': verifier})
            if not verifier or status != 200 or not session:
                return self.send(307, location='/auth/login?error=exchange')
            expired = COOKIE + '-code-verifier=; Path=/; Max-Age=0'
            return self.send(307, location=query.get('redirect', '/account'), cookies=session_cookies(session) + [expired])
        if url.path == '/oauth/callback':
            body = '<!doctype html><title>Callback</title><p id="code">%s</p><p id="state">%s</p>' % (query.get('code', ''), query.get('state', ''))
            return self.send(200, body.encode())
        if url.path == '/signout':
            session, _ = session_from(cookies)
            supabase('POST', '/logout', (session or {}).get('access_token'))
            gone = ['%s=; Path=/; Max-Age=0' % name for name in cookies if name.startswith(COOKIE)]
            return self.send(307, location='/auth/login', cookies=gone)
        self.send(200, b'<!doctype html><title>Home</title><p id="home">Home</p>')
    def log_message(self, *args):
        pass
HTTPServer(('127.0.0.1', int(sys.argv[1])), Handler).serve_forever()
"""#

/// The fixture's real values in its `.env.local`: they must reach no prompt or log.
private let authFixtureAnonKey = "fixture-anon-key-do-not-leak-5523"
private let authFixtureJWTSecret = "fixture-jwt-secret-do-not-leak-9031"

@MainActor
private func authChecks() async {
    watchdog.reached("Sign-in always passes in the mock-up (REQ-010)")
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-auth-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try? authServer.write(to: root.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
    try? #"{"name":"auth-fixture","private":true,"dependencies":{"@supabase/ssr":"0.8.0","@supabase/supabase-js":"2.99.3"}}"#
        .write(to: root.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
    try? ("NEXT_PUBLIC_SUPABASE_URL=http://supabase.example.test\nNEXT_PUBLIC_SUPABASE_ANON_KEY=\(authFixtureAnonKey)\n"
          + "SUPABASE_JWT_SECRET=\(authFixtureJWTSecret)\n").write(to: root.appendingPathComponent(".env.local"), atomically: true, encoding: .utf8)
    let assistant = Assistant()
    assistant.proposal = ["rules": [], "assumptions": ["Nothing else is needed."]]
    studioAssistant.answer = { request in try assistant.respond(request) }
    let promptsBefore = studioAssistant.requests.count
    let port = freePort()
    let session = StudioSession(root: root)
    func value(_ id: String) async -> String {
        ((try? await session.call("const e = document.getElementById(id); return e ? e.textContent : '';", ["id": id])) as? String) ?? ""
    }
    func waitFor(_ id: String) async -> String {
        var found = ""
        for _ in 0..<150 where found.isEmpty {
            found = await value(id)
            if found.isEmpty { try? await Task.sleep(nanoseconds: 200_000_000) }
        }
        return found
    }
    func click(_ id: String) async { _ = try? await session.call("document.getElementById(id).click(); return true;", ["id": id]) }
    func go(_ path: String) async {
        let target = URL(string: path, relativeTo: session.appURL)?.absoluteString ?? path
        _ = try? await session.call("location.href = target; return true;", ["target": target])
    }
    func path() -> String { session.webView.url?.path ?? "" }
    func runtime() async -> Bool { ((try? await session.call("return typeof window.__markviewStudio === 'object';")) as? Bool) == true }
    func callbacks() -> [[String: String]] {
        ((try? String(contentsOf: root.appendingPathComponent("callbacks.log"), encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: String] }
    }
    func logged(_ text: String) -> Bool { session.sessionLog.entries.contains { $0.kind == .navigation && $0.text.contains(text) } }

    session.start(WebAppTarget(folder: root, label: "auth", command: "python3 server.py \(port)", ports: [port]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    check("REQ-010 a Supabase project opens with the built-in Supabase Auth in the Environment panel", session.appURL != nil
          && session.dependencies.contains { $0.id == StudioAuthMock.dependencyID && $0.mode == .simulated },
          "\(session.state) \(session.stateDetail) \(session.dependencies.map(\.id))")

    // The protected page sends a signed-out visitor to sign in.
    await go("/account")
    let login = await waitFor("login")
    check("REQ-010 the server's session check sends a signed-out visitor to the sign-in page", login == "Sign in" && path() == "/auth/login",
          "\(login) at \(path())")

    // A password sign-in with made-up credentials.
    await click("password")
    let email = await waitFor("email")
    let refused = await value("login")
    check("REQ-010 any e-mail and password sign in, and the server's check (GET /user) lets the test user in",
          email == "tester@example.test" && path() == "/account", "\(email) at \(path()) · \(refused)")
    check("REQ-010 a server that verifies the access token with its JWT secret accepts it", await value("verified") == "True")
    check("REQ-010 the scenario's role is the user's app_metadata role", await value("role") == "member")
    check("REQ-010 the session cookie is in @supabase/ssr's format", Int(await value("chunks")) ?? 0 >= 1)
    check("REQ-010 the server's own auth requests are simulated", session.requests.contains {
        $0.transport == "server" && $0.contract == "GET http://supabase.example.test/auth/v1/user" && $0.outcome == "simulated" && $0.status == 200
    }, session.requests.map { "\($0.transport) \($0.contract) \($0.outcome)" }.joined(separator: " | "))

    // OAuth: the simulated /authorize returns to the application's callback, whose server exchanges the code.
    await go("/signout")
    _ = await waitFor("login")
    await click("google")
    let oauthEmail = await waitFor("email")
    check("REQ-010 OAuth: the simulated /authorize lands on the app callback with the code, and its exchange signs in",
          oauthEmail == "tester@example.test" && path() == "/account" && callbacks().last == ["code": StudioAuthMock.code, "verifier": "fixture-verifier"],
          "\(oauthEmail) at \(path()) · \(callbacks())")
    check("REQ-010 the navigation to /authorize and its redirect are in the session log",
          logged("/auth/v1/authorize?provider=google") && logged("Simulated redirect 302") && logged("back into the application"),
          session.sessionLog.entries.filter { $0.kind == .navigation }.suffix(6).map(\.text).joined(separator: "\n"))

    // The same from a server redirect (a server action's signInWithOAuth).
    await go("/signout")
    _ = await waitFor("login")
    await go("/auth/server-oauth")
    let serverEmail = await waitFor("email")
    check("REQ-010 a server redirect to /authorize is followed the same way", serverEmail == "tester@example.test"
          && callbacks().last == ["code": StudioAuthMock.code, "verifier": "server-verifier"], "\(serverEmail) at \(path()) · \(callbacks())")
    check("REQ-010 the redirect the session took over is not reported as a page that did not load",
          !session.sessionLog.entries.contains { $0.text.contains("did not load") } && session.notice == nil,
          session.sessionLog.entries.filter { $0.problem }.map(\.text).joined(separator: "\n"))

    // An external provider: a local stand-in page, then back with a code and the state.
    await go("/auth/login")
    _ = await waitFor("login")
    await click("external")
    let proceed = await waitFor("continue")
    let title = ((try? await session.call("return document.title;")) as? String) ?? ""
    check("REQ-010 an external sign-in page is a local stand-in that sends nothing", proceed == "Continue as Test User"
          && session.webView.url?.host == "accounts.idp.example" && title.contains("nothing is sent"), "\(proceed) \(title) \(session.webView.url?.absoluteString ?? "")")
    check("REQ-010 the stand-in page runs without the page runtime", !(await runtime()))
    await click("continue")
    let code = await waitFor("code")
    let state = await value("state")
    check("REQ-010 Continue as Test User returns to redirect_uri with a code and the state", code == StudioAuthMock.code
          && state == "st-42" && path() == "/oauth/callback", "\(code) \(state) at \(path())")
    check("REQ-010 the application's page has the runtime again, and no page message was rejected", await runtime() && session.rejectedMessages == 0,
          "rejected \(session.rejectedMessages)")
    check("REQ-010 the external page is in the session log", logged("leaves the application: a simulated external page is shown"))

    // A navigate step must hit the server, not just change the address in browser history: middleware redirects it.
    await go("/signout")
    _ = await waitFor("login")
    let originalScenario = session.scenario
    var protectedNavigation = originalScenario
    protectedNavigation.route = "/auth/login"
    protectedNavigation.steps = [StudioStep(action: .navigate, text: "/account")]
    protectedNavigation.expectedPath = "/auth/login"
    session.activate(protectedNavigation)
    _ = await waitUntil(60) { session.busy == nil }
    let redirectedLogin = await value("login")
    check("a navigate step follows the server's authentication redirect", path() == "/auth/login" && redirectedLogin == "Sign in",
          "at \(path())")

    let everything = session.sessionLog.entries.map(\.text).joined() + session.requests.map(\.url).joined()
        + studioAssistant.requests.dropFirst(promptsBefore).map(\.prompt).joined() + session.serverLog
    check("REQ-010 the fixture's real key and JWT secret reach no log or prompt", !everything.contains(authFixtureAnonKey)
          && !everything.contains(authFixtureJWTSecret))
    await session.close()
}

/// No real anon key is present, as in a fresh checkout of the master portal. Discovery must still give the server and the
/// browser a valid-shaped test key; the app refuses to call Auth when that key is malformed.
@MainActor
private func authWithoutRealKeyChecks() async {
    watchdog.reached("Supabase sign-in without a real anon key")
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-no-auth-key-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try? authServer.write(to: root.appendingPathComponent("server.py"), atomically: true, encoding: .utf8)
    try? #"{"name":"auth-no-key-fixture","private":true,"dependencies":{"@supabase/ssr":"0.8.0"}}"#
        .write(to: root.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
    try? "NEXT_PUBLIC_SUPABASE_URL=http://supabase.example.test\n".write(to: root.appendingPathComponent(".env.local"), atomically: true, encoding: .utf8)
    let assistant = Assistant()
    assistant.proposal = ["rules": [], "assumptions": ["Nothing else is needed."]]
    studioAssistant.answer = { request in try assistant.respond(request) }
    let port = freePort()
    let session = StudioSession(root: root)
    session.start(WebAppTarget(folder: root, label: "auth without key", command: "python3 server.py \(port)", ports: [port]))
    _ = await waitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
    let loginURL = URL(string: "/auth/login", relativeTo: session.appURL)?.absoluteString ?? ""
    _ = try? await session.call("location.href = target; return true;", ["target": loginURL])
    for _ in 0..<150 {
        if (try? await session.call("return !!document.getElementById('password');")) as? Bool == true { break }
        try? await Task.sleep(nanoseconds: 200_000_000)
    }
    _ = try? await session.call("document.getElementById('password')?.click(); return true;")
    var email = ""
    for _ in 0..<150 {
        email = (try? await session.call("return document.getElementById('email')?.textContent || '';")) as? String ?? ""
        if !email.isEmpty { break }
        try? await Task.sleep(nanoseconds: 200_000_000)
    }
    let page = session.webView.url?.path ?? ""
    let authRequests = session.requests.filter { $0.contract.contains("/auth/v1/") && $0.outcome == "simulated" }
    check("a project with no real Supabase key signs in through the mock and passes server authentication",
          email == "tester@example.test" && page == "/account"
          && authRequests.contains { $0.method == "POST" && $0.status == 200 }
          && authRequests.contains { $0.method == "GET" && $0.transport == "server" && $0.status == 200 },
          "\(email) at \(page); simulated auth requests: \(authRequests.count)")
    await session.close()
}


final class UIStudioSessionHostTests: XCTestCase {
    @MainActor private func withAssistant(_ work: () async -> Void) async {
        studioAssistant.reset()
        let previousTimeout = StudioSession.expectedStateTimeout
        StudioSession.expectedStateTimeout = 1
        AIAssistantRunner.setTestRunner(studioAssistant.run)
        defer { StudioSession.expectedStateTimeout = previousTimeout; AIAssistantRunner.setTestRunner(nil) }
        await work()
    }

    @MainActor func testSession() async {
        studioAssistant.reset()
        await runUIStudioSession()
    }

    @MainActor func testEnvironmentAndNetworking() async {
        await withAssistant {
            await environmentMapChecks()
            await routeMapChecks()
            await externalServerCheck()
            await serverRequestChecks()
            await lateRuleChecks()
            await serverClockChecks()
            await logChecks()
        }
    }

    @MainActor func testAuthenticationAndRecovery() async {
        await withAssistant {
            await authChecks()
            await authWithoutRealKeyChecks()
            await ipcSessionChecks()
            await fixDataChecks()
            await autoRepairChecks()
            await environmentReviewChecks()
            await hashRouteChecks()
            await signInRepairChecks()
            await screenPreparationChecks()
            await placeholderScreenChecks()
            await dependencyInstallChecks()
            await dynamicServerChecks()
        }
    }

    @MainActor func testServerOfAnotherProject() async {
        await withAssistant { await foreignServerChecks() }
    }

    @MainActor func testPreviewConfiguration() async {
        await withAssistant { await previewConfigurationChecks() }
    }

    @MainActor func testScreensSideBySide() async {
        await withAssistant { await sideBySideScreenChecks() }
    }
}
