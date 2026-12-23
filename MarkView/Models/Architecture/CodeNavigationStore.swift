import Foundation
import os
import MarkViewCore

/// Navigation state of the code viewer: back/forward history of jumps and the AI
/// answers about selected code. Results reach the viewer through `.codeNavEvent`.
@MainActor
final class CodeNavigationStore {
    struct Place: Equatable { var url: URL; var line: Int }

    /// A symbol clicked in the viewer: its name, and the line of the file it was clicked on.
    struct SymbolSite {
        var name: String
        var line: Int
        var url: URL
        /// The file's path inside the project at `root`.
        var path: String
        var root: URL
    }

    /// A question about lines `start`…`end` of a file. `history` holds the earlier
    /// questions and answers of the same conversation.
    struct SelectionQuestion {
        var id: String
        var question: String
        var snippet: String
        var start: Int
        var end: Int
        var path: String
        var language: String?
        var history: [[String: String]]
        var url: URL
        var root: URL
    }

    private(set) var back: [Place] = []
    private(set) var forward: [Place] = []
    /// The work this store starts (`AR-19`): "lookup" (the symbol search behind go to definition and find usages: the latest wins) and
    /// "answer:<id>" (the AI's answer about a selection). `reset` (a project switch, the window's close) ends them all.
    private let tasks = TaskBag()

    // MARK: - Symbols

    /// ⌘-click / F12: the definition of the symbol; several → a list to choose from. On a
    /// declaration itself, its usages (as in other editors).
    func goToDefinition(_ site: SymbolSite, open: @escaping (URL, Int) -> Void) {
        tasks.store(Task {
            let (name, root) = (site.name, site.root)
            let found = await Task.detached(priority: .userInitiated) { CodeNavigator.find(name, root: root) }.value
            guard !Task.isCancelled else { return }
            showDefinition(of: site, in: found, open: open)
        }, for: "lookup")
    }

    private func showDefinition(of site: SymbolSite, in found: CodeNavigator.Found, open: (URL, Int) -> Void) {
        let ranked = CodeNavigator.rank(found.definitions, from: site.path)
        let onDeclaration = ranked.contains { $0.path == site.path && $0.line == site.line && $0.kind == "definition" }
        if onDeclaration || ranked.isEmpty {
            let usages = CodeNavigator.sortUsages(found.usages, from: site.path)
            send(url: site.url, [
                "type": "usages", "name": site.name, "results": encode(usages), "truncated": found.truncated,
                "note": ranked.isEmpty ? "No definition found in the project — usages:" : "",
            ])
        } else if let only = onlyDeclaration(in: ranked, from: site.path) {
            // One real declaration (test doubles aside): go straight there.
            jump(from: Place(url: site.url, line: site.line), to: site.root.appendingPathComponent(only.path),
                 line: only.line, open: open)
        } else {
            send(url: site.url, ["type": "definitions", "name": site.name, "results": encode(ranked), "truncated": found.truncated])
        }
    }

    private func onlyDeclaration(in ranked: [CodeNavigator.Location], from path: String) -> CodeNavigator.Location? {
        let declarations = ranked.filter { $0.kind == "definition" }
        if declarations.count == 1 { return declarations.first }
        let real = declarations.filter { !CodeNavigator.isTestPath($0.path) || CodeNavigator.isTestPath(path) }
        return real.count == 1 ? real.first : nil
    }

    /// ⌥⌘-click / ⇧F12: every usage of `name`, definitions listed first.
    func findUsages(name: String, url: URL, path: String, root: URL) {
        tasks.store(Task {
            let found = await Task.detached(priority: .userInitiated) { CodeNavigator.find(name, root: root) }.value
            guard !Task.isCancelled else { return }
            let results = CodeNavigator.rank(found.definitions, from: path) + CodeNavigator.sortUsages(found.usages, from: path)
            send(url: url, ["type": "usages", "name": name, "results": encode(results), "truncated": found.truncated, "note": ""])
        }, for: "lookup")
    }

    /// Open a result from the viewer's list, remembering where the user was.
    func jump(from: Place, to target: URL, line: Int, open: (URL, Int) -> Void) {
        back.append(from)
        if back.count > 100 { back.removeFirst(back.count - 100) }
        forward.removeAll()
        open(target, line)
        sendState(url: target)
    }

    func goBack(current: Place, open: (URL, Int) -> Void) {
        guard let place = back.popLast() else { return }
        forward.append(current)
        open(place.url, place.line)
        sendState(url: place.url)
    }

    func goForward(current: Place, open: (URL, Int) -> Void) {
        guard let place = forward.popLast() else { return }
        back.append(current)
        open(place.url, place.line)
        sendState(url: place.url)
    }

    /// Whether the viewer's ◀ ▶ buttons are enabled (sent whenever a file opens).
    func sendState(url: URL) {
        send(url: url, ["type": "state", "back": !back.isEmpty, "forward": !forward.isEmpty])
    }

    func reset() {
        back.removeAll()
        forward.removeAll()
        tasks.cancelAll()
    }

    // MARK: - AI on a selection

    /// Ask the AI about a selection. The answer streams to the viewer.
    func ask(_ question: SelectionQuestion, db: SemanticDatabase?) {
        let request = Self.request(for: question)
        let feed = AnswerFeed(store: self, id: question.id, url: question.url)
        feed.send(done: false, extra: ["activity": "Thinking…"])
        let root = question.root
        tasks.store(Task { await Self.answer(request, into: feed, root: root, db: db) }, for: "answer:" + question.id)
    }

    private static func request(for question: SelectionQuestion) -> CLICompletion.Request {
        let conversation = question.history.suffix(6).map { turn in
            "Q: \(turn["q"] ?? "")\nA: \(turn["a"] ?? "")"
        }.joined(separator: "\n\n")
        var request = CLICompletion.Request(
            project: question.root,
            prompt: """
            File: \(question.path), lines \(question.start)-\(question.end)\(question.language.map { " (\($0))" } ?? "")
            ```
            \(String(question.snippet.prefix(40_000)))
            ```
            \(conversation.isEmpty ? "" : "\nEarlier in this conversation:\n\(conversation)\n")
            Question: \(question.question)
            """,
            systemPrompt: """
            You help an engineer understand a piece of code they selected in their project. The project \
            is the working directory: read other files (Read, Grep, Glob) when the answer depends on how \
            the selected code is called or what it calls, but never modify anything. Answer the question \
            directly and concretely, referring to names and lines of the selection (`path:line` for other \
            files). Use short Markdown: a few paragraphs or bullets and small code blocks only when they help. \
            If you point out a bug or a risk, say how it would show up and how to fix it.
            """ + "\n\n" + ActionOutputLanguage.explanationLine(),
            readableFolder: question.root)
        request.timeout = 600
        return request
    }

    private static func answer(_ request: CLICompletion.Request, into feed: AnswerFeed, root: URL, db: SemanticDatabase?) async {
        do {
            let operation = AIOperation<CLICompletion.Request, String>.text(name: "code-question")
            let (answer, result) = try await operation.execute(request, onDelta: { delta in
                feed.post(delta: delta)
            }, onActivity: { activity in
                guard let label = Self.label(for: activity, root: root) else { return }
                feed.post(activity: label)
            })
            result.record(in: db)
            guard !Task.isCancelled else { return }
            let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
            feed.send(done: true, text: text.isEmpty ? nil : text)
        } catch is CancellationError {
            feed.send(done: true, extra: ["stopped": true])
        } catch {
            feed.send(done: true, extra: ["error": error.localizedDescription])
        }
    }

    /// What the viewer shows for a step of the assistant; nil for steps it does not name.
    private nonisolated static func label(for activity: CLICompletion.Activity, root: URL) -> String? {
        switch activity {
        case .read(let file): return "Reading " + (file.hasPrefix(root.path + "/") ? String(file.dropFirst(root.path.count + 1)) : file)
        case .search(let pattern): return "Searching “\(pattern.prefix(50))”"
        case .run(let command): return "Running " + String(command.prefix(50))
        default: return nil
        }
    }

    func stopAnswer(id: String) {
        tasks.cancel(key: "answer:" + id)
    }

    // MARK: - To the viewer

    private func encode(_ locations: [CodeNavigator.Location]) -> [[String: Any]] {
        locations.prefix(600).map {
            ["path": $0.path, "line": $0.line, "column": $0.column, "text": $0.text, "kind": $0.kind]
        }
    }

    fileprivate func send(url: URL, _ event: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: event),
              let json = String(data: data, encoding: .utf8) else { return }
        // The object is this window's navigator: the viewers of other windows ignore the event.
        NotificationCenter.default.post(name: .codeNavEvent, object: self,
                                        userInfo: ["url": url.standardizedFileURL, "json": json])
    }
}

/// The events of one answer on their way to the viewer. Nothing is sent once the navigation store is gone.
@MainActor
private final class AnswerFeed {
    private weak var store: CodeNavigationStore?
    private let id: String
    private let url: URL
    private let buffer = AnswerBuffer()

    init(store: CodeNavigationStore, id: String, url: URL) {
        self.store = store
        self.id = id
        self.url = url
    }

    /// Text streamed by the assistant, from any thread.
    nonisolated func post(delta: String) {
        Task { @MainActor in
            guard !Task.isCancelled else { return }
            if buffer.append(delta) { send(done: false) }
        }
    }

    /// A step of the assistant, from any thread.
    nonisolated func post(activity label: String) {
        Task { @MainActor in send(done: false, extra: ["activity": label]) }
    }

    /// Without `text`, the event carries what has streamed so far.
    func send(done: Bool, text: String? = nil, extra: [String: Any] = [:]) {
        var event: [String: Any] = ["type": "answer", "id": id, "text": text ?? buffer.text, "done": done]
        event.merge(extra) { _, new in new }
        store?.send(url: url, event)
    }
}

/// Streamed answer text, forwarded at most every 150 ms.
private final class AnswerBuffer: Sendable {
    private struct State: Sendable {
        var value = ""
        var lastSent = Date.distantPast
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    var text: String { state.withLock { $0.value } }

    /// Append `delta`; true when enough time passed to send the text again.
    func append(_ delta: String) -> Bool {
        state.withLock { state in
            state.value += delta
            guard Date().timeIntervalSince(state.lastSent) > 0.15 else { return false }
            state.lastSent = Date()
            return true
        }
    }
}

extension Notification.Name {
    /// A code navigation result or AI answer for the code viewer (userInfo: url, json).
    static let codeNavEvent = Notification.Name("MarkView.codeNavEvent")
}
