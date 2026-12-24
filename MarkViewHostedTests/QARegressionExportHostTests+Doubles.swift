import Foundation
import Network
import WebKit
import XCTest
@testable import MarkView

// MARK: - Loopback HTTP fixture server

final class RegressionFixtureServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "qa-regression-export-fixture")
    private let lock = NSLock()
    private var routes: [String: String] = [:]
    private var listener: NWListener?
    private var readyPort: UInt16 = 0
    private var failed = false

    func register(_ path: String, html: String) {
        lock.lock()
        routes[path] = html
        lock.unlock()
    }

    func start() async throws -> URL {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.stateUpdateHandler = { [self] state in
            lock.lock()
            defer { lock.unlock() }
            switch state {
            case .ready:
                readyPort = listener.port?.rawValue ?? 0
            case .failed, .cancelled:
                failed = true
            default:
                break
            }
        }
        listener.newConnectionHandler = { [self] connection in
            connection.start(queue: queue)
            receive(connection, Data())
        }
        listener.start(queue: queue)

        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            let status: (port: UInt16, failed: Bool) = lock.withLock { (readyPort, failed) }
            if status.port != 0 {
                guard let url = URL(string: "http://127.0.0.1:\(status.port)") else {
                    throw URLError(.badURL)
                }
                return url
            }
            if status.failed {
                break
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        listener.cancel()
        throw NSError(
            domain: "QARegressionExportHostTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Loopback HTTP fixture server did not start."]
        )
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func receive(_ connection: NWConnection, _ previous: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [self] data, _, isComplete, error in
            var buffer = previous
            if let data { buffer.append(data) }
            if buffer.range(of: Data("\r\n\r\n".utf8)) != nil {
                respond(connection, to: String(decoding: buffer, as: UTF8.self))
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                receive(connection, buffer)
            }
        }
    }

    private func respond(_ connection: NWConnection, to request: String) {
        let requestLine = request.components(separatedBy: "\r\n").first ?? ""
        let target = requestLine.split(separator: " ", maxSplits: 2).dropFirst().first.map(String.init) ?? "/"
        let path = target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"
        let html: String? = lock.withLock { routes[path] }
        let statusLine = html != nil ? "HTTP/1.1 200 OK" : "HTTP/1.1 404 Not Found"
        let body = Data((html ?? "<!doctype html><html><body>Not found</body></html>").utf8)
        let header = "\(statusLine)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        connection.send(
            content: Data(header.utf8) + body,
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { _ in connection.cancel() }
        )
    }
}

// MARK: - Test doubles

final class SpyCommandRunner: QARegressionCommandRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var recordedCommands: [String] = []
    private var result: QARegressionCommandResult

    init(result: QARegressionCommandResult = QARegressionCommandResult(exitCode: 0, stdout: "ok", stderr: "")) {
        self.result = result
    }

    var commands: [String] { lock.withLock { recordedCommands } }

    func reset() {
        lock.withLock { recordedCommands.removeAll() }
    }

    func run(
        command: String,
        workingDirectory: URL,
        environment: [String: String],
        timeout: TimeInterval
    ) async throws -> QARegressionCommandResult {
        lock.withLock {
            recordedCommands.append(command)
            return result
        }
    }
}

final class MockRegressionBrowserDriver: QARegressionBrowserDriver, @unchecked Sendable {
    let backendName = "Mock Browser"
    private let lock = NSLock()
    private var performed: [QARecordedStep] = []
    private var closedFlag = false
    private var checkResult: QARegressionCheckResult

    init(checkResult: QARegressionCheckResult = .failed("Expected condition did not hold.")) {
        self.checkResult = checkResult
    }

    var performedSteps: [QARecordedStep] { lock.withLock { performed } }
    var isClosed: Bool { lock.withLock { closedFlag } }

    func configure(rendering: QARenderingSettings, faults: [QAFault]) async throws {}

    func perform(_ step: QARecordedStep, baseURL: String, environment: [String: String]) async throws {
        lock.withLock { performed.append(step) }
    }

    func evaluate(_ assertion: QABehavioralAssertion, baseURL: String) async throws -> QARegressionCheckResult {
        lock.withLock { checkResult }
    }

    func captureRegion(_ region: QACaptureRegion, rendering: QARenderingSettings) async throws -> Data {
        Data()
    }

    func close() async {
        lock.withLock { closedFlag = true }
    }
}

final class SpyBrowserDriverFactory: QARegressionBrowserDriverFactory, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var drivers: [MockRegressionBrowserDriver] = []
    private let checkResult: QARegressionCheckResult

    init(checkResult: QARegressionCheckResult = .failed("Expected check failed.")) {
        self.checkResult = checkResult
    }

    var makeDriverCount: Int { lock.withLock { count } }
    var createdDrivers: [MockRegressionBrowserDriver] { lock.withLock { drivers } }

    func reset() {
        lock.withLock {
            count = 0
            drivers.removeAll()
        }
    }

    func makeDriver() async throws -> any QARegressionBrowserDriver {
        let driver = MockRegressionBrowserDriver(checkResult: checkResult)
        lock.withLock {
            count += 1
            drivers.append(driver)
        }
        return driver
    }
}
