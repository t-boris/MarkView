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
    private let illustrator: (@Sendable () async -> PresentationIllustrator.Illustrate?)?

    /// What the assistant's run reports while it is asked, in order, to be applied on the main actor.
    private enum Event: Sendable {
        case beginParticipant(DiscussionParticipant, step: Int, total: Int)
        case delta(String)
        case activity(CLICompletion.Activity)
        case completedParticipant(DiscussionReply, decisions: [String], openQuestions: [String])
        case finishedSingle(String)
        case finishedPanel(decisions: [String], openQuestions: [String], partialError: String?)
        case stopped
        case failed(String)
    }

    init(project: any ProjectProviding, showTab: @escaping () -> Void,
         runner: @escaping AIOperation<CLICompletion.Request, CLICompletion.Result>.Runner = AIAssistantRunner.run,
         illustrator: (@Sendable () async -> PresentationIllustrator.Illustrate?)? = nil) {
        self.project = project
        self.showTab = showTab
        self.runner = runner
        self.illustrator = illustrator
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

    /// Discussions → ask: the project's assistant (or selected expert panel) reads the project (read-only) and answers
    /// inside the conversation, streaming into `store.live` before saving the turn.
    func ask(_ slug: String, question: String, targetParticipantID: String? = nil) {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let root = project.root, !text.isEmpty, store.asking == nil,
              let discussion = store.discussions.first(where: { $0.slug == slug }) else { return }
        let panel: [DiscussionParticipant]
        if let targetID = targetParticipantID, let one = discussion.participants.first(where: { $0.id == targetID }) {
            panel = [one]
        } else {
            panel = discussion.participants
        }
        store.asking = slug
        store.live = DiscussionStore.Live(
            question: text,
            authorName: panel.first?.name,
            authorRole: panel.first?.specialty,
            authorColor: panel.first?.color,
            stepIndex: panel.isEmpty ? 0 : 1,
            stepCount: max(1, panel.count)
        )
        store.lastError = nil

        let scope = Self.scope(of: discussion, root: root)
        let aiProject = project.aiProject ?? root
        let language = ActionOutputLanguage.explanationLine()
        let runner = runner
        let illustratorProvider = illustrator ?? PresentationIllustrator.configured

        let (events, sink) = AsyncStream.makeStream(of: Event.self)
        tasks.store(Task { [weak self] in
            for await event in events { self?.apply(event, slug: slug, question: text) }
        }, for: "events")

        tasks.store(Task { [weak self] in
            let illustrate = await illustratorProvider()
            if panel.isEmpty {
                await self?.runSingle(slug: slug, discussion: discussion, question: text, scope: scope, aiProject: aiProject,
                                      root: root, language: language, runner: runner, illustrate: illustrate, sink: sink)
            } else {
                await self?.runPanel(slug: slug, discussion: discussion, panel: panel, question: text, scope: scope,
                                     aiProject: aiProject, root: root, language: language, runner: runner,
                                     illustrate: illustrate, sink: sink)
            }
            sink.finish()
        }, for: "ask")
    }

    private func makeRequest(discussion: Discussion, question: String, scope: (description: String, readable: URL),
                             aiProject: URL, root: URL, language: String, participant: DiscussionParticipant?,
                             roundReplies: [DiscussionReply], illustrations: Bool) -> CLICompletion.Request {
        var request = CLICompletion.Request(
            project: aiProject,
            prompt: DiscussionPrompt.prompt(discussion: discussion, question: question, scope: scope.description,
                                            language: language, participant: participant, roundReplies: roundReplies),
            systemPrompt: DiscussionPrompt.system(for: participant, visualFirst: discussion.visualFirst,
                                                  illustrations: illustrations),
            readableFolder: scope.readable
        )
        if scope.readable.standardizedFileURL != root.standardizedFileURL { request.extraReadableFolders = [root] }
        request.effort = "medium"
        request.timeout = 900
        request.label = participant.map { "discussion:\($0.id)" } ?? "discussion"
        return request
    }

    private func runSingle(slug: String, discussion: Discussion, question: String, scope: (description: String, readable: URL),
                           aiProject: URL, root: URL, language: String,
                           runner: @escaping AIOperation<CLICompletion.Request, CLICompletion.Result>.Runner,
                           illustrate: PresentationIllustrator.Illustrate?, sink: AsyncStream<Event>.Continuation) async {
        let request = makeRequest(discussion: discussion, question: question, scope: scope, aiProject: aiProject, root: root,
                                  language: language, participant: nil, roundReplies: [], illustrations: illustrate != nil)
        do {
            let result = try await AIOperation<CLICompletion.Request, CLICompletion.Result>.run(name: "discussion", runner: runner)
                .execute(request, onDelta: { sink.yield(.delta($0)) }, onActivity: { sink.yield(.activity($0)) }).result
            try Task.checkCancellation()
            var text = result.text
            if let illustrate {
                let saveMedia: @MainActor @Sendable (Data, String) throws -> Void = { [weak self] data, file in
                    try self?.store.saveMedia(data, as: file, in: slug)
                }
                text = await DiscussionPrompt.resolveImageBlocks(in: text, illustrate: illustrate, save: saveMedia)
            }
            try Task.checkCancellation()
            sink.yield(.finishedSingle(text))
        } catch is CancellationError {
            sink.yield(.stopped)
        } catch {
            sink.yield(.failed(error.localizedDescription))
        }
    }

    private func runPanel(slug: String, discussion: Discussion, panel: [DiscussionParticipant], question: String,
                          scope: (description: String, readable: URL), aiProject: URL, root: URL, language: String,
                          runner: @escaping AIOperation<CLICompletion.Request, CLICompletion.Result>.Runner,
                          illustrate: PresentationIllustrator.Illustrate?, sink: AsyncStream<Event>.Continuation) async {
        var roundReplies: [DiscussionReply] = []
        var allDecisions: [String] = []
        var allQuestions: [String] = []
        var errors: [String] = []

        for (index, participant) in panel.enumerated() {
            if Task.isCancelled {
                sink.yield(.stopped)
                return
            }
            sink.yield(.beginParticipant(participant, step: index + 1, total: panel.count))
            let request = makeRequest(discussion: discussion, question: question, scope: scope, aiProject: aiProject, root: root,
                                      language: language, participant: participant, roundReplies: roundReplies,
                                      illustrations: illustrate != nil)
            do {
                let result = try await AIOperation<CLICompletion.Request, CLICompletion.Result>.run(name: "discussion", runner: runner)
                    .execute(request, onDelta: { sink.yield(.delta($0)) }, onActivity: { sink.yield(.activity($0)) }).result
                try Task.checkCancellation()
                guard let parsed = DiscussionPrompt.parse(result.text) else {
                    errors.append("\(participant.name) gave no answer.")
                    continue
                }
                var body = parsed.answer
                if let illustrate {
                    let saveMedia: @MainActor @Sendable (Data, String) throws -> Void = { [weak self] data, file in
                        try self?.store.saveMedia(data, as: file, in: slug)
                    }
                    body = await DiscussionPrompt.resolveImageBlocks(in: body, illustrate: illustrate, save: saveMedia)
                }
                try Task.checkCancellation()
                let reply = DiscussionReply(
                    participantID: participant.id,
                    authorName: participant.name,
                    authorRole: participant.specialty,
                    authorColor: participant.color,
                    answer: body
                )
                roundReplies.append(reply)
                allDecisions.append(contentsOf: parsed.decisions)
                allQuestions.append(contentsOf: parsed.openQuestions)
                sink.yield(.completedParticipant(reply, decisions: parsed.decisions, openQuestions: parsed.openQuestions))
            } catch is CancellationError {
                sink.yield(.stopped)
                return
            } catch {
                errors.append("\(participant.name): \(error.localizedDescription)")
            }
        }
        if roundReplies.isEmpty {
            sink.yield(.failed(errors.joined(separator: "\n")))
        } else {
            sink.yield(.finishedPanel(decisions: allDecisions, openQuestions: allQuestions,
                                      partialError: errors.isEmpty ? nil : errors.joined(separator: "\n")))
        }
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
        case .beginParticipant(let participant, let step, let total):
            guard store.asking == slug else { return }
            store.live?.authorName = participant.name
            store.live?.authorRole = participant.specialty
            store.live?.authorColor = participant.color
            store.live?.stepIndex = step
            store.live?.stepCount = total
            store.live?.text = ""
            store.live?.status = "\(participant.name) is preparing…"
        case .delta(let delta):
            guard store.asking == slug else { return }
            store.live?.text += delta
            if let author = store.live?.authorName {
                store.live?.status = "\(author) is answering"
            } else {
                store.live?.status = "Writing the answer"
            }
        case .activity(let activity):
            guard store.asking == slug else { return }
            show(activity)
        case .completedParticipant(let reply, _, _):
            guard store.asking == slug else { return }
            store.live?.completedReplies.append(reply)
            store.live?.text = ""
        case .finishedSingle(let text):
            keep(text, slug: slug, question: question)
            endAsking()
        case .finishedPanel(let decisions, let openQuestions, let partialError):
            let replies = store.live?.completedReplies ?? []
            if store.addTurn(slug, question: question, replies: replies, decisions: decisions, openQuestions: openQuestions) == nil {
                store.lastError = partialError ?? "The panel gave no answer."
            } else if let partialError {
                store.lastError = partialError
            }
            endAsking()
        case .stopped:
            endAsking()
        case .failed(let message):
            store.lastError = message.isEmpty ? "The assistant gave no answer." : message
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
