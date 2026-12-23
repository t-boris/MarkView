import Foundation
import WebKit

extension BrowserAgentExecutor {
    static func snapshot(_ session: BrowserSession) async -> BrowserAgentTools.Reply {
        let web = session.webView
        guard let main = await pageContent(of: web, in: nil) else { return .error("The page could not be read.") }
        session.agentFrames.beginSnapshot()
        let frames = FrameSections(session: session)
        await frames.collect(main, frame: nil, chain: [], depth: 0)
        let elements = (main["elements"] as? [String] ?? []).joined(separator: "\n")
        let popupHeader = session.hasPendingPopup
            ? "\nPending sign-in popup: Select tab \(session.agentName) in MarkView and click \"Open Sign-In Window\" to complete sign-in."
            : ""
        return BrowserAgentTools.Reply(text: """
        Tab: \(session.agentName)
        URL: \(main["url"] ?? "")
        Title: \(main["title"] ?? "")\(popupHeader)

        ## Visible text
        \(main["viewportText"] ?? "")

        \(frames.sections.joined(separator: "\n\n"))

        ## Elements
        \(elements.isEmpty ? "(none)" : elements)

        ## Text (full-page excerpt; scroll to bring more text into view)
        \(main["text"] ?? "")
        """)
    }

    private static func pageContent(of web: WKWebView, in frame: WKFrameInfo?) async -> [String: Any]? {
        let reply = await script(web, Scripts.snapshot, [:], in: frame) { $0 as? String ?? "" }
        guard !reply.isError, let data = reply.text.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// The sections of a snapshot that describe the page's child frames, each frame once and at most 16 of them.
    @MainActor
    private final class FrameSections {
        private let session: BrowserSession
        private(set) var sections: [String] = []
        private var visited: Set<Int> = []

        init(session: BrowserSession) { self.session = session }

        func collect(_ parent: [String: Any], frame: WKFrameInfo?, chain: [Frames.Hop], depth: Int) async {
            guard depth < 8 else { return }
            for child in parent["frames"] as? [[String: Any]] ?? [] {
                guard visited.count < 16, let token = child["token"] as? String,
                      let entry = session.agentFrames.activate(token, chain: chain + [Frames.Hop(parent: frame, token: token)]),
                      visited.insert(entry.number).inserted,
                      let content = await BrowserAgentExecutor.pageContent(of: session.webView, in: entry.info) else { continue }
                sections.append(section(for: child, entry: entry, content: content))
                await collect(content, frame: entry.info, chain: entry.chain, depth: depth + 1)
            }
        }

        private func section(for child: [String: Any], entry: Frames.Entry, content: [String: Any]) -> String {
            let elements = (content["elements"] as? [String] ?? []).map { line -> String in
                guard line.hasPrefix("[e") else { return line }
                return "[f\(entry.number):" + line.dropFirst()
            }.joined(separator: "\n")
            let title = String((child["title"] as? String ?? "embedded page").prefix(120))
            return "## Frame f\(entry.number): \(title) (\(entry.info.securityOrigin.host))\n\(elements)\n\nVisible text:\n\(content["viewportText"] ?? "")"
        }
    }
}
