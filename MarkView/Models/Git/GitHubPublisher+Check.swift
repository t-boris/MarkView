import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension GitHubPublisher {
    // MARK: Preparing

    func prepare() async {
        phase = .loading
        guard await readRecord(), await hasRepository(), await signIn() else { return }
        await loadOwners()
        guard await adoptOrigin() else { return }
        phase = .choose
    }

    private func readRecord() async -> Bool {
        let loaded = await loadRecord()
        record = loaded.value
        // A record that cannot be read may stand for a repository MarkView already created: publishing on without it could create a
        // second one, so the person decides what to do with the file.
        guard let problem = loaded.problem else { return true }
        phase = .blocked("\(problem) Publishing waits until the file is repaired or removed.")
        return false
    }

    private func loadRecord() async -> StoreLoadResult<GitHubConnectionRecord> {
        let root = root
        return await Task.detached { GitHubConnectionRecord.load(root: root) }.value
    }

    private func hasRepository() async -> Bool {
        guard await git(["rev-parse", "--is-inside-work-tree"]).status == 0 else {
            phase = .blocked("This folder has no Git repository. Initialize one in the Git tab first.")
            return false
        }
        return true
    }

    private func signIn() async -> Bool {
        guard GitHubClient.ghPath() != nil else {
            phase = .needsSignIn("The GitHub CLI (gh) is not installed. Install it with `brew install gh`, then check again.")
            return false
        }
        do {
            account = try await GitHubClient.account(root: root).login
            return true
        } catch {
            phase = .needsSignIn("Sign in to GitHub to create or connect a repository. (\(error.localizedDescription))")
            return false
        }
    }

    /// The accounts a repository can be created under, and the one the dialog starts with.
    private func loadOwners() async {
        let orgs = await GitHubClient.execute(["api", "user/orgs", "--jq", ".[].login"], in: root)
        owners = [account] + orgs.stdout.split(separator: "\n").map(String.init).filter { !$0.isEmpty && $0 != account }
        if let record {
            owner = record.owner
            name = record.name
            visibility = record.visibility
        } else if owner.isEmpty || !owners.contains(owner) {
            owner = account
        }
    }

    /// Origin already set to a GitHub repository: that is the target (never another one).
    private func adoptOrigin() async -> Bool {
        let origin = await git(["remote", "get-url", "origin"]).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !origin.isEmpty else { return true }
        guard let existing = OriginState.githubSlug(fromRemoteURL: origin) else {
            phase = .blocked("This project's origin is \(origin), which is not on GitHub. MarkView never replaces an existing remote — remove or rename it first.")
            return false
        }
        let parts = existing.split(separator: "/").map(String.init)
        if parts.count == 2 { owner = parts[0]; name = parts[1] }
        if !owners.contains(owner) { owners.append(owner) }
        return true
    }

    // MARK: Checking the target (DEC-010)

    /// Look at the chosen repository, the local origin and what would be committed, then ask for
    /// confirmation. Nothing is written.
    func check() async {
        targetProblem = nil
        applyLockedTarget()
        if let problem = ProjectNaming.repoNameProblem(name) { targetProblem = problem; return }
        guard !owner.isEmpty else { targetProblem = "Choose an owner."; return }
        phase = .checking
        let slug = slug
        let origin = await OriginState.of(currentURL: git(["remote", "get-url", "origin"]).stdout, target: slug)
        originSet = origin == .same
        if case .other(let url) = origin {
            return reject("This project's origin already points to \(url). MarkView never replaces a remote — choose that repository or remove the remote first.")
        }
        guard await checkTarget(slug, origin: origin), await reviewCommit() else { return }
        phase = .confirm
    }

    private func applyLockedTarget() {
        guard lockedTarget, let record else { return }
        owner = record.owner
        name = record.name
        visibility = record.visibility
    }

    /// Back to the choices, with what is wrong with the chosen one.
    private func reject(_ problem: String) {
        phase = .choose
        targetProblem = problem
    }

    /// Whether the repository may receive this project; sets `target` when it may.
    private func checkTarget(_ slug: String, origin: OriginState) async -> Bool {
        let view = await GitHubClient.execute(["api", "repos/\(slug)"], in: root)
        if view.status == 0 { return await checkExisting(slug, origin: origin, description: view.stdout) }
        guard view.stderr.contains("HTTP 404") else {
            reject("Could not check \(slug): " + view.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
            return false
        }
        target = .new
        guard visibility != nil else {
            reject("Choose private or public.")
            return false
        }
        return true
    }

    private func checkExisting(_ slug: String, origin: OriginState, description: String) async -> Bool {
        let object = (try? JSONSerialization.jsonObject(with: Data(description.utf8))) as? [String: Any] ?? [:]
        let canPush = (object["permissions"] as? [String: Any])?["push"] as? Bool ?? false
        let existingVisibility = (object["private"] as? Bool ?? true) ? "private" : "public"
        let ours = record?.slug.lowercased() == slug.lowercased() && record?.createdByMarkView == true
        guard canPush else {
            reject("\(slug) already exists and \(account) cannot push to it. Choose another name.")
            return false
        }
        // A repository this project does not push to yet (no origin for it, not created or
        // pushed by MarkView) must be empty.
        if origin == .none, !ours, !(record?.slug.lowercased() == slug.lowercased() && record?.pushed == true) {
            guard await isEmptyRepository(slug) else { return false }
        }
        target = .existing(visibility: existingVisibility, createdByMarkView: ours)
        visibility = existingVisibility
        return true
    }

    /// Someone else's history is never overwritten or merged into (DEC-010).
    /// Only GitHub's "Git Repository is empty" (HTTP 409) counts as empty; any other failure stops.
    private func isEmptyRepository(_ slug: String) async -> Bool {
        let commits = await GitHubClient.execute(["api", "repos/\(slug)/commits?per_page=1"], in: root)
        if commits.status == 0 {
            reject("\(slug) already exists and has its own history. MarkView does not publish into it — choose another name.")
            return false
        }
        guard commits.stderr.contains("HTTP 409") else {
            reject("Could not check whether \(slug) is empty: " + commits.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
            return false
        }
        return true
    }

    /// What the confirmation shows: the files, the branch and whether they are committed.
    private func reviewCommit() async -> Bool {
        files = GitPublication.changedFiles(porcelainZ: await git(["status", "--porcelain", "-z", "--untracked-files=all"]).stdout)
        hasCommits = await git(["rev-parse", "--verify", "--quiet", "HEAD"]).status == 0
        let head = await git(["symbolic-ref", "--short", "HEAD"]).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !head.isEmpty else {
            reject("HEAD is detached. Check out a branch first, then publish it.")
            return false
        }
        branch = head
        // A new project commits its files; a folder with history only pushes unless the user asks.
        commitChanges = !hasCommits
        if hasCommits && commitMessage == "Initial project specification" { commitMessage = "Update from MarkView" }
        if !hasCommits && files.isEmpty {
            reject("There is nothing to publish yet: the project has no files and no commits.")
            return false
        }
        return true
    }
}
