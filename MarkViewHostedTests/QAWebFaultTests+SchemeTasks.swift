import WebKit
import XCTest
@testable import MarkView

@MainActor
private final class SchemeTaskProbe: NSObject, WKURLSchemeTask {
    let request: URLRequest
    private(set) var callbacks = 0
    private(set) var status: Int?
    private(set) var body = Data()
    var finished: (() -> Void)?

    init(url: URL) { request = URLRequest(url: url) }
    func didReceive(_ response: URLResponse) { callbacks += 1; status = (response as? HTTPURLResponse)?.statusCode }
    func didReceive(_ data: Data) { callbacks += 1; body.append(data) }
    func didFinish() { callbacks += 1; finished?() }
    func didFailWithError(_ error: Error) { callbacks += 1; finished?() }
}

extension QAWebFaultTests {
    @MainActor
    func testStoppedPrototypeSchemeTaskIsNotAnswered() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("markview-scheme-cancel-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "hello".write(to: root.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        let handler = PrototypeSchemeHandler(root: root)
        let webView = WKWebView()
        let url = try XCTUnwrap(PrototypeSchemeHandler.address(of: "index.html"))
        let completed = expectation(description: "a live task is answered")
        let live = SchemeTaskProbe(url: url)
        live.finished = { completed.fulfill() }
        handler.webView(webView, start: live)
        await fulfillment(of: [completed], timeout: 5)
        XCTAssertGreaterThan(live.callbacks, 0)
        XCTAssertEqual(live.status, 200)
        XCTAssertEqual(live.body, Data("hello".utf8))
        let stopped = SchemeTaskProbe(url: url)
        handler.webView(webView, start: stopped)
        handler.webView(webView, stop: stopped)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(stopped.callbacks, 0, "WebKit must never be answered after it stops a task")
    }
}

extension QAWebFaultTests {
    @MainActor
    func testStoppedDataSchemeTaskIsNotAnswered() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("markview-data-cancel-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("data.csv")
        try "a,b\n1,2\n".write(to: file, atomically: true, encoding: .utf8)
        let handler = DataFileSchemeHandler()
        handler.isAllowed = { $0 == file }
        let webView = WKWebView()
        let url = try XCTUnwrap(URL(string: DataFileSchemeHandler.address(of: file)))
        let completed = expectation(description: "a live data task is answered")
        let live = SchemeTaskProbe(url: url)
        live.finished = { completed.fulfill() }
        handler.webView(webView, start: live)
        await fulfillment(of: [completed], timeout: 5)
        XCTAssertGreaterThan(live.callbacks, 0)
        XCTAssertEqual(live.status, 200)
        XCTAssertEqual(live.body, Data("a,b\n1,2\n".utf8))
        let stopped = SchemeTaskProbe(url: url)
        handler.webView(webView, start: stopped)
        handler.webView(webView, stop: stopped)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(stopped.callbacks, 0, "WebKit must not be answered after it stops a data task")
    }
}

extension QAWebFaultTests {
    @MainActor
    func testStoppedDocumentSchemeTaskIsNotAnswered() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("markview-document-cancel-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("picture.png")
        try Data([1, 2, 3]).write(to: file)
        let handler = DocumentFileSchemeHandler()
        handler.allowedRoots = { [root] }
        let webView = WKWebView()
        var components = URLComponents()
        components.scheme = DocumentFiles.scheme
        components.path = file.path
        let url = try XCTUnwrap(components.url)
        let completed = expectation(description: "a live document task is answered")
        let live = SchemeTaskProbe(url: url)
        live.finished = { completed.fulfill() }
        handler.webView(webView, start: live)
        await fulfillment(of: [completed], timeout: 5)
        XCTAssertGreaterThan(live.callbacks, 0)
        XCTAssertEqual(live.status, 200)
        XCTAssertEqual(live.body, Data([1, 2, 3]))
        let stopped = SchemeTaskProbe(url: url)
        handler.webView(webView, start: stopped)
        handler.webView(webView, stop: stopped)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(stopped.callbacks, 0, "WebKit must not be answered after it stops a document task")
    }
}
