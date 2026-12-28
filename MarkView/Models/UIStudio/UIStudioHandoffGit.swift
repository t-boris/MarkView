import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The pull request UI Studio collects its changes in (DEC-018), as it is kept between sessions.
struct StudioHandoffRecord: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable { case open, merged, closed }

    /// The branch built beside the working tree.
    var branch: String
    /// The branch the working tree is on, which the pull request goes into.
    var base: String
    /// The pull request, once it was opened.
    var number: Int? = nil
    var url: String? = nil
    var state = State.open
    /// The commits made on the branch.
    var changes = 0
    /// The files the branch changed, relative to the project folder.
    var paths: [String] = []
}

/// One change as it goes into the pull request: its files and what its commit and its pull request say.
struct StudioHandoffChange: Sendable {
    /// Relative to the project folder.
    var paths: [String]
    var subject: String
    var body: String
    /// The title of the pull request, when this change opens it.
    var title: String
}

/// Git and GitHub for the pull request of UI Studio (DEC-018). The working tree, its branch and its index are never switched or
/// written: a commit is built beside them through an index of its own, as the branch's tree with the files of the change as they
/// are in the working tree. Only bringing the working tree's branch up to a merged pull request moves it, the way a pull does.
struct StudioHandoffGit: Sendable {
    let root: URL
    let repo: GitHubRepo

    static let branchPrefix = "ui-studio/"
    static let pullRequestBody = "Changes made in MarkView UI Studio. Each commit is one request, checked in the running application; "
        + "an undone request is a commit of its own."

    /// What adding one change came to.
    struct Outcome: Sendable {
        /// The pull requests being collected, one per branch of the working tree.
        var records: [StudioHandoffRecord]
        /// The pull request the change went to; nil when it went to none.
        var record: StudioHandoffRecord?
        /// The short hash of the commit made; nil when nothing was committed.
        var commit: String?
        /// Why the change is not in the pull request, or not all the way.
        var problem: String?
        /// What else the person should know (the branch could not be brought up to a merged pull request).
        var notes: [String] = []
    }

    private struct Failure: Error {
        let reason: String
    }

    /// The pull request of a branch, as GitHub lists it.
    struct Found: Decodable, Sendable {
        let number: Int
        let url: String
        let state: String

        var recordState: StudioHandoffRecord.State {
            switch state {
            case "MERGED": return .merged
            case "CLOSED": return .closed
            default: return .open
            }
        }
    }

    // MARK: - Adding a change

    /// Commits the files of one change on the pull request's branch, pushes it and opens the pull request when there is none.
    /// Whatever fails is said in `problem`; what was done before it stays (a commit that was not pushed is pushed with the next one).
    func add(_ change: StudioHandoffChange, to records: [StudioHandoffRecord]) async -> Outcome {
        var outcome = Outcome(records: records)
        do {
            let base = try await currentBranch()
            let known = await openRecord(into: base, &outcome)
            let files = try await committable(change.paths)
            guard !files.isEmpty else { return outcome }
            let created = known == nil
            var current: StudioHandoffRecord
            if let known { current = known } else { current = try await newRecord(into: base) }
            let parent = try await git(["rev-parse", "--verify", created ? "HEAD" : "refs/heads/" + current.branch])
            if let commit = try await commit(files, parent: parent, change) {
                try await git(["update-ref", "-m", "ui-studio: " + change.subject, "refs/heads/" + current.branch, commit, created ? "" : parent])
                current.changes += 1
                current.paths = Array(Set(current.paths).union(files)).sorted()
                outcome.commit = String(commit.prefix(7))
            } else if created {
                // The files are what the branch would start from: nothing to collect yet.
                return outcome
            }
            keep(current, &outcome)
            try await publish(&current, title: change.title, &outcome)
        } catch let failure as Failure {
            outcome.problem = outcome.problem ?? failure.reason
        } catch {
            outcome.problem = outcome.problem ?? error.localizedDescription
        }
        return outcome
    }

    /// What GitHub says of a branch's pull request; nil when it has none or GitHub did not answer.
    func pullRequest(of branch: String) async -> Found? {
        let listed = await GitHubClient.execute(["pr", "list", "-R", repo.slug, "--head", branch, "--state", "all", "--limit", "1",
                                                 "--json", "number,url,state"], in: root, timeout: 20)
        guard listed.status == 0 else { return nil }
        do {
            return try JSONDecoder().decode([Found].self, from: Data(listed.stdout.utf8)).first
        } catch {
            AppLog.browser.error("UIStudio: gh listed the pull request of \(branch, privacy: .public) in a form that was not read: \(error.localizedDescription)")
            return nil
        }
    }

    private func keep(_ record: StudioHandoffRecord, _ outcome: inout Outcome) {
        outcome.records.removeAll { $0.base == record.base }
        outcome.records.append(record)
        outcome.record = record
    }

    private func currentBranch() async throws -> String {
        let named = await GitHubClient.execute(["symbolic-ref", "--quiet", "--short", "HEAD"], in: root, git: true, timeout: 15)
        let branch = named.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard named.status == 0, !branch.isEmpty else {
            throw Failure(reason: "The working tree is not on a branch, so the change was not added to a pull request.")
        }
        return branch
    }

    /// The pull request that collects the changes of `base`, when it still does. One that was merged brings the working tree's
    /// branch up to it first; a merged or closed one, or one whose branch is gone, is forgotten, and the next commit starts a new one.
    private func openRecord(into base: String, _ outcome: inout Outcome) async -> StudioHandoffRecord? {
        guard var record = outcome.records.first(where: { $0.base == base }) else { return nil }
        var open = await succeeds(["rev-parse", "--verify", "--quiet", "refs/heads/" + record.branch])
        if open, let found = await pullRequest(of: record.branch) {
            record.number = found.number
            record.url = found.url
            record.state = found.recordState
            if record.state == .merged {
                if let note = await catchUp(record) { outcome.notes.append(note) }
                // Its commits are in the merged pull request; the branch has no further use.
                _ = await succeeds(["update-ref", "-d", "refs/heads/" + record.branch])
            }
            open = record.state == .open
        }
        outcome.records.removeAll { $0.base == base }
        guard open else { return nil }
        outcome.records.append(record)
        return record
    }

    /// A new branch for the changes of `base`: `ui-studio/<date>-<n>`, the first number no branch here or on the remote has.
    private func newRecord(into base: String) async throws -> StudioHandoffRecord {
        guard await succeeds(["rev-parse", "--verify", "--quiet", "refs/remotes/\(repo.remote)/\(base)"]) else {
            throw Failure(reason: "The branch \(base) is not on GitHub yet. Push it, and UI Studio collects its changes in a pull request into it.")
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let stem = Self.branchPrefix + formatter.string(from: Date()) + "-"
        let listed = try await git(["for-each-ref", "--format=%(refname)", "refs/heads/" + stem + "*", "refs/remotes/\(repo.remote)/" + stem + "*"])
        let taken = listed.split(separator: "\n").compactMap { ref in ref.range(of: stem).flatMap { Int(ref[$0.upperBound...]) } }
        return StudioHandoffRecord(branch: stem + String((taken.max() ?? 0) + 1), base: base)
    }

    /// The files of a change that may be committed: inside the project, outside MarkView's own folder and git's, and not ignored.
    /// An ignored file often holds a secret, so a path git cannot judge stops the commit instead of going into it.
    private func committable(_ paths: [String]) async throws -> [String] {
        let own = [ProjectPaths.localFolderName + "/", ".git/"]
        var files: [String] = []
        for path in paths where !own.contains(where: { path.hasPrefix($0) }) && StudioChanges.validatedURL(path, root: root) != nil {
            // 0: an ignore rule covers the path and git does not track it; 1: it does not.
            let ignored = await GitHubClient.execute(["check-ignore", "-q", "--", path], in: root, git: true, timeout: 15)
            guard [0, 1].contains(ignored.status) else {
                let reason = ignored.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                throw Failure(reason: "git could not say whether \(path) is ignored, so nothing was committed" + (reason.isEmpty ? "." : ": " + reason))
            }
            if ignored.status == 1 { files.append(path) }
        }
        return files
    }

    /// The commit of `files` as they are in the working tree, on top of `parent`; nil when they are what `parent` already has.
    private func commit(_ files: [String], parent: String, _ change: StudioHandoffChange) async throws -> String? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("markview-handoff-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let index = folder.appendingPathComponent("index")
        try await git(["read-tree", parent], index: index)
        try await git(["update-index", "--add", "--remove", "--"] + files, index: index)
        let tree = try await git(["write-tree"], index: index)
        guard try await git(["rev-parse", parent + "^{tree}"]) != tree else { return nil }
        var arguments = ["commit-tree", tree, "-p", parent, "-m", change.subject]
        if !change.body.isEmpty { arguments += ["-m", change.body] }
        return try await git(arguments)
    }

    /// Pushes the branch and opens its pull request when it has none. The record is kept as far as this got. A network that does not
    /// answer ends the push after a minute and a half (Stop on the busy banner ends it at once); the commit stays for the next push.
    private func publish(_ record: inout StudioHandoffRecord, title: String, _ outcome: inout Outcome) async throws {
        do {
            try await git(["push", repo.remote, "refs/heads/\(record.branch):refs/heads/\(record.branch)"], timeout: 90)
        } catch let failure as Failure {
            throw Failure(reason: "Committed on \(record.branch), not pushed: \(failure.reason)")
        }
        guard record.number == nil else { return }
        do {
            if let found = await pullRequest(of: record.branch), found.recordState == .open {
                record.number = found.number
                record.url = found.url
            } else {
                let url = try await GitHubClient(root: root, repo: repo)
                    .createPR(title: title, body: Self.pullRequestBody, base: record.base, head: record.branch, draft: false)
                record.url = url
                record.number = url.split(separator: "/").last.flatMap { Int($0) }
            }
        } catch {
            throw Failure(reason: "Pushed \(record.branch); the pull request was not opened: \(error.localizedDescription)")
        }
        keep(record, &outcome)
    }

    // MARK: - After a merge

    /// Brings the working tree's branch up to the merged pull request, the way a pull does. The files the pull request changed are
    /// still modified in the working tree; those whose content is what was merged are no obstacle. nil when it is done or not needed,
    /// otherwise what to tell the person.
    private func catchUp(_ record: StudioHandoffRecord) async -> String? {
        let target = "refs/remotes/\(repo.remote)/\(record.base)"
        let name = record.number.map { "pull request #\($0)" } ?? "pull request"
        do {
            try await git(["fetch", repo.remote, record.base], timeout: 180)
            let head = try await git(["rev-parse", "HEAD"]), merged = try await git(["rev-parse", target])
            guard head != merged else { return nil }
            guard await succeeds(["merge-base", "--is-ancestor", head, merged]) else {
                return "\(record.base) has commits that are not on GitHub, so it was not brought up to the merged \(name). Pull it yourself."
            }
            let same = await alreadyMerged(record.paths, in: target)
            if !same.isEmpty { try await git(["add", "--"] + same) }
            do {
                try await git(["merge", "--ff-only", target], timeout: 300)
            } catch {
                if !same.isEmpty { _ = await succeeds(["reset", "-q", "--"] + same) }
                throw error
            }
            return nil
        } catch let failure as Failure {
            return "\(record.base) was not brought up to the merged \(name): \(failure.reason)"
        } catch {
            return "\(record.base) was not brought up to the merged \(name): \(error.localizedDescription)"
        }
    }

    /// The paths whose state in the working tree is their state in `target`: the same content, or gone in both.
    private func alreadyMerged(_ paths: [String], in target: String) async -> [String] {
        var same: [String] = []
        for path in paths {
            let there = await GitHubClient.execute(["rev-parse", "--verify", "--quiet", "\(target):./\(path)"], in: root, git: true, timeout: 15)
            let merged = there.status == 0 ? there.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            if FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) {
                if let merged, (try? await git(["hash-object", "--", path])) == merged { same.append(path) }
            } else if merged == nil, await succeeds(["ls-files", "--error-unmatch", "--", path]) {
                same.append(path)
            }
        }
        return same
    }

    // MARK: - git

    /// Runs git in the project folder; the standard output, trimmed. Throws with git's own words when it fails.
    @discardableResult
    private func git(_ arguments: [String], index: URL? = nil, timeout: TimeInterval = 30) async throws -> String {
        let output = await GitHubClient.execute(arguments, in: root, git: true, timeout: timeout,
                                                environment: index.map { ["GIT_INDEX_FILE": $0.path] } ?? [:])
        guard output.status == 0 else {
            let text = (output.stderr.isEmpty ? output.stdout : output.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure(reason: text.isEmpty ? "git \(arguments.first ?? "") failed (exit \(output.status))" : String(text.suffix(400)))
        }
        return output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func succeeds(_ arguments: [String]) async -> Bool {
        await GitHubClient.execute(arguments, in: root, git: true, timeout: 30).status == 0
    }
}
