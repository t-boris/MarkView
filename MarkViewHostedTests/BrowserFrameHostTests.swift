import AppKit
import Network
import WebKit
import XCTest
import MarkViewCore
@testable import MarkView

private final class FrameServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "frame-fixture")
    private let lock = NSLock()
    private var listener: NWListener?
    private var actualPort: UInt16 = 0
    private var content = ""
    var port: UInt16 { lock.lock(); defer { lock.unlock() }; return actualPort }
    func set(_ html: String) { lock.lock(); content = html; lock.unlock() }
    func start() throws {
        let listener = try NWListener(using: .tcp, on: .any)
        self.listener = listener
        listener.stateUpdateHandler = { [self] state in if case .ready = state { lock.lock(); actualPort = listener.port?.rawValue ?? 0; lock.unlock() } }
        listener.newConnectionHandler = { [self] connection in connection.start(queue: queue); receive(connection, Data()) }
        listener.start(queue: queue)
    }
    func stop() { listener?.cancel() }
    private func receive(_ connection: NWConnection, _ old: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [self] data, _, complete, error in
            var request = old; if let data { request.append(data) }
            if request.range(of: Data("\r\n\r\n".utf8)) != nil {
                lock.lock(); let html = content; lock.unlock()
                let bytes = Data(html.utf8)
                var reply = Data("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bytes.count)\r\nConnection: close\r\n\r\n".utf8)
                reply.append(bytes)
                connection.send(content: reply, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
            } else if complete || error != nil { connection.cancel() } else { receive(connection, request) }
        }
    }
}

private func check(_ name: String, _ condition: Bool, line: UInt = #line) {
    XCTAssertTrue(condition, name, line: line)
}

/// The checks of one test, counted so the run says how many were made.
@MainActor private final class CheckTally {
    private(set) var failures = 0
    private(set) var checks = 0

    func callAsFunction(_ passed: Bool, _ name: String) { checks += 1; XCTAssertTrue(passed, name); if !passed { failures += 1 } }
}

/// A browser session in a window outside every screen; the caller closes both.
@MainActor private func offscreenSession() -> (session: BrowserSession, window: QAWebWindow) {
    let session = BrowserSession(url: nil, dataStore: .nonPersistent(), prompts: NoPrompts())
    let window = QAWebWindow(contentRect: NSRect(x: -30000, y: -30000, width: 1280, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = session.webView
    window.orderBack(nil)
    return (session, window)
}

/// The last snapshot of the page: the first that contains `text`, else the one after `attempts` tries.
@MainActor private func snapshot(containing text: String, in session: BrowserSession, attempts: Int) async throws -> String {
    var snapshot = ""
    for _ in 0..<attempts {
        snapshot = (await BrowserAgentExecutor.run("browser_snapshot", [:], in: session)).text
        if snapshot.contains(text) { break }
        try await Task.sleep(nanoseconds: 50_000_000)
    }
    return snapshot
}

private func frameReference(_ label: String, in snapshot: String) -> String? {
        guard let line = snapshot.split(separator: "\n").first(where: { $0.contains("\"\(label)\"") }), let end = line.firstIndex(of: "]") else { return nil }
        return String(line[line.index(after: line.startIndex)..<end])
}

final class BrowserFrameHostTests: XCTestCase {
    /// BUG-130: a table row that opens with a script's click handler has no role and no onclick attribute; the snapshot lists it as
    /// clickable so the QA runner and the agents can do what a person with a mouse does, and a click on its reference reaches it.
    @MainActor func testSnapshotListsRowsThatOpenWithTheMouse() async throws {
        let server = FrameServer()
        try server.start()
        defer { server.stop() }
        for _ in 0..<200 where server.port == 0 { try await Task.sleep(nanoseconds: 20_000_000) }
        precondition(server.port != 0)
        server.set("""
        <!doctype html><title>Vendor applications</title><style>body{background:white} tr.row{cursor:pointer} td{padding:6px} .card{cursor:pointer;padding:8px}</style>
        <table><tbody>
        <tr class="row" id="rowB"><td>QA Vendor B</td><td>rejected</td></tr>
        <tr class="row" id="rowA"><td>QA Vendor A</td><td><span>added</span></td></tr>
        </tbody></table>
        <div class="card"><span>Package card</span> <button>Favourite</button></div>
        <label style="cursor:pointer"><input type="checkbox"> Remember</label>
        <p id="out">Nothing opened</p>
        <script>for (const row of document.querySelectorAll('tr.row')) row.addEventListener('click', () => { document.getElementById('out').textContent = 'Opened ' + row.id; });</script>
        """)
        let (session, window) = offscreenSession()
        defer { session.close(); window.close() }
        session.load(URL(string: "http://127.0.0.1:\(server.port)/applications")!)
        let listed = try await snapshot(containing: "Nothing opened", in: session, attempts: 100)
        let lines = listed.split(separator: "\n").map(String.init)
        let rowA = lines.first { $0.contains("] clickable \"QA Vendor A") }
        XCTAssertNotNil(rowA, "the row that opens with the mouse is listed as clickable:\n\(listed)")
        XCTAssertTrue(lines.contains { $0.contains("] clickable \"QA Vendor B") }, listed)
        XCTAssertTrue(lines.contains { $0.contains("] clickable \"Package card") } && lines.contains { $0.contains("] button \"Favourite\"") },
                      "a clickable card is listed, and so is the button inside it:\n\(listed)")
        XCTAssertFalse(lines.contains { $0.contains("] td ") || $0.contains("] span ") || $0.contains("] label ") || $0.contains("clickable \"Remember") },
                       "the cells and text of a row, and a label, are not listed on their own:\n\(listed)")
        guard let line = rowA, let end = line.firstIndex(of: "]") else { return }
        let ref = String(line[line.index(after: line.startIndex)..<end])
        let clicked = await BrowserAgentExecutor.run("browser_click", ["ref": ref], in: session)
        XCTAssertFalse(clicked.isError, clicked.text)
        let after = try await snapshot(containing: "Opened rowA", in: session, attempts: 50)
        XCTAssertTrue(after.contains("Opened rowA"), "a click on the row's reference opens it:\n\(after)")
    }

    @MainActor func testCrossOriginFrames() async throws {
        let check = CheckTally()
        let root = FrameServer(), child = FrameServer(), nested = FrameServer()
        try root.start(); try child.start(); try nested.start()
        defer { root.stop(); child.stop(); nested.stop() }
        for _ in 0..<200 { if root.port != 0 && child.port != 0 && nested.port != 0 { break }; try await Task.sleep(nanoseconds: 20_000_000) }
        precondition(root.port != 0 && child.port != 0 && nested.port != 0)
        servePaymentPages(root: root, child: child, nested: nested)
        let (session, window) = offscreenSession()
        defer { session.close(); window.close() }
        session.load(URL(string: "http://127.0.0.1:\(root.port)/page")!)
        let observed = try await snapshot(containing: "Card number", in: session, attempts: 100)
        check(observed.contains("Main page") && observed.contains("## Frame f"), "the main page and a cross-origin payment frame are both observed")
        check(!observed.contains("Hidden tracker"), "hidden frames are not read")
        check(!observed.contains("never-show-this-password"), "secure field values are never exposed")
        guard let card = frameReference("Card number", in: observed), let cvc = frameReference("Security code", in: observed),
              let button = frameReference("Confirm payment fixture", in: observed), let entry = session.agentFrames.entry(for: card) else {
            XCTFail("frame controls are missing"); return
        }
        try await checkCardEntry(session, card: card, cvc: cvc, frame: entry.info, check: check)
        try await checkFrameClicks(session, button: button, frame: entry.info, check: check)
        try await checkFrameEvaluationAndRemoval(session, card: card, check: check)
        XCTAssertEqual(check.failures, 0)
        print("Browser frame hosted checks: \(check.checks)")
    }

    /// The main page with a cross-origin payment frame, which embeds a nested one, and a hidden frame.
    private func servePaymentPages(root: FrameServer, child: FrameServer, nested: FrameServer) {
        nested.set("<button onclick=\"document.body.dataset.clicked=String(event.isTrusted)\">Nested action</button>")
        child.set("""
        <!doctype html><title>Secure payment fixture</title><style>input,button,select{display:block;margin:12px;height:35px}body{background:white}</style>
        <label>Card number<input aria-label="Card number" name="cardnumber" autocomplete="cc-number"></label>
        <input aria-label="Security code" name="cvc" autocomplete="cc-csc">
        <select aria-label="Country"><option>US</option><option>UK</option></select>
        <button onclick="document.body.dataset.clicked=event.isTrusted?'trusted':'script'">Confirm payment fixture</button>
        <input type="password" aria-label="Secret" value="never-show-this-password">
        <iframe title="Nested controls" style="width:300px;height:90px;transform:scale(.8);transform-origin:top left" src="http://127.0.0.1:\(nested.port)/nested"></iframe>
        <script>document.addEventListener('input',e=>{document.body.dataset.trusted=String(e.isTrusted);if(e.target.name==='cardnumber')e.target.value=e.target.value.replace(/[^0-9]/g,'').match(/.{1,4}/g)?.join(' ')||'';})</script>
        """)
        let intro = String(repeating: "<p>Earlier paragraph and unimportant introductory material.</p>", count: 600)
        root.set("""
        <!doctype html><title>Main fixture</title><style>body{background:white}iframe{width:600px;height:450px;border:3px solid black;transform:scale(.9);transform-origin:top left}input{height:30px}</style>
        <h1>Main page</h1><input aria-label="Main name"><iframe title="Secure payment" src="http://127.0.0.1:\(child.port)/card"></iframe>
        <iframe title="Hidden tracker" style="display:none" src="http://127.0.0.1:\(child.port)/hidden"></iframe>
        \(intro)<h2>Late finance evidence</h2><p>Deposit 100 percent. Remaining balance zero.</p><button>Late action</button>
        """)
    }

    @MainActor private func checkCardEntry(_ session: BrowserSession, card: String, cvc: String, frame: WKFrameInfo, check: CheckTally) async throws {
        check(card.hasPrefix("f") && BrowserAgentExecutor.Frames.validRef(card), "child controls have bounded frame-scoped references")
        check(!BrowserAgentExecutor.Frames.validRef("f1:e1'];alert(1)//"), "references cannot become selector script")
        let filled = await BrowserAgentExecutor.run("browser_type", ["ref": card, "value": "4242424242424242"], in: session)
        check(!filled.isError && filled.text.contains("as keystrokes"), "card entry uses the production native text input in the frame")
        _ = await BrowserAgentExecutor.run("browser_type", ["ref": cvc, "value": "123"], in: session)
        let values = try await session.webView.callAsyncJavaScript("return document.querySelector('[name=cardnumber]').value.replaceAll(' ','')==='4242424242424242' && document.body.dataset.trusted==='true';", arguments: [:], in: frame, contentWorld: .page) as? Bool
        check(values == true, "WebKit receives the entire formatted card number and trusted input events")
        let redacted = await BrowserAgentExecutor.run("browser_snapshot", [:], in: session)
        check(!redacted.text.contains("4242424242424242") && !redacted.text.contains("4242 4242 4242 4242") && !redacted.text.contains("value=\"123\""), "card number and CVC values stay out of snapshots")
    }

    @MainActor private func checkFrameClicks(_ session: BrowserSession, button: String, frame: WKFrameInfo, check: CheckTally) async throws {
        let clicked = await BrowserAgentExecutor.run("browser_click", ["ref": button], in: session)
        let trustedClick = try await session.webView.callAsyncJavaScript("return document.body.dataset.clicked;", arguments: [:], in: frame, contentWorld: .page) as? String
        check(!clicked.isError && trustedClick == "trusted", "a frame button receives a correctly projected native click through CSS scaling and borders")
        let snapshot = (await BrowserAgentExecutor.run("browser_snapshot", [:], in: session)).text
        if let nestedRef = frameReference("Nested action", in: snapshot), let nestedEntry = session.agentFrames.entry(for: nestedRef) {
            let clicked = await BrowserAgentExecutor.run("browser_click", ["ref": nestedRef], in: session)
            let trusted = try await session.webView.callAsyncJavaScript("return document.body.dataset.clicked==='true';", arguments: [:], in: nestedEntry.info, contentWorld: .page) as? Bool
            check(!clicked.isError && trusted == true, "nested cross-origin clicks project through both embedding frames")
        } else { check(false, "nested cross-origin controls are observed") }
    }

    @MainActor private func checkFrameEvaluationAndRemoval(_ session: BrowserSession, card: String, check: CheckTally) async throws {
        var snapshot = (await BrowserAgentExecutor.run("browser_snapshot", [:], in: session)).text
        if let country = frameReference("Country", in: snapshot) {
            let local = BrowserAgentExecutor.Frames.localRef(country)
            let selected = await BrowserAgentExecutor.run("browser_evaluate", ["frame_ref": country, "script": "const el=document.querySelector('[data-mv-ref=\"\(local)\"]');el.value='UK';return el.value;"], in: session)
            check(!selected.isError && selected.text.contains("UK"), "frame-specific evaluation selects the actual child control")
        } else { check(false, "child country is observed") }
        _ = try await session.webView.callAsyncJavaScript("window.scrollTo(0,document.documentElement.scrollHeight);return null;", arguments: [:], in: nil, contentWorld: .page)
        snapshot = (await BrowserAgentExecutor.run("browser_snapshot", [:], in: session)).text
        check(String(snapshot.prefix(8000)).contains("Remaining balance zero"), "late visible financial terms survive the QA prompt's 8000-character limit")
        _ = try await session.webView.callAsyncJavaScript("document.querySelectorAll('iframe').forEach(el=>el.remove());return null;", arguments: [:], in: nil, contentWorld: .page)
        _ = await BrowserAgentExecutor.run("browser_snapshot", [:], in: session)
        let stale = await BrowserAgentExecutor.run("browser_type", ["ref": card, "value": "must not reach another page"], in: session)
        check(stale.isError, "removed frame references are rejected rather than retargeted")
    }
}

extension BrowserFrameHostTests {
    func testPasswordRulesAndIsolatedKeychain() {
        checkPasswordHosts()
        checkNeverSaveList()
        checkPasswordCSV()
        checkDownloadNames()
        checkPasswordStore()
    }

    private func checkPasswordHosts() {
        // Hosts and eligibility.
        check("host drops www and case", PasswordRules.host(of: URL(string: "https://WWW.Example.com/login")) == "example.com")
        check("host of nothing", PasswordRules.host(of: nil) == nil)
        check("typed bare host", PasswordRules.host(fromInput: "Dev.Example.com") == "dev.example.com")
        check("typed host with port", PasswordRules.host(fromInput: " localhost:3000 ") == "localhost")
        check("typed address", PasswordRules.host(fromInput: "https://www.example.com/login?x=1") == "example.com")
        check("typed nothing", PasswordRules.host(fromInput: "  ") == nil)
        check("typed spaces inside", PasswordRules.host(fromInput: "not a site") == nil)
        check("https eligible", PasswordRules.isEligible(scheme: "https", host: "example.com"))
        check("http remote not eligible", !PasswordRules.isEligible(scheme: "http", host: "example.com"))
        check("http localhost eligible", PasswordRules.isEligible(scheme: "http", host: "localhost"))
        check("file not eligible", !PasswordRules.isEligible(scheme: "file", host: "localhost"))
    }

    private func checkNeverSaveList() {
        // Never-save list, in its own defaults suite.
        let suiteName = "mv-password-tests-\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: suiteName)!
        defer { suite.removePersistentDomain(forName: suiteName) }
        check("never list starts empty", PasswordRules.neverHosts(suite).isEmpty)
        PasswordRules.neverSave(host: "bank.example", suite)
        check("never list adds", PasswordRules.neverHosts(suite) == ["bank.example"])
        PasswordRules.allowSaving(host: "bank.example", suite)
        check("never list removes", PasswordRules.neverHosts(suite).isEmpty)
    }

    private func checkPasswordCSV() {
        // Chrome CSV.
        let chrome = "\u{FEFF}name,url,username,password,note\r\n"
            + "example,https://www.example.com/login,ann@example.com,\"p,\"\"w\"\"d\",\"a note\nover two lines\"\r\n"
            + "plain,http://insecure.example/,bob,secret,\r\n"
            + "dev,http://localhost:3000/,carol,devpass,\r\n"
            + "empty,https://empty.example/,dave,,\r\n"
            + "\r\n"
        let parsed = PasswordCSV.parse(chrome)
        check("csv parsed", parsed != nil)
        check("csv keeps https and local rows", parsed?.rows.map(\.host) == ["example.com", "localhost"])
        check("csv quoted comma and quotes", parsed?.rows.first?.password == "p,\"w\"d")
        check("csv skips insecure and empty", parsed?.skipped == 2)
        check("csv multi-line note does not shift rows", parsed?.rows.last?.username == "carol")
        check("csv without columns is rejected", PasswordCSV.parse("a,b\n1,2\n") == nil)
        check("csv safari-style columns", PasswordCSV.parse("Title,URL,Username,Password,Notes,OTPAuth\nx,https://a.example,u,p,,\n")?.rows.count == 1)
        check("csv records without trailing newline", PasswordCSV.records("a,b\nc,d") == [["a", "b"], ["c", "d"]])
    }

    private func checkDownloadNames() {
        // Download names.
        let folder = URL(fileURLWithPath: "/tmp/dl")
        var taken: Set<String> = ["/tmp/dl/report.pdf", "/tmp/dl/report 2.pdf"]
        check("free name", BrowserDownloads.freeURL(in: folder, suggestedName: "new.zip") { taken.contains($0.path) }.lastPathComponent == "new.zip")
        check("numbered name", BrowserDownloads.freeURL(in: folder, suggestedName: "report.pdf") { taken.contains($0.path) }.lastPathComponent == "report 3.pdf")
        check("no extension", BrowserDownloads.freeURL(in: folder, suggestedName: "LICENSE") { taken.contains($0.path) }.lastPathComponent == "LICENSE")
        check("server cannot pick a folder", BrowserDownloads.freeURL(in: folder, suggestedName: "../../etc/passwd") { _ in false }.path == "/tmp/dl/passwd")
        check("empty name", BrowserDownloads.freeURL(in: folder, suggestedName: "") { _ in false }.lastPathComponent == "download")
        taken = []
    }

    private func checkPasswordStore() {
        // The Keychain store, under a throwaway domain.
        let store = BrowserPasswordStore(domain: "MarkView browser tests \(UUID().uuidString)")
        defer { for login in store.all() { store.delete(host: login.host, username: login.username) } }
        check("store starts empty", store.all().isEmpty)
        checkSavingAndReading(store)
        checkUpdatingAndDeleting(store)
    }

    private func checkSavingAndReading(_ store: BrowserPasswordStore) {
        check("store saves", store.save(host: "a.example", username: "ann", password: "one"))
        check("store saves a second user", store.save(host: "a.example", username: "bob", password: "two"))
        check("store saves another site", store.save(host: "b.example", username: "ann", password: "three"))
        check("store lists all", store.all().count == 3)
        check("store lists without passwords", store.all().allSatisfy { $0.password.isEmpty })
        check("store reads by site", Set(store.logins(for: "a.example").map(\.username)) == ["ann", "bob"])
        check("store never mixes sites", store.logins(for: "b.example").map(\.password) == ["three"])
        check("store has host", store.has(host: "a.example") && !store.has(host: "c.example"))
        check("store keeps a login without a user name", store.save(host: "c.example", username: "", password: "nameless")
              && store.logins(for: "c.example").map(\.password) == ["nameless"] && store.all().contains { $0.host == "c.example" && $0.username.isEmpty })
        check("store deletes it", store.delete(host: "c.example", username: "") && !store.has(host: "c.example"))
    }

    private func checkUpdatingAndDeleting(_ store: BrowserPasswordStore) {
        check("store updates", store.save(host: "a.example", username: "ann", password: "uno") && store.password(host: "a.example", username: "ann") == "uno")
        check("update keeps the count", store.all().count == 3)
        check("store deletes", store.delete(host: "a.example", username: "ann") && store.password(host: "a.example", username: "ann") == nil)
        check("store delete of nothing is fine", store.delete(host: "zzz.example", username: "x"))
        for login in store.all() { store.delete(host: login.host, username: login.username) }
        check("store cleaned up", store.all().isEmpty)
    }
}
