import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension GitHubPublisher {
    // MARK: Publishing (DEC-018, DEC-019, DEC-020)

    func publish() async {
        guard phase == .confirm, let target, let visibility else { return }
        phase = .publishing
        let slug = slug
        var record = connectionRecord(for: slug, visibility: visibility)
        record.updated = Date()
        guard await keep(record) else { return }

        // 1. The repository — created only when it still does not exist.
        if target == .new {
            guard await createRepository(slug, visibility: visibility, record: &record) else { return }
        }

        // 2. The reviewed initial commit.
        guard await commitReviewedFiles() else { return }
        record.committed = true
        guard await keep(record) else { return }

        // 3 and 4. origin, then the linked push.
        guard await linkOrigin(slug), await pushBranch(to: slug) else { return }
        record.pushed = true
        guard await keep(record) else { return }

        // 5. MarkView's GitHub features for this repository.
        await turnOnIntegration(slug)
    }

    /// The record of an earlier attempt at the same repository, or a new one.
    private func connectionRecord(for slug: String, visibility: String) -> GitHubConnectionRecord {
        if let earlier = record, earlier.slug.lowercased() == slug.lowercased() { return earlier }
        return GitHubConnectionRecord(owner: owner, name: name, visibility: visibility, createdByMarkView: false,
                                      committed: false, pushed: false, updated: Date())
    }

    private func keep(_ record: GitHubConnectionRecord) async -> Bool {
        do {
            try await saveRecord(record)
            return true
        } catch {
            fail("Could not save the connection progress: \(error.localizedDescription)")
            return false
        }
    }

    /// A repository that appeared since the check is not taken as ours: Retry checks it again (history, access).
    private func createRepository(_ slug: String, visibility: String, record: inout GitHubConnectionRecord) async -> Bool {
        progress = "Creating \(slug) on GitHub…"
        let exists = await GitHubClient.execute(["api", "repos/\(slug)", "--silent"], in: root).status == 0
        if exists && !record.createdByMarkView {
            fail("\(slug) exists now although it did not a moment ago. Retry to check it again.")
            return false
        }
        if !exists {
            let created = await GitHubClient.execute(["repo", "create", slug, "--" + visibility], in: root, timeout: 120)
            guard created.status == 0 else {
                fail("Could not create \(slug): " + created.stderr)
                return false
            }
        }
        record.createdByMarkView = true
        return await keep(record)
    }

    private func commitReviewedFiles() async -> Bool {
        guard commitChanges && !files.isEmpty else { return true }
        progress = "Committing \(files.count) file\(files.count == 1 ? "" : "s")…"
        let add = await git(["add", "--"] + files)
        guard add.status == 0 else {
            fail("git add failed: " + add.stderr)
            return false
        }
        let message = commitMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        let commit = await git(["commit", "-m", message.isEmpty ? "Initial project specification" : message])
        guard commit.status == 0 else {
            fail("git commit failed: " + (commit.stderr.isEmpty ? commit.stdout : commit.stderr))
            return false
        }
        files = []
        hasCommits = true
        return true
    }

    /// origin: added when missing, kept when it is this repository, never replaced.
    private func linkOrigin(_ slug: String) async -> Bool {
        let remote = await git(["remote", "get-url", "origin"]).stdout
        switch OriginState.of(currentURL: remote, target: slug) {
        case .other(let url):
            fail("origin points to \(url) now; MarkView does not replace it.")
            return false
        case .same:
            return true
        case .none:
            let add = await git(["remote", "add", "origin", await remoteURL(slug)])
            guard add.status == 0 else {
                fail("git remote add failed: " + add.stderr)
                return false
            }
            return true
        }
    }

    /// The linked push, verified against GitHub.
    private func pushBranch(to slug: String) async -> Bool {
        progress = "Pushing \(branch) to \(slug)…"
        let push = await git(credentialArgs + ["push", "-u", "origin", branch], timeout: 180)
        guard push.status == 0 else {
            fail("git push failed: " + push.stderr)
            return false
        }
        let local = await git(["rev-parse", "HEAD"]).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let remoteHead = GitPublication.remoteHead(
            lsRemote: await git(credentialArgs + ["ls-remote", "origin", "refs/heads/\(branch)"], timeout: 60).stdout, branch: branch)
        let upstream = await git(["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"]).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard GitPublication.isPublished(localHead: local, remoteHead: remoteHead, upstream: upstream, branch: branch) else {
            fail("The push finished, but GitHub does not show \(branch) at the local commit yet. Retry to check again.")
            return false
        }
        return true
    }

    private func turnOnIntegration(_ slug: String) async {
        progress = "Turning on GitHub in MarkView…"
        if let problem = await activate(slug) {
            return fail("Published to \(slug), but MarkView's GitHub features did not start: \(problem)")
        }
        await removeRecord()
        progress = ""
        phase = .done(slug)
    }

    /// The connection is complete, so there is nothing left to resume. A file that stays is read by the next run as
    /// progress already made, which leads to the same repository.
    private func removeRecord() async {
        let url = recordURL
        await Task.detached {
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                AppLog.workspace.error("Could not remove the GitHub connection record: \(error.localizedDescription)")
            }
        }.value
        record = nil
    }
}
