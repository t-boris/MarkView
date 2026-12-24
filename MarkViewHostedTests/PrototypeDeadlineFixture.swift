import Foundation
import XCTest
@testable import MarkView

/// Deterministic assistant responses at the scoped provider boundary; app request and result types stay real.
enum PrototypeAssistantFixture {
    typealias Request = CLICompletion.Request
    typealias Result = CLICompletion.Result
    typealias Activity = CLICompletion.Activity
    typealias Failure = CLICompletion.Failure
    actor Audit {
        var labels: Set<String> = []
        /// The last prompt and system prompt sent under each label.
        var prompts: [String: String] = [:]
        var systems: [String: String] = [:]
        /// The effort asked for under each label.
        var efforts: [String: String] = [:]
        /// How many runs each label had.
        var calls: [String: Int] = [:]
        /// What the fixture app "looks like" to the assistant: "" at creation, "synced" after the code changed,
        /// "failing" when the planner cannot answer (a sync that must restore the previous version).
        var variant = ""
        func record(_ label: String, prompt: String, system: String, effort: String?) {
            labels.insert(label)
            prompts[label] = prompt
            systems[label] = system
            efforts[label] = effort
            calls[label, default: 0] += 1
        }
        /// The shell's two files rebuilt in parts: how many first parts ran at the same time.
        var shellFilesRunning = 0
        var shellFilesPeak = 0
        func reset() { labels = []; prompts = [:]; systems = [:]; efforts = [:]; calls = [:]; shellFilesRunning = 0; shellFilesPeak = 0 }
        /// Holds the first part of a shell file until the other file's first part runs too (or two seconds have passed), so a
        /// build that writes the files one after another never has both in flight.
        func shellFilePart() async throws {
            shellFilesRunning += 1
            shellFilesPeak = max(shellFilesPeak, shellFilesRunning)
            defer { shellFilesRunning -= 1 }
            for _ in 0..<100 where shellFilesRunning < 2 { try await Task.sleep(nanoseconds: 20_000_000) }
        }
        func set(variant: String) { self.variant = variant }
    }
    static let audit = Audit()
    /// The code-mode plan: every screen names its evidence, and the gaps list what the fixture app does
    /// that a standalone prototype cannot (REQ-001).
    static let codeGaps = ["Saving an order posts to /api/orders (src/app.js); the prototype confirms locally.",
                           "The Export button calls window.electron.saveFile (src/app.js); the prototype shows a toast instead."]
    /// The orders screen of code mode: the list is marked with its template (planned), the toolbar with a file
    /// the plan did not name (found by the markup scan), as the screen writer is told to (REQ-007), and a
    /// phantom with a file that does not exist, which the build must drop as a gap rather than link.
    static func ordersScreen(variant: String) -> String {
        let title = variant == "synced" ? "Orders (synced)" : "Orders"
        return "App.register({id: 'orders', render() { return '<div data-mv-component=\"src/index.html\"><h1>\(title)</h1>"
            + "<nav data-mv-component=\"src/toolbar.html\"></nav><span data-mv-component=\"src/phantom.html\"></span></div>'; }});"
    }
    static var fragmentFiles: [String: String] {
        ["index.html": "<head><link rel=\"stylesheet\" href=\"styles.css\"></head>\n<!--SCREENS-->\n",
         "app.js": "window.App = { register() {}, start() {} };",
         "styles.css": "body { color: black; }",
         "data.js": "window.DB = { text: \"" + String(repeating: "escaped\\\"value \u{1F680} ", count: 900) + "\" };\n",
         "screens/orders.js": ordersScreen(variant: ""),
         "components/src-index-html.html": "<main data-mv-component=\"src/index.html\">Orders alone</main>"]
    }
    static func run(_ request: Request, onDelta: (@Sendable (String) -> Void)? = nil,
                    onActivity: (@Sendable (Activity) -> Void)? = nil) async throws -> Result {
        // The provider boundary must receive no deadline for every stage, including follow-ups.
        if let limit = request.timeout { throw Failure.timedOut(try XCTUnwrap(CLITool(rawValue: "claude")), limit) }
        try Task.checkCancellation()
        await audit.record(request.label, prompt: request.prompt, system: request.systemPrompt ?? "", effort: request.effort)
        let variant = await audit.variant
        if variant.hasPrefix("fragments"), let answer = try await fragmentAnswer(request, variant: variant) { return answer }
        if request.label == "prototype:spec" {
            return try Result(text: "# Fixture specification\n\nHome screen.", structured: nil, inputTokens: 1, outputTokens: 1, costUSD: nil)
        }
        let object = try await structuredAnswer(request, variant: variant)
        return try Result(text: "", structured: object, inputTokens: 1, outputTokens: 1, costUSD: nil)
    }

    /// An answer that fails the way the CLI does, with the fixture's reason.
    static func failure(_ reason: String) throws -> Failure {
        Failure.invalidOutput(try XCTUnwrap(CLITool(rawValue: "claude")), reason)
    }

    static func unexpectedRequest() throws -> Failure { try failure("Unexpected fixture request") }
}
