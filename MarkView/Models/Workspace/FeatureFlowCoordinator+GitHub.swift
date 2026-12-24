import AppKit
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The tabs of GitHub items, and what GitHub offers the AI: an issue to start on, a failed run, a pull request's branch.
extension FeatureFlowCoordinator {
    // MARK: - GitHub items

    /// Open GitHub issue #n: its tab when the GitHub integration is on, else the issue page in the browser (repository from the `origin`
    /// remote; nothing is sent to GitHub by the app).
    func openGitHubIssue(_ number: Int) {
        if let slug = gitHub.selectedRepo?.slug {
            openGitHubTab(.issue(number: number, repo: slug, title: "#\(number)"))
            return
        }
        guard let root = project.root else { return }
        tasks.store(Task {
            let remote = await GitHubClient.execute(["remote", "get-url", "origin"], in: root, git: true)
            guard !Task.isCancelled,
                  let slug = GitHubClient.slug(fromRemoteURL: remote.stdout.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let url = URL(string: "https://github.com/\(slug)/issues/\(number)") else { return }
            NSWorkspace.shared.open(url)
        }, for: "openIssueInBrowser")
    }

    /// Open (or switch to) the editor tab of a workflow run or an issue.
    func openGitHubTab(_ item: GitHubItem) {
        guard let root = project.root ?? gitHub.root else { return }
        layout.workspaceArea = .files
        layout.workSection = .git
        switch item {
        case .issue: layout.gitSection = .issues
        case .pullRequest: layout.gitSection = .pullRequests
        case .run: layout.gitSection = .actions
        }
        chrome.showCenter = true
        tabs?.showGitHubTab(item, root: root)
    }

    /// Work on a pull request's code: check its branch out, refusing when the working tree has changes (nothing is stashed or
    /// overwritten). Returns an error to show.
    func checkoutPullRequest(_ number: Int) async -> String? {
        guard let root = gitClient.workingDirectory ?? project.root else { return "No folder open." }
        // Tracked changes only: untracked files (like MarkView's own .dde) do not block a
        // checkout, and git itself refuses one that would overwrite them.
        let status = await GitHubClient.execute(["status", "--porcelain", "--untracked-files=no"], in: root, git: true)
        if !status.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "The working tree has uncommitted changes. Commit or discard them before checking out PR #\(number)."
        }
        let error = await gitHub.perform("Checkout #\(number)") { try await $0.checkout(number) }
        await gitClient.refresh()
        project.refreshFileTree()
        return error
    }

    /// Check out a branch from the branch menu. Returns an error to show.
    func switchBranch(_ name: String) async -> String? {
        let error = await gitClient.switchBranch(name)
        branchChanged()
        return error
    }

    /// Create a branch from the branch menu and check it out. Returns an error to show.
    func createBranch(_ name: String, from base: String?) async -> String? {
        let error = await gitClient.createBranch(name, from: base)
        branchChanged()
        return error
    }

    /// The working copy now holds another branch's files: show them in the tree and open tabs.
    private func branchChanged() {
        project.refreshFileTree()
        tasks.store(Task { [weak self] in await self?.tabs?.reloadChangedOpenFiles(all: true) }, for: "reloadAfterBranchChange")
    }

    /// The branch a pull request comes from, when it is the one checked out.
    private func isCheckedOut(_ number: Int) async -> Bool {
        guard let client = gitHub.client, let pr = try? await client.pullRequest(number) else { return false }
        return pr.headRefName == gitClient.branch
    }

    /// Send a fix request for a pull request's code to the AI terminal, after checking its branch out when needed. Returns an error to
    /// show. `work`: one finding is a task with parts, every finding a list of items.
    func fixInPullRequest(_ number: Int?, prompt: String, work: ParallelWork) async -> String? {
        var prompt = prompt
        if let number, gitHub.client != nil {
            if !(await isCheckedOut(number)), let error = await checkoutPullRequest(number) { return error }
        } else if let number {
            // Without the GitHub integration the branch is not checked out for the AI.
            prompt += "\n\nNote: this is pull request #\(number); its branch may not be the one checked out here."
        }
        assistants.sendToAssistant(prompt, submit: true, work: work)
        return nil
    }

    /// "Start with AI" on an issue: a branch for it, then the issue to the AI terminal.
    func startIssueWithAI(_ issue: GHIssue) async -> String? {
        guard let root = gitClient.workingDirectory ?? project.root else { return "No folder open." }
        let slug = String(issue.title.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
            .split(separator: "-").prefix(6).joined(separator: "-")
        let branch = "issue-\(issue.number)" + (slug.isEmpty ? "" : "-" + slug)
        let exists = await GitHubClient.execute(["rev-parse", "--verify", "--quiet", branch], in: root, git: true)
        let result = await GitHubClient.execute(exists.status == 0 ? ["switch", branch] : ["switch", "-c", branch], in: root, git: true)
        if result.status != 0 {
            return "Could not switch to \(branch): " + result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        await gitClient.refresh()
        var prompt = "Work on GitHub issue #\(issue.number) of \(gitHub.selectedRepo?.slug ?? "this repository"): \(issue.title)\n\n"
        prompt += (issue.body ?? "").isEmpty ? "(no description)" : issue.body!
        let comments = (issue.comments ?? []).suffix(10)
        if !comments.isEmpty {
            prompt += "\n\nComments:\n" + comments.map { "- \($0.author?.login ?? "someone"): \($0.body)" }.joined(separator: "\n")
        }
        prompt += "\n\nYou are on branch \(branch). Investigate, implement the change, and summarise what you did."
        assistants.sendToAssistant(prompt, submit: true, work: .parts)
        return nil
    }

    /// "Fix with AI" on a failed run: its failed steps' logs to the AI terminal.
    func fixRunWithAI(_ model: GitHubRunModel) {
        tasks.store(Task { [weak self] in
            await model.loadFailedLogs()
            guard let self, !Task.isCancelled else { return }
            var prompt = model.failureText()
            if let run = model.run, run.headBranch != self.gitClient.branch {
                prompt += "\nNote: the run was on branch \(run.headBranch); the working copy is on \(self.gitClient.branch)."
            }
            prompt += "\nFind the cause in this repository and fix it."
            self.assistants.sendToAssistant(prompt, submit: true, work: .parts)
        }, for: "fixRunWithAI")
    }
}
