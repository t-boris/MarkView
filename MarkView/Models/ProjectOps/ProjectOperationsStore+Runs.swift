import AppKit
import Combine
import Foundation
import UserNotifications

/// Keeps the originating window weak across an asynchronous operation-file read.
@MainActor
private final class OperationPresentation {
    weak var presenter: (any ProjectOperationsPresenter)?
    init(_ presenter: (any ProjectOperationsPresenter)?) { self.presenter = presenter }
}

/// Starting, watching and stopping the runs of a project's operations.
extension ProjectOperationsStore {
    func run(id: String, presenter: (any ProjectOperationsPresenter)? = nil) {
        guard !readOnly else { return }
        guard !id.isEmpty, id.count <= 100, id.range(of: "^[a-z0-9]+(?:-[a-z0-9]+)*$", options: .regularExpression) != nil else { return }
        guard runs[id]?.isActive != true else { openPanel(id: id, presenter: presenter); return }
        // One start per operation at a time: the confirmation of the first is on the screen until it is answered.
        let key = "run-" + id
        guard !tasks.contains(key: key) else { return }
        let presentation = OperationPresentation(presenter)
        tasks.store(Task { await confirmAndRun(id: id, presentation: presentation) }, for: key)
    }

    /// Reads the operation fresh from disk, asks for confirmation and starts it. A method of its own
    /// (not a `Task` closure) keeps type-checking cheap for older compilers (Xcode 16 in CI).
    private func confirmAndRun(id: String, presentation: OperationPresentation) async {
        guard let snapshot = await latestDefinition(id: id) else { return }
        let cwd = Self.resolve(snapshot.cwd, root: root)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cwd.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            message = "Working directory is unavailable: \(cwd.path)"
            return
        }
        guard runs[id]?.isActive != true else { openPanel(id: id, presenter: presentation.presenter); return }
        let previous = lastRuns[id]
        let start = UserPrompt(
            title: "Run \(snapshot.label)?",
            detail: Self.confirmationDetails(snapshot: snapshot, cwd: cwd, previous: previous),
            buttons: ["Cancel", "Run"])
        guard prompts.confirm(start, proceedingWith: 1) else { return }
        guard runs[id]?.isActive != true else { openPanel(id: id, presenter: presentation.presenter); return }
        self.start(snapshot, in: cwd, presenter: presentation.presenter)
    }

    /// The operation as the file has it now; nil (with the reason shown) when it cannot be read or is gone.
    private func latestDefinition(id: String) async -> ProjectOperation? {
        let root = self.root
        do {
            let latest = try await Task.detached { try ProjectOperationsFile.read(root: root) }.value
            guard let found = latest.operations.first(where: { $0.id == id && !$0.deleted }) else {
                message = "Operation \(id) is no longer in the operations file."
                return nil
            }
            return found
        } catch {
            fileError = error.localizedDescription
            return nil
        }
    }

    private func start(_ snapshot: ProjectOperation, in cwd: URL, presenter: (any ProjectOperationsPresenter)?) {
        let id = snapshot.id
        let run = ProjectOperationRun(snapshot: snapshot, directory: cwd, presenter: presenter)
        suppressNotifications = false
        runs[id] = run
        presenter?.showOperationConsole(selecting: id)
        revision += 1
        let history = ProjectOperationLastRun(id: id, label: snapshot.label, environment: snapshot.environment,
            command: snapshot.command, cwd: snapshot.cwd, started: run.started, ended: nil, state: "running", exitCode: nil)
        lastRuns[id] = history
        writes.record(history)
        // task: asks the system once for notification permission; it holds nothing of its own and ends with the answer
        if notificationsEnabled { Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) } }
        run.session.exitEvents.sink { [weak self, weak run] code in
            guard let self, let run else { return }
            run.finish(exitCode: code)
            self.recordCompletion(run)
        }.store(in: &run.terminalObservations)
        run.session.launchFailureEvents.sink { [weak self, weak run] reason in
            guard let self, let run else { return }
            run.state = "failed"
            run.ended = Date()
            self.message = "Could not start \(run.snapshot.label): \(reason)"
            self.recordCompletion(run)
        }.store(in: &run.terminalObservations)
        _ = run.session.webView
        run.session.start()
    }

    /// The confirmation text: command, directory, changes since the last run, provenance.
    private static func confirmationDetails(snapshot: ProjectOperation, cwd: URL,
                                            previous: ProjectOperationLastRun?) -> String {
        var details: String = "Command:\n\(snapshot.command)\n\nWorking directory:\n\(cwd.path)"
        if let env = snapshot.environment { details = "Environment: \(env)\n\n" + details }
        details += changeNotice(snapshot: snapshot, previous: previous)
        details += originNotice(snapshot: snapshot)
        let commandChanged: Bool = previous == nil || previous?.command != snapshot.command
        if snapshot.hasExternalOrigin && commandChanged && !snapshot.isEdited {
            details += "\n\nExternal source: " + snapshot.provenance.map(\.location).joined(separator: ", ")
        }
        if snapshot.remoteTrigger { details += "\n\nThis only starts a remote run; MarkView does not track its result." }
        if !snapshot.prerequisites.isEmpty { details += "\n\nPrerequisites: " + snapshot.prerequisites.joined(separator: "; ") }
        return details
    }

    private static func changeNotice(snapshot: ProjectOperation, previous: ProjectOperationLastRun?) -> String {
        guard previous?.command != snapshot.command || previous?.cwd != snapshot.cwd else { return "" }
        var notice = "\n\nNew or changed since your last run on this machine."
        if let previous { notice += "\nPrevious command: \(previous.command)\nPrevious directory: \(previous.cwd)" }
        return notice
    }

    /// Where the command came from: the person, an edit of theirs, or discovery with its confidence and sources.
    private static func originNotice(snapshot: ProjectOperation) -> String {
        if snapshot.origin == "user" { return "\n\nUser-added operation." }
        let locations: String = snapshot.provenance.map(\.location).joined(separator: ", ")
        if snapshot.isEdited {
            let edited = "\n\nUser-edited operation. Discovery confidence does not apply to this command."
            return snapshot.provenance.isEmpty ? edited : edited + "\nOriginally discovered from: " + locations
        }
        let confidence = "\n\nDiscovery confidence: " + (snapshot.confidence ?? "unknown")
        guard !snapshot.provenance.isEmpty else { return confidence }
        let sources: [String] = snapshot.provenance.map { source in
            let line: String = source.line.map { ":\($0)" } ?? ""
            return "\(source.location)\(line) (\(source.kind))"
        }
        return confidence + "\nSource: " + sources.joined(separator: ", ")
    }

    private func recordCompletion(_ run: ProjectOperationRun) {
        let summary = ProjectOperationLastRun(id: run.id, label: run.snapshot.label,
            environment: run.snapshot.environment, command: run.snapshot.command,
            cwd: run.snapshot.cwd, started: run.started, ended: run.ended,
            state: run.state, exitCode: run.exitCode)
        lastRuns[run.id] = summary
        writes.record(summary)
        revision += 1
        guard notificationsEnabled, !suppressNotifications, !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        content.title = root.lastPathComponent + " · " + run.snapshot.label
        let environment = run.snapshot.environment.map { " (\($0))" } ?? ""
        let code = run.state == "failed" ? " (exit \(run.exitCode ?? -1))" : ""
        let untracked: String = run.state == "dispatched" ? " · Remote run is not tracked" : ""
        content.body = "\(run.snapshot.label)\(environment): \(run.state)\(code)\(untracked)"
        content.userInfo = ["projectOperationRoot": root.path, "projectOperationID": run.id]
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "project-operation-\(UUID().uuidString)", content: content, trigger: nil))
    }

    func openPanel(id: String, presenter: (any ProjectOperationsPresenter)? = nil) {
        guard runs[id] != nil || lastRuns[id] != nil else { return }
        presenter?.showOperationConsole(selecting: id)
    }

    func dismiss(id: String) {
        guard runs[id]?.isActive != true else { return }
        runs[id] = nil
        revision += 1
    }

    func cancel(id: String, confirm: Bool = true) {
        guard let run = runs[id], run.state == "running" else { return }
        if confirm {
            let stopRun = UserPrompt(
                title: "Cancel \(run.snapshot.label)?",
                detail: "The target environment may be left partially changed.",
                buttons: ["Keep running", "Cancel operation"])
            guard prompts.confirm(stopRun, proceedingWith: 1) else { return }
        }
        run.cancel()
        revision += 1
    }

    func forceStop(id: String) {
        runs[id]?.forceStop()
        revision += 1
    }

    func cancelForClose() {
        suppressNotifications = true
        for run in runs.values where run.isActive { cancel(id: run.id, confirm: false) }
    }
}
