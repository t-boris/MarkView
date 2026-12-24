import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Connects a local project to GitHub (REQ-003): the signed-in account and its owners, an
/// explicit name and visibility (DEC-010, DEC-017), checks of the target, the local origin and
/// the repository's history, a reviewed initial commit, a linked push, and MarkView's GitHub
/// integration turned on for it (DEC-018, DEC-020). Used right after bootstrap and later from
/// the Git tab or the File menu. Progress is kept in `.dde/github-connection.json`, so a retry
/// continues with the same repository and never creates a second one (DEC-019).
@MainActor
final class GitHubPublisher: ObservableObject {
    enum Phase: Equatable {
        case loading
        /// gh is missing or nobody is signed in.
        case needsSignIn(String)
        /// The folder cannot be published as it is (no Git repository, another origin…).
        case blocked(String)
        case choose
        case checking
        case confirm
        case publishing
        case done(String)
        case failed(String)
    }

    /// What the chosen target is on GitHub.
    enum Target: Equatable {
        case new
        /// Exists and may receive this project: created by MarkView for it, or empty with push access.
        case existing(visibility: String, createdByMarkView: Bool)
    }

    let root: URL
    /// The look at GitHub, the check of the target and the publishing the dialog's buttons start: one at a time, a new one replaces the one
    /// in flight, and the dialog going away ends it (`AR-19`). The record in `.dde/github-connection.json` keeps what already happened.
    private let tasks = TaskBag()
    // The setters below are for the steps in `GitHubPublisher+Check.swift` and `+Publish.swift`; views only read them.
    @Published var phase: Phase = .loading
    @Published var account = ""
    @Published var owners: [String] = []
    @Published var owner = ""
    @Published var name: String
    /// "private" or "public"; nil until the user chooses (DEC-010).
    @Published var visibility: String?
    @Published var target: Target?
    /// Why the chosen name cannot be used, shown next to it.
    @Published var targetProblem: String?
    /// The initial commit's review (DEC-018).
    @Published var files: [String] = []
    @Published var commitMessage = "Initial project specification"
    @Published var hasCommits = false
    @Published var branch = "main"
    /// Commit the uncommitted files (always for a first commit; a choice when history exists).
    @Published var commitChanges = true
    /// origin already points to the target: publishing only pushes.
    @Published var originSet = false
    /// The stage running now, for the progress line.
    @Published var progress = ""

    /// Turns MarkView's integration on for this folder and reports whether it found the
    /// repository (nil) or why not.
    let activate: (String) async -> String?
    var record: GitHubConnectionRecord?

    init(root: URL, activate: @escaping (String) async -> String?) {
        self.root = root
        self.activate = activate
        name = ProjectNaming.suggestedRepoName(root.lastPathComponent)
    }

    var slug: String { owner + "/" + name }

    var recordURL: URL { GitHubConnectionRecord.url(root: root) }

    // MARK: Preparing

    /// Starts `prepare` for a button.
    func startPrepare() {
        tasks.store(Task { [weak self] in await self?.prepare() }, for: "step")
    }

    /// Starts `check`: the confirmation of the chosen target, also after a failure (the record keeps what happened, so nothing is created twice).
    func startCheck() {
        tasks.store(Task { [weak self] in await self?.check() }, for: "step")
    }

    /// Starts `publish`.
    func startPublish() {
        tasks.store(Task { [weak self] in await self?.publish() }, for: "step")
    }

    /// Without this record a retry could create a second repository, so a failed write stops publishing.
    func saveRecord(_ record: GitHubConnectionRecord) async throws {
        self.record = record
        let root = root
        try await Task.detached { try record.save(root: root) }.value
    }

    /// MarkView created a repository for this project that is not pushed yet: the target is fixed,
    /// so renaming cannot leave it behind and create another one (DEC-019).
    var lockedTarget: Bool { record?.createdByMarkView == true && record?.pushed == false }

    /// Back from the confirmation to the choices.
    func back() {
        phase = .choose
    }

    func fail(_ message: String) {
        progress = ""
        phase = .failed(message.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: Git

    /// The clone URL in the protocol gh is set up for (https by default).
    func remoteURL(_ slug: String) async -> String {
        let proto = await GitHubClient.execute(["config", "get", "git_protocol", "-h", "github.com"], in: root)
            .stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return proto == "ssh" ? "git@github.com:\(slug).git" : "https://github.com/\(slug).git"
    }

    /// HTTPS pushes use gh's own sign-in, as `gh auth setup-git` would configure — for this
    /// command only, without changing the user's git configuration.
    var credentialArgs: [String] {
        guard let gh = GitHubClient.ghPath() else { return [] }
        return ["-c", "credential.https://github.com.helper=", "-c", "credential.https://github.com.helper=!\"\(gh)\" auth git-credential"]
    }

    func git(_ arguments: [String], timeout: TimeInterval = 60) async -> GitHubClient.Output {
        await GitHubClient.execute(arguments, in: root, git: true, timeout: timeout)
    }
}
