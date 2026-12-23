import AppKit
import WebKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// End-to-End QA: where a player may go, and the requests of the runner's own.

extension QAWebActor {
    // MARK: Requests of the runner's own (preparation only)

    /// An address inside the application under test: relative to it, or absolute on the same scheme, host and port.
    func resolved(_ address: String) throws -> URL {
        guard let origin else { throw QAWebError.badAddress(request.address) }
        guard let url = URL(string: address, relativeTo: origin)?.absoluteURL else { throw QAWebError.badAddress(address) }
        guard url.scheme == origin.scheme, url.host == origin.host, (url.port ?? Self.defaultPort(url)) == (origin.port ?? Self.defaultPort(origin)) else {
            throw QAWebError.outsideApp(url.absoluteString)
        }
        return url
    }

    private static func defaultPort(_ url: URL) -> Int { url.scheme == "https" ? 443 : 80 }

    func send(_ action: QAAction) async throws -> String {
        let url = try resolved(action.url)
        var urlRequest = URLRequest(url: url, timeoutInterval: 20)
        urlRequest.httpMethod = action.method.isEmpty ? "GET" : action.method
        if !action.text.isEmpty {
            urlRequest.httpBody = Data(action.text.utf8)
            let first = action.text.trimmingCharacters(in: .whitespacesAndNewlines).first
            urlRequest.setValue(first == "{" || first == "[" ? "application/json" : "application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: urlRequest)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let body = String(decoding: data.prefix(600), as: UTF8.self)
        return "HTTP \(status)" + (body.isEmpty ? "" : ": " + body)
    }
}
