import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The in-app answer to a question about an environment: MarkView looks (state and logs, read-only), then asks the
/// project's own assistant (`CLICompletion`: no tools, nothing can change) to read that evidence, and shows the
/// answer in the Deployments tab. The assistant in the Agents tab, which can run commands, stays a second step.
@MainActor
final class DeploymentAdvisor: ObservableObject {
    struct Exchange: Identifiable, Equatable {
        enum State: Equatable { case working(String), done, failed(String) }
        let id = UUID()
        let question: String
        var answer = ""
        var state: State
        var evidence: [String] = []
        let at = Date()
    }

    @Published private(set) var exchanges: [String: [Exchange]] = [:]
    private var tasks: [UUID: Task<Void, Never>] = [:]

    func latest(_ env: String) -> Exchange? { exchanges[env]?.last }
    func isWorking(_ env: String) -> Bool { if case .working? = latest(env)?.state { return true } else { return false } }

    private func update(_ envID: String, _ id: UUID, _ change: (inout Exchange) -> Void) {
        guard var list = exchanges[envID], let i = list.firstIndex(where: { $0.id == id }) else { return }
        change(&list[i]); exchanges[envID] = list
    }

    /// One question on its way to an answer: its exchange, what it is about and what was attached.
    private struct Asking {
        let id: UUID
        let question: String
        let env: DeploymentEnvironment
        let root: URL?
        let log: (title: String, text: String)?
    }

    /// `log`: a log the person is reading (sent as evidence too). `record` adds the run to the usage counter.
    func ask(_ question: String, env: DeploymentEnvironment, store: DeploymentStore, log: (title: String, text: String)? = nil,
             record: @escaping @MainActor (CLICompletion.Result) -> Void) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !isWorking(env.id) else { return }
        let exchange = Exchange(question: q, state: .working("Looking at \(env.name)…"))
        var list = exchanges[env.id, default: []]
        list.append(exchange)
        if list.count > 8 { list.removeFirst() }
        exchanges[env.id] = list
        let asking = Asking(id: exchange.id, question: q, env: env, root: store.root, log: log)
        tasks[asking.id] = Task { [weak self] in
            guard let self, let evidence = await self.evidence(for: asking, store: store) else { return }
            await self.answer(asking, from: evidence, store: store, record: record)
            tasks[asking.id] = nil
        }
    }

    /// The state, the logs that matter and what the cloud commands said; nil when the question was stopped meanwhile.
    private func evidence(for asking: Asking, store: DeploymentStore) async -> [(title: String, text: String)]? {
        let env = asking.env
        // 1. The state, now.
        await store.refresh(env.id)
        var evidence: [(title: String, text: String)] = []
        if let log = asking.log { evidence.append(log) }
        // 2. The logs that matter.
        let plan = DeploymentLogs.evidencePlan(question: asking.question, env: env, snapshot: store.states[env.id]?.snapshot)
        for source in plan {
            if Task.isCancelled { return nil }
            update(env.id, asking.id) { $0.state = .working("Reading \(source.title)…") }
            if let read = await logEvidence(source.command, titled: source.title, env: env.id, store: store) { evidence.append(read) }
        }
        // Cloud commands already ran during the look.
        for command in env.cloudCommands {
            guard let out = store.states[env.id]?.cloud[command.id] else { continue }
            evidence.append((command.title, out.result.succeeded ? out.result.stdout : out.result.stderr))
        }
        return evidence
    }

    /// The last lines of one log, or why it could not be read; nil when the command did not run.
    private func logEvidence(_ command: String, titled title: String, env: String,
                             store: DeploymentStore) async -> (title: String, text: String)? {
        guard case .ran(let result) = await store.run(command, on: env, origin: "Ask the AI", purpose: "Read \(title) to answer a question",
                                                      timeout: 40) else { return nil }
        guard result.succeeded else {
            let reason = result.stderr.split(separator: "\n").first.map(String.init) ?? "exit \(result.status)"
            return (title, "(could not be read: \(reason))")
        }
        return (title, result.stdout.split(separator: "\n", omittingEmptySubsequences: false).suffix(90).joined(separator: "\n"))
    }

    /// 3. The assistant reads it.
    private func answer(_ asking: Asking, from evidence: [(title: String, text: String)], store: DeploymentStore,
                        record: @MainActor (CLICompletion.Result) -> Void) async {
        let env = asking.env
        let envID = env.id, id = asking.id
        update(envID, id) { $0.evidence = evidence.map(\.title) }
        update(envID, id) { $0.state = .working("Asking the assistant to read it…") }
        let prompt = DeploymentPrompt.answer(environment: env.name, id: env.id, question: asking.question, report: store.report(for: env.id), evidence: evidence)
        var request = CLICompletion.Request(project: asking.root, prompt: prompt)
        request.timeout = 150
        request.label = "deployments:\(env.id)"
        do {
            let result = try await AIOperation<CLICompletion.Request, CLICompletion.Result>.ask(request, name: "deployments-ask", onDelta: { text in
                // task: hops onto the main actor to append the streamed text; it holds nothing of its own
                Task { @MainActor in self.append(text, to: id, env: envID) }
            })
            update(envID, id) { if $0.answer.isEmpty { $0.answer = result.text }; $0.state = .done }
            record(result)
        } catch is CancellationError {
            update(envID, id) { $0.state = .failed("Stopped.") }
        } catch {
            update(envID, id) { $0.state = .failed(error.localizedDescription) }
        }
    }

    private func append(_ text: String, to id: UUID, env: String) {
        update(env, id) { $0.answer += text; if case .working = $0.state { $0.state = .working("Writing the answer…") } }
    }

    func cancel(_ env: String) {
        guard let current = latest(env) else { return }
        tasks[current.id]?.cancel()
    }

    func clear(_ env: String) { exchanges[env] = nil }

    /// The window closes: every answer being written stops (each shows "Stopped.").
    func close() {
        for task in tasks.values { task.cancel() }
    }
}
