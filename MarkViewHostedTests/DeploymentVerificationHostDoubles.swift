import Foundation
import MarkViewCore
import Network
import os
@testable import MarkView

extension DeploymentVerificationHostTests {
    // MARK: - Test doubles

    struct ScriptedExecutor: DeploymentExecutor {
        let handler: @Sendable (String, String?) -> CommandResult

        func run(_ command: String, stdin: String?, timeout: TimeInterval) async -> CommandResult {
            handler(command, stdin)
        }
    }

    struct ScriptedExecutorFactory: DeploymentExecutorFactory {
        let state: OSAllocatedUnfairLock<@Sendable (String, String?) -> CommandResult>

        init(_ initial: @escaping @Sendable (String, String?) -> CommandResult) {
            self.state = OSAllocatedUnfairLock(initialState: initial)
        }

        func setHandler(_ handler: @escaping @Sendable (String, String?) -> CommandResult) {
            state.withLock { $0 = handler }
        }

        func make(for env: DeploymentEnvironment, projectRoot: URL?) -> DeploymentExecutor {
            let current = state.withLock { $0 }
            return ScriptedExecutor(handler: current)
        }
    }

    final class ScriptedGitHubFetcher: GitHubDeploymentFetching, @unchecked Sendable {
        // unchecked Sendable: `lock` guards `deployments`, `statuses`, and `unavailableReason`.
        private let lock = NSLock()
        private var deployments: [GitHubDeploymentRecord] = []
        private var statuses: [Int64: [GitHubDeploymentStatusRecord]] = [:]
        private var unavailableReason: String?

        func set(deployments: [GitHubDeploymentRecord], statuses: [Int64: [GitHubDeploymentStatusRecord]], unavailableReason: String? = nil) {
            lock.lock()
            self.deployments = deployments
            self.statuses = statuses
            self.unavailableReason = unavailableReason
            lock.unlock()
        }

        func fetchLatest(in root: URL, environment: String) async -> GitHubDeploymentResolution {
            lock.lock()
            let currentDeployments = deployments
            let currentStatuses = statuses
            let failure = unavailableReason
            lock.unlock()
            if let failure {
                return .unavailable(reason: failure)
            }
            return GitHubDeploymentResolver.resolve(
                deployments: currentDeployments,
                statusesByDeploymentID: currentStatuses,
                environment: environment
            )
        }
    }

    final class LoopbackProbeHTTPServer: @unchecked Sendable {
        // unchecked Sendable: `lock` guards `readyPort` and `failed`; `listener` callbacks serialize on `queue`.
        private let queue = DispatchQueue(label: "deployment-verification-loopback-http")
        private let lock = NSLock()
        private let servedSHA: String
        private var listener: NWListener?
        private var readyPort: UInt16 = 0
        private var failed = false

        init(servedSHA: String) {
            self.servedSHA = servedSHA
        }

        func start() async throws -> Int {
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
                    return Int(status.port)
                }
                if status.failed {
                    break
                }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            listener.cancel()
            throw NSError(
                domain: "DeploymentVerificationHostTests",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Local HTTP server did not bind a port"]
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

            let statusLine: String
            let contentType: String
            let body: Data
            if path == "/version" {
                statusLine = "HTTP/1.1 200 OK"
                contentType = "application/json"
                body = Data("{\"revision\":\"\(servedSHA)\"}".utf8)
            } else if path == "/health" {
                statusLine = "HTTP/1.1 200 OK"
                contentType = "text/plain"
                body = Data("ok".utf8)
            } else {
                statusLine = "HTTP/1.1 404 Not Found"
                contentType = "text/plain"
                body = Data()
            }
            let header = "\(statusLine)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            var payload = Data(header.utf8)
            payload.append(body)
            connection.send(content: payload, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
}
