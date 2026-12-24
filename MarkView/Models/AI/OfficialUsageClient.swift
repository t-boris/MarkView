import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Official data client (DEC-005, REQ-006)

/// What an assistant's usage reader may do (`UsageTransport`): HTTPS to the assistant's own vendor and commands. Credentials
/// are read read-only on every call by the reader and sent only to that vendor; nothing is stored, logged or refreshed;
/// redirects are refused so a token cannot follow one to another host.
struct OfficialUsageClient: UsageTransport {
    static func fetch(_ agent: CLITool) async -> UsageFetchResult {
        guard let usage = agent.provider.usage else { return .failed(reason: "no usage source", retryAfter: nil) }
        return await usage.fetchOfficial(using: OfficialUsageClient())
    }

    func http(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await Self.session.data(for: request, delegate: NoRedirects.shared)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    func run(_ executable: String, _ arguments: [String], stdin: Data?, timeout: TimeInterval) async -> UsageCommandResult {
        let result = await CLIToolLocator.run(executable, arguments, stdin: stdin, timeout: timeout)
        return UsageCommandResult(exitCode: result.exitCode, stdout: result.stdout, stderr: result.stderr)
    }

    func resolve(_ tool: CLITool) -> String? { CLIToolLocator.resolve(tool) }

    /// No cookies, no cache, nothing written to disk.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        static let shared = NoRedirects()
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
