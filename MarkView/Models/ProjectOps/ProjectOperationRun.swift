import AppKit
import Combine
import Darwin
import Foundation

@MainActor
final class ProjectOperationRun: ObservableObject, Identifiable {
    let id: String
    let snapshot: ProjectOperation
    let session: TerminalSession
    var terminalObservations: Set<AnyCancellable> = []
    let started = Date()
    weak var presenter: (any ProjectOperationsPresenter)?
    @Published var state = "running"
    @Published var exitCode: Int32?
    @Published var ended: Date?
    @Published var definitionNotice: String?
    @Published var graceSeconds: Int?
    @Published var forced = false
    private(set) var cancelRequested = false
    private var escalation: Task<Void, Never>?

    init(snapshot: ProjectOperation, directory: URL, presenter: (any ProjectOperationsPresenter)? = nil) {
        self.presenter = presenter
        id = snapshot.id
        self.snapshot = snapshot
        session = TerminalSession(directory: directory, title: snapshot.label,
                                  launch: TerminalLaunch(operationCommand: snapshot.command))
    }

    var isActive: Bool { state == "running" || state == "cancelling" }

    func cancel() {
        guard state == "running", session.isRunning else { return }
        cancelRequested = true
        state = "cancelling"
        graceSeconds = 30
        session.signalProcessGroup(SIGINT)
        escalation = Task { [weak self] in
            for remaining in (1...30).reversed() {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, self.state == "cancelling", !Task.isCancelled else { return }
                self.graceSeconds = remaining - 1
            }
            guard let self, self.state == "cancelling" else { return }
            self.session.signalProcessGroup(SIGTERM)
            for remaining in (1...5).reversed() {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard self.state == "cancelling", !Task.isCancelled else { return }
                self.graceSeconds = remaining - 1
            }
            self.forceStop()
        }
    }

    func forceStop() {
        guard isActive else { return }
        cancelRequested = true
        state = "cancelling"
        forced = true
        graceSeconds = nil
        session.signalProcessGroup(SIGKILL)
    }

    func finish(exitCode: Int32) {
        escalation?.cancel()
        escalation = nil
        graceSeconds = nil
        self.exitCode = exitCode
        ended = Date()
        state = cancelRequested ? "cancelled" : exitCode == 0 ? (snapshot.remoteTrigger ? "dispatched" : "succeeded") : "failed"
    }
}

/// The window that shows what the person starts in a project's operations: the console of a run and the editor of a definition.
/// The store is one per project folder, so the windows that show the same folder share the operations and their runs, but each
/// window owns what it has open (BUG-120 and the window-state audit): the store asks the window that started the action.
@MainActor
protocol ProjectOperationsPresenter: AnyObject {
    func showOperationConsole(selecting id: String)
    func showOperationEditor(_ request: ProjectOperationEditRequest)
    /// The window to bring forward when a notification of a finished run is clicked.
    var operationsHostWindow: NSWindow? { get }
}
