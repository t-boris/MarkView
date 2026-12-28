// The main Studio session: a change of the request box and its undo become commits of one pull request (DEC-018), built
// beside the working tree.
import Foundation
import XCTest
@testable import MarkView

@MainActor
func runUIStudioSessionPullRequest() async {
    await withUIStudioSessionFlow { run in
        let remote = run.connectRemoteAndStandInGH()
        defer { GitHubClient.setTestGHExecutable(nil); try? FileManager.default.removeItem(at: remote) }
        // The same session without a repository to push to, as with the GitHub integration off: the change is applied and no
        // branch is made.
        run.windowServices.pushRepository = nil
        run.assistant.lock.withLock { run.assistant.edits = [edit("intro", "Everything the team is working on.", "What the team does.")] }
        run.session.change("Shorten the intro")
        _ = await run.idle()
        studioCheck("DEC-018 without a repository to push to a change is applied and nothing is committed",
              run.session.history.last?.status == .applied && run.session.history.last?.handoff == nil
              && studioShell("git for-each-ref refs/heads/ui-studio", in: run.root).1.isEmpty && run.session.handoff.current == nil)

        run.windowServices.pushRepository = GitHubRepo(slug: "example/app", remote: "origin", isUpstream: false)
        guard await run.applyAndVerifyChange() else { return }
        await run.checkChangeIsACommitBesideTheTree()
        await run.checkUndoIsOneMoreCommit()
        await run.session.close()
    }
}

extension StudioSessionFlow {
    private func git(_ command: String) -> String {
        studioShell("git " + command, in: root).1.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A bare remote the project has pushed its branch to, and the stand-in `gh`, in a folder beside the project.
    func connectRemoteAndStandInGH() -> URL {
        let remote = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-remote-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: remote, withIntermediateDirectories: true)
        _ = studioShell("git init -q --bare origin.git", in: remote)
        _ = studioShell("git remote add origin '\(remote.path)/origin.git' && git push -q -u origin HEAD", in: root)
        let script = remote.appendingPathComponent("gh")
        try? handoffStandInGH.write(to: script, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        GitHubClient.setTestGHExecutable(script)
        return remote
    }

    func checkChangeIsACommitBesideTheTree() async {
        watchdog.reached("A verified change is a commit of the pull request")
        let record = session.handoff.current
        let branch = record?.branch ?? "none"
        studioCheck("DEC-018 the turn names its commit and its pull request",
              first.handoff?.commit != nil && first.handoff?.number == 1 && first.handoff?.problem == nil && first.handoff?.branch == branch,
              "\(String(describing: first.handoff))")
        studioCheck("DEC-018 the header shows the pull request and its changes", record.map(UIStudioPullRequestChip.title(of:)) == "Pull request #1 · 1 change"
              && session.handoff.problem == nil, "\(String(describing: record)) \(session.handoff.problem ?? "")")
        // The intro change made before was never committed: it stays modified with the heading, in the same file.
        studioCheck("DEC-018 the working tree stays on its branch with its files modified and nothing staged",
              !git("rev-parse --abbrev-ref HEAD").hasPrefix("ui-studio/") && git("status --porcelain").contains("M web/index.html")
              && git("diff --cached --name-only").isEmpty, git("status --porcelain"))
        studioCheck("DEC-018 the commit holds the file of the change, on the remote too",
              git("show --name-only --format= \(branch)") == "web/index.html" && git("show \(branch):web/index.html").contains("All items")
              && git("rev-parse \(branch)") == git("rev-parse refs/remotes/origin/\(branch)"), git("log --oneline -3 \(branch)"))
        let message = git("log -1 --format=%B \(branch)")
        studioCheck("DEC-018 the commit says the request and its checks by name",
              message.hasPrefix("Rename the heading to All items") && message.contains("Passed: Application rebuilt and reloaded")
              && message.contains("Passed: Scenario restored"), message)
        let kept = await studioWaitUntil(5) { StudioStore.loadHandoff(self.root).first?.number == 1 }
        studioCheck("DEC-018 the pull request is kept for the next session", kept)
    }

    func checkUndoIsOneMoreCommit() async {
        watchdog.reached("Undo is one more commit of the pull request")
        let before = first.handoff?.commit
        session.undo(first.id)
        _ = await idle()
        let undone = session.history.first { $0.id == first.id }
        let branch = session.handoff.current?.branch ?? "none"
        studioCheck("DEC-018 undo is a commit of its own in the same pull request",
              undone?.status == .undone && undone?.handoff?.commit != nil && undone?.handoff?.commit != before
              && session.handoff.current?.changes == 2 && session.handoff.current?.number == 1,
              "\(String(describing: undone?.handoff)) \(String(describing: session.handoff.current))")
        studioCheck("DEC-018 the undo commit says so and puts the file back",
              git("log -1 --format=%s \(branch)") == "Undo: Rename the heading to All items"
              && git("show \(branch):web/index.html").contains("<h1 class=\"title\">Items</h1>")
              && git("rev-list --count HEAD..\(branch)") == "2", git("log --format=%s -3 \(branch)"))
    }
}
