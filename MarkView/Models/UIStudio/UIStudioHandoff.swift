import Foundation

/// Where a change of the session stands in the pull request (DEC-018), kept with its turn.
struct StudioOperationHandoff: Codable, Hashable, Sendable {
    /// The short hash of the last commit made for the turn (the change, or its undo).
    var commit: String? = nil
    var branch: String? = nil
    var number: Int? = nil
    /// Why the change is not in the pull request, or not all the way.
    var problem: String? = nil
}

/// The pull request the changes of UI Studio are collected in (DEC-018): what the header shows of it, and the step that adds a change
/// once it is applied and verified. It works only when the window gives a repository to push to (the GitHub integration is on and
/// signed in); otherwise nothing is committed and nothing is said.
@MainActor
final class StudioHandoff: ObservableObject {
    /// Unowned: the session owns this part. A task of this part starts through `session.startPartTask`, which holds the session until it ends.
    unowned let session: StudioSession

    /// The pull requests being collected, one per branch of the working tree; the one last added to is last.
    @Published private(set) var records: [StudioHandoffRecord]
    /// Why the last change is not in the pull request; nil when it is.
    @Published private(set) var problem: String?

    /// The pull request the header shows.
    var current: StudioHandoffRecord? { records.last }

    /// Adds the files of an applied (or undone) change to the pull request and notes on the turn what came of it.
    func add(_ operation: inout StudioOperation, undone: Bool = false) async {
        guard !operation.files.isEmpty, let repo = session.windowServices?.studioPushRepository() else { return }
        session.busyDetail = "Adding the change to the pull request"
        let outcome = await StudioHandoffGit(root: session.root, repo: repo).add(Self.change(of: operation, undone: undone), to: records)
        records = outcome.records
        problem = outcome.problem
        for note in outcome.notes { session.notice = note }
        if outcome.record != nil || outcome.problem != nil {
            var handoff = operation.handoff ?? StudioOperationHandoff()
            handoff.commit = outcome.commit ?? handoff.commit
            handoff.branch = outcome.record?.branch ?? handoff.branch
            handoff.number = outcome.record?.number ?? handoff.number
            handoff.problem = outcome.problem
            operation.handoff = handoff
        }
        persist()
        session.windowServices?.studioDidChangeBranches()
    }

    /// Asks GitHub once whether the shown pull request is still open, so the header does not offer one that was merged.
    func refresh() {
        guard let record = current, record.number != nil, let repo = session.windowServices?.studioPushRepository() else { return }
        session.startPartTask { session in
            guard let found = await StudioHandoffGit(root: session.root, repo: repo).pullRequest(of: record.branch),
                  let index = self.records.firstIndex(where: { $0.branch == record.branch }),
                  self.records[index].state != found.recordState else { return }
            self.records[index].state = found.recordState
            self.persist()
        }
    }

    /// What the commit of a turn says: the request, what was done, and the checks by name. The checks' details stay out: they may
    /// quote the page.
    static func change(of operation: StudioOperation, undone: Bool) -> StudioHandoffChange {
        let request = operation.request.split(whereSeparator: \.isNewline).first.map(String.init) ?? "UI Studio change"
        let subject = (undone ? "Undo: " : "") + String(request.prefix(undone ? 66 : 72))
        var body: [String] = []
        if operation.request != request { body.append(operation.request) }
        if !undone, !operation.summary.isEmpty { body.append(operation.summary) }
        if !operation.checks.isEmpty {
            body.append(operation.checks.map { ($0.passed ? "Passed: " : "Failed: ") + $0.name }.joined(separator: "\n"))
        }
        return StudioHandoffChange(paths: operation.files.map(\.path), subject: subject, body: body.joined(separator: "\n\n"),
                                   title: "UI Studio: " + String(request.prefix(60)))
    }

    private func persist() {
        let records = records, root = session.root
        session.io.async { StudioStore.saveHandoff(records, root: root) }
    }

    init(session: StudioSession) {
        self.session = session
        records = StudioStore.loadHandoff(session.root)
    }
}
