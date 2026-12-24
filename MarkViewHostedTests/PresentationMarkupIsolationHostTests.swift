import Foundation
import Network
import WebKit
import XCTest
@testable import MarkView

/// Generated markup is untrusted (interactive-project-presentation, DEC-004): shown in the tool's web view it runs no script,
/// reaches no server and cannot take the view anywhere else.
@MainActor
final class PresentationMarkupIsolationHostTests: XCTestCase {
    /// A server on this Mac that records the path of every request made to it.
    private final class Listener: @unchecked Sendable {
        private let lock = NSLock()
        private var paths: [String] = []
        private let listener: NWListener

        init() throws {
            listener = try NWListener(using: .tcp, on: .any)
            listener.newConnectionHandler = { [weak self] connection in
                connection.start(queue: .global())
                connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                    let line = String(decoding: data ?? Data(), as: UTF8.self).split(separator: "\r\n").first.map(String.init) ?? "(no request)"
                    self?.lock.withLock { self?.paths.append(line.split(separator: " ").dropFirst().first.map(String.init) ?? line) }
                    let answer = Data("HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
                    connection.send(content: answer, completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }

        var requests: [String] { lock.withLock { paths } }

        func start() async -> UInt16? {
            await withCheckedContinuation { (ready: CheckedContinuation<UInt16?, Never>) in
                listener.stateUpdateHandler = { [listener] state in
                    switch state {
                    case .ready:
                        listener.stateUpdateHandler = nil
                        ready.resume(returning: listener.port?.rawValue)
                    case .failed, .cancelled:
                        listener.stateUpdateHandler = nil
                        ready.resume(returning: nil)
                    default:
                        break
                    }
                }
                listener.start(queue: .global())
            }
        }

        func stop() { listener.cancel() }
    }

    private func settle(_ view: WKWebView, seconds: TimeInterval = 1.5) async {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline || view.isLoading {
            try? await Task.sleep(nanoseconds: 50_000_000)
            if Date() > deadline.addingTimeInterval(10) { return }
        }
    }

    func testGeneratedMarkupRunsNoScriptAndReachesNoServer() async throws {
        let listener = try Listener()
        let started = await listener.start()
        let port = try XCTUnwrap(started)
        defer { listener.stop() }
        let server = "http://127.0.0.1:\(port)"

        // The counter works: a plain request from the test reaches the listener.
        _ = try? await URLSession.shared.data(from: try XCTUnwrap(URL(string: server + "/probe")))
        XCTAssertEqual(listener.requests, ["/probe"])

        let markup = """
        <svg viewBox="0 0 320 220" onload="document.title='ran-onload'">
          <style>@import url('\(server)/import.css'); rect { fill: url('\(server)/fill.svg#a'); background: url('\(server)/bg.png'); }
          @font-face { font-family: f; src: url('\(server)/font.woff'); } text { font-family: f; }</style>
          <image href="\(server)/image.png" width="10" height="10"/>
          <a href="\(server)/link"><text id="label" x="10" y="20">Diagram</text></a>
          <rect width="40" height="20"><animate attributeName="x" from="0" to="100" dur="2s" repeatCount="indefinite"/></rect>
        </svg>
        <img src="\(server)/img.png" onerror="document.title='ran-onerror'">
        <video src="\(server)/video.mp4" autoplay></video>
        <script>document.title = 'ran-script'; fetch('\(server)/fetch');</script>
        <iframe src="\(server)/frame"></iframe>
        <object data="\(server)/object"></object>
        <link rel="stylesheet" href="\(server)/style.css">
        <meta http-equiv="refresh" content="0;url=\(server)/refresh">
        <form action="\(server)/form"><input name="a"></form>
        """
        let coordinator = PresentationMarkupView.Coordinator()
        let view = PresentationMarkupView.makeIsolatedWebView(delegate: coordinator)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 220)
        coordinator.show(markup, in: view)
        await settle(view)

        // The diagram itself is there, read through the app's own evaluation (page scripts are off, the app's are not).
        let label = try await view.evaluateJavaScript("document.getElementById('label') ? document.getElementById('label').textContent : ''")
        XCTAssertEqual(label as? String, "Diagram")
        XCTAssertEqual(view.title ?? "", "", "no script of the markup ran")
        XCTAssertEqual(listener.requests, ["/probe"], "the markup reached the network")

        // The view cannot be taken anywhere else: a navigation is refused before any request is made.
        view.load(URLRequest(url: try XCTUnwrap(URL(string: server + "/navigate"))))
        await settle(view)
        XCTAssertEqual(listener.requests, ["/probe"])
        XCTAssertEqual(view.url?.absoluteString, "about:blank")
        // The page has no channel to native code.
        let handlers = try await view.evaluateJavaScript("window.webkit && window.webkit.messageHandlers ? Object.keys(window.webkit.messageHandlers).length : 0")
        XCTAssertEqual(handlers as? Int, 0)
    }
}
