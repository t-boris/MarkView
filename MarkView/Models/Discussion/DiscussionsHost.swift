import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The Discussions tool of a window: the store of the project's discussions, and the project's assistant answering inside them. The
/// answer streams into `store.live` and becomes a turn when it is finished. The host owns what the answer needs (one request in
/// flight, its event stream) in a `TaskBag`: stopping, switching the folder and closing the window cancel it (`AR-19`).
@MainActor
final class DiscussionsHost {
    let store = DiscussionStore()
    private let project: any ProjectProviding
    /// Brings the Discussions tab forward (the window's own way to open a tool).
    private let showTab: () -> Void
    private let tasks = TaskBag()
    private let runner: AIOperation<CLICompletion.Request, CLICompletion.Result>.Runner

    /// What the assistant's run reports while it is asked, in order, to be applied on the main actor.
    private enum Event: Sendable {
        case delta(String)
        case activity(CLICompletion.Activity)
        case finished(String)
        case stopped
        case failed(String)
    }

    init(project: any ProjectProviding, showTab: @escaping () -> Void, runner: @escaping AIOperation<CLICompletion.Request, CLICompletion.Result>.Runner = AIAssistantRunner.run) {
        self.project = project
        self.showTab = showTab
        self.runner = runner
    }

    /// What opening the Discussions tab does: the store reads the project's folder.
    func prepare(_ root: URL) { store.setRoot(root) }

    /// The folder finished opening. An answer being written for another folder is dropped.
    func projectOpened(_ root: URL) {
        if store.root?.standardizedFileURL != root.standardizedFileURL { tasks.cancelAll() }
        store.setRoot(root)
    }

    /// The window lets go of its folder.
    func projectClosed() {
        tasks.cancelAll()
        store.setRoot(nil)
    }

    /// The window closes: nothing it started goes on.
    func close() { tasks.cancelAll() }

    /// Discussions → ask: the project's assistant reads the project (read-only) and answers inside the conversation,
    /// in the form the question needs. The answer streams into `store.live`, then becomes a turn.
    func ask(_ slug: String, question: String) {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let root = project.root, !text.isEmpty, store.asking == nil,
              let discussion = store.discussions.first(where: { $0.slug == slug }) else { return }
        store.asking = slug
        store.live = DiscussionStore.Live(question: text)
        store.lastError = nil
        let scope = Self.scope(of: discussion, root: root)
        var request = CLICompletion.Request(
            project: project.aiProject ?? root,
            prompt: DiscussionPrompt.prompt(discussion: discussion, question: text, scope: scope.description,
                                            language: ActionOutputLanguage.explanationLine()),
            systemPrompt: DiscussionPrompt.system, readableFolder: scope.readable)
        if scope.readable.standardizedFileURL != root.standardizedFileURL { request.extraReadableFolders = [root] }
        request.effort = "medium"
        request.timeout = 900
        request.label = "discussion"

        let (events, sink) = AsyncStream.makeStream(of: Event.self)
        tasks.store(Task { [weak self] in
            for await event in events { self?.apply(event, slug: slug, question: text) }
        }, for: "events")
        let runner = runner
        tasks.store(Task {
            do {
                let result = try await AIOperation<CLICompletion.Request, CLICompletion.Result>.run(name: "discussion", runner: runner)
                    .execute(request, onDelta: { sink.yield(.delta($0)) }, onActivity: { sink.yield(.activity($0)) }).result
                try Task.checkCancellation()
                sink.yield(.finished(result.text))
            } catch is CancellationError {
                sink.yield(.stopped)
            } catch {
                sink.yield(.failed(error.localizedDescription))
            }
            sink.finish()
        }, for: "ask")
    }

    /// Stops the answer being written; what was written so far is dropped.
    func stop() { tasks.cancel(key: "ask") }

    /// File tree → "Discuss…": a discussion about this file or folder.
    func discuss(about url: URL) {
        guard let root = project.root else { return }
        showTab()
        let rel = project.relativePath(of: url)
        let path = url.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") ? rel : url.path
        if let existing = store.discussions.first(where: { $0.scope == path && $0.turns.isEmpty }) {
            store.selectedSlug = existing.slug
        } else {
            store.create(title: url.lastPathComponent, scope: path)
        }
    }

    private func apply(_ event: Event, slug: String, question: String) {
        switch event {
        case .delta(let delta):
            guard store.asking == slug else { return }
            store.live?.text += delta
            store.live?.status = "Writing the answer"
        case .activity(let activity):
            guard store.asking == slug else { return }
            show(activity)
        case .finished(let text):
            keep(text, slug: slug, question: question)
            endAsking()
        case .stopped:
            endAsking()
        case .failed(let message):
            store.lastError = message
            endAsking()
        }
    }

    /// The live status for what the assistant is doing; a new look at the project drops the text written before it.
    private func show(_ activity: CLICompletion.Activity) {
        switch activity {
        case .read(let path): restartLive(status: DiscussionPrompt.status(read: path))
        case .search(let pattern): restartLive(status: "Searching for \(pattern.prefix(40))")
        case .run: restartLive(status: "Looking at the project")
        case .webSearch, .webFetch: restartLive(status: "Reading the web")
        case .thinking: store.live?.status = "Thinking"
        case .writing, .answerDelta: break
        }
    }

    private func restartLive(status: String) {
        store.live?.status = status
        store.live?.text = ""
    }

    /// The finished answer becomes a turn.
    private func keep(_ text: String, slug: String, question: String) {
        guard let reply = DiscussionPrompt.parse(text),
              store.addTurn(slug, question: question, reply: reply) != nil else {
            store.lastError = "The assistant gave no answer."
            return
        }
    }

    private func endAsking() {
        store.asking = nil
        store.live = nil
    }

    /// Where the conversation looks: the text the assistant is told, and the folder it may read.
    private static func scope(of discussion: Discussion, root: URL) -> (description: String, readable: URL) {
        let raw = discussion.scope ?? ""
        guard !raw.isEmpty else { return ("The whole project (\(root.lastPathComponent))", root) }
        let url = raw.hasPrefix("/") ? URL(fileURLWithPath: raw) : root.appendingPathComponent(raw)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return ("The whole project (\(root.lastPathComponent)); the chosen path \(raw) no longer exists", root)
        }
        let inside = url.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/")
        let readable = inside ? root : (isDirectory.boolValue ? url : url.deletingLastPathComponent())
        return ("\(isDirectory.boolValue ? "The folder" : "The file") `\(raw)`. Stay on it; look elsewhere only when it is needed to answer.", readable)
    }
}
