import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The app around the questions: the tool server they come through and the windows that show them, both above this layer.
@MainActor
protocol AssistantQuestionsHost {
    /// nil: a background call runs without the tools.
    var endpoint: AssistantQuestions.Endpoint? { get }
    func isInFront(_ project: String?) -> Bool
    /// A new question, for the macOS notification when its project has no window in front.
    func announce(_ question: AssistantQuestion)
}

/// The questions of the assistants that work for this app, and who waits for their answers. The rules are `AssistantInbox`; this keeps
/// the waiting calls, the clock of the wait, and the background calls that may ask. One per app: a window shows its project's part.
@MainActor
final class AssistantQuestions: ObservableObject {
    static let shared = AssistantQuestions()

    /// The key of a project folder in the inbox.
    nonisolated static func key(of project: URL?) -> String? { project?.standardizedFileURL.resolvingSymlinksInPath().path }

    /// How the MCP server of a background call is started: this binary and its control socket.
    struct Endpoint {
        let executable: String
        let socket: String
    }
    private var host: (any AssistantQuestionsHost)?

    @Published private(set) var inbox = AssistantInbox() {
        didSet { pendingRecord?.keep(inbox.notices.compactMap(\.question).filter(\.isPending)) }
    }
    private var pendingRecord: PendingQuestionsRecord?

    private struct Call {
        let work: AssistantWork
        let clock: AssistantCallClock
    }
    /// The running calls by the token their MCP server was started with.
    private var calls: [UUID: Call] = [:]
    private var waiting: [UUID: CheckedContinuation<AssistantAnswer?, Never>] = [:]
    private let expiries = TaskBag()
    private let settings: Settings

    init(settings: Settings = .standard) { self.settings = settings }

    /// Whether the person has a window of this project in front of them.
    func isInFront(_ project: String?) -> Bool { host?.isInFront(project) ?? false }

    private var wait: TimeInterval { TimeInterval(max(1, settings.value(Setting.assistantQuestionWaitMinutes)) * 60) }

    // MARK: The start and the end of the app

    /// Connects the questions to the app and shows those that waited when MarkView last went, as no longer relevant, and begins to keep today's.
    func start(host: any AssistantQuestionsHost, record: PendingQuestionsRecord) {
        self.host = host
        for item in record.take() {
            inbox.lost(item.draft, by: item.asker, askedAt: item.askedAt, reason: "MarkView was restarted", now: Date())
        }
        pendingRecord = record
    }

    /// The app is quitting: what still waits now is what the next start shows, although its askers end on the way out.
    func freezeRecord() { pendingRecord = nil }

    // MARK: Asking

    /// Posts the question and waits: the answer, or nil when the asker ended or its call was cancelled. Throws why it cannot be asked.
    func ask(_ draft: AssistantQuestionDraft, by asker: AssistantAsker) async throws -> AssistantAnswer? {
        let question = try inbox.ask(draft, by: asker, wait: wait, now: Date())
        if let deadline = question.deadline { expire(question.id, at: deadline) }
        host?.announce(question)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    withdraw(question.id, reason: Self.stoppedWaiting(asker))
                    continuation.resume(returning: nil)
                } else {
                    waiting[question.id] = continuation
                }
            }
        } onCancel: {
            // task: the asker went away; the question is withdrawn once on the main actor
            Task { @MainActor [weak self] in self?.withdraw(question.id, reason: Self.stoppedWaiting(asker)) }
        }
    }

    private static func stoppedWaiting(_ asker: AssistantAsker) -> String { "\(asker.name) stopped waiting for the answer" }

    private func expire(_ id: UUID, at deadline: Date) {
        expiries.store(Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(max(0, deadline.timeIntervalSinceNow) * 1_000_000_000)) } catch { return }
            guard let self else { return }
            // The Mac may have slept meanwhile: the wall clock decides.
            if let answer = inbox.expire(id, now: max(Date(), deadline)) { deliver(answer, to: id) }
        }, for: id.uuidString)
    }

    // MARK: The person

    /// Returns whether the answer was taken: a settled question takes no second one.
    @discardableResult
    func answer(_ id: UUID, with text: String, in place: AssistantQuestion.Place = .notification) -> Bool {
        guard let answer = inbox.answer(id, with: text, in: place, now: Date()) else { return false }
        deliver(answer, to: id)
        return true
    }

    func dismiss(_ id: UUID) {
        if let answer = inbox.dismiss(id, now: Date()) { deliver(answer, to: id) }
    }

    /// The oldest question of `asker` that still waits: what a line typed in its terminal or conversation answers.
    func pending(of asker: UUID) -> AssistantQuestion? {
        inbox.notices.last { $0.needsAnswer && $0.question?.asker.id == asker }?.question
    }

    private func withdraw(_ id: UUID, reason: String) {
        if inbox.withdraw(id, reason: reason, now: Date()) { deliver(nil, to: id) }
    }

    /// The asker's terminal or step ended.
    func askerEnded(_ asker: UUID, reason: String) {
        guard pending(of: asker) != nil else { return }
        for id in inbox.withdrawAll(of: asker, reason: reason, now: Date()) { deliver(nil, to: id) }
    }

    private func deliver(_ answer: AssistantAnswer?, to id: UUID) {
        expiries.cancel(key: id.uuidString)
        waiting.removeValue(forKey: id)?.resume(returning: answer)
    }

    // MARK: Background works

    func begin(_ work: AssistantWork) { inbox.begin(work.asker, now: Date()) }

    func end(_ work: AssistantWork, _ ending: AssistantNotice.Ending) {
        for id in inbox.end(work.id, ending, now: Date()) { deliver(nil, to: id) }
    }

    func assumptions(of work: AssistantWork) -> [String] { inbox.assumptions(of: work.id) }

    /// Lets one run of `work` reach the person; nil when this app offers no tools (no control socket).
    func open(_ work: AssistantWork, clock: AssistantCallClock) -> (token: UUID, server: AgentMCPServer)? {
        guard let endpoint = host?.endpoint else { return nil }
        let token = UUID()
        calls[token] = Call(work: work, clock: clock)
        let name = AssistantCallTools.serverName
        return (token, AgentMCPServer(name: name, tomlName: name, flag: AssistantCallTools.flag, label: "call", command: endpoint.executable,
                                      args: [AssistantCallTools.flag, "--socket", endpoint.socket, "--window", token.uuidString]))
    }

    func close(_ token: UUID) { calls[token] = nil }

    func isOpen(_ token: UUID) -> Bool { calls[token] != nil }

    /// The question of a background call, by its token; its own time limit stands still meanwhile. Throws `UnknownCall` for a call that ended.
    func ask(_ draft: AssistantQuestionDraft, call token: UUID) async throws -> AssistantAnswer? {
        guard let call = calls[token] else { throw UnknownCall() }
        call.clock.pause()
        defer { call.clock.resume() }
        return try await ask(draft, by: call.work.asker)
    }

    func note(_ text: String, call token: UUID) -> Bool {
        guard let call = calls[token] else { return false }
        return inbox.note(text, by: call.work.id, now: Date())
    }

    struct UnknownCall: Error {}

    // MARK: Cockpit

    /// A finished run left `count` parked items for its owner.
    func itemsWait(_ count: Int, run: UUID, summary: String, project: URL) {
        inbox.itemsWait(count, run: run, name: "Cockpit", project: Self.key(of: project), summary: summary, now: Date())
    }
}

/// The time limit of a run, as the question it asks sees it: the run says how to stop and restart it once it has started.
/// It also knows how long the run has waited for the person, which is not the assistant's work.
// unchecked Sendable: the closures and the waiting time are read and written under `lock`.
final class AssistantCallClock: @unchecked Sendable {
    /// The limit a feature sets around its calls, for the calls made inside it: it stands still with theirs.
    @TaskLocal static var outer: PausableDeadline?
    private let outer = AssistantCallClock.outer
    private let lock = NSLock()
    private var onPause: (@Sendable () -> Void)?
    private var onResume: (@Sendable () -> Void)?
    /// The questions open now: two asked at once are one wait.
    private var open = 0
    private var waitingSince: Date?
    private var waitedBefore: TimeInterval = 0

    /// How long the run has waited for the person by `moment`, a wait still going on included.
    func waited(until moment: Date) -> TimeInterval {
        lock.withLock { waitedBefore + (waitingSince.map { max(0, moment.timeIntervalSince($0)) } ?? 0) }
    }

    func attach(pause: @escaping @Sendable () -> Void, resume: @escaping @Sendable () -> Void) {
        lock.withLock { (onPause, onResume) = (pause, resume) }
    }
    func pause() {
        outer?.pause()
        lock.withLock { () -> (@Sendable () -> Void)? in
            open += 1
            if open == 1 { waitingSince = Date() }
            return onPause
        }?()
    }
    func resume() {
        lock.withLock { () -> (@Sendable () -> Void)? in
            open -= 1
            if open == 0, let since = waitingSince {
                waitedBefore += max(0, Date().timeIntervalSince(since))
                waitingSince = nil
            }
            return onResume
        }?()
        outer?.resume()
    }
}
