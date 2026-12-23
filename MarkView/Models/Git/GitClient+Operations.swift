import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension GitClient {
    // MARK: - Operations

    func stageFile(_ file: String) {
        mutate(["add", "--", file], activity: "Staging…")
    }

    func unstageFile(_ file: String) {
        mutate(["reset", "-q", "HEAD", "--", file], activity: "Unstaging…")
    }

    func stageAll() {
        mutate(["add", "-A"], activity: "Staging everything…")
    }

    /// Run a git command that changes the repository and refresh; a failure is shown, not swallowed.
    private func mutate(_ args: [String], activity label: String) {
        guard let dir = workingDirectory else { return }
        lastError = nil
        activity = label
        start {
            defer { self.activity = nil }
            let result = await self.execute(["git"] + args, in: dir)
            if result.status != 0, !Task.isCancelled { self.lastError = Self.explain(result) }
            // The state of the files first (one quick call): the rows and tree icons follow at once;
            // branches and the log, which these commands do not change, can wait.
            await self.refreshStatus()
            await self.refresh()
        }
    }

    /// The reason a command failed, in a few lines (git writes it to stderr; a hook may use stdout).
    private static func explain(_ result: (status: Int32, output: String, error: String)) -> String {
        let text = (result.error.isEmpty ? result.output : result.error).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "git failed (exit \(result.status))" : String(text.suffix(600))
    }

    func commit(message: String) async -> Bool {
        guard let dir = workingDirectory, !message.isEmpty else { return false }
        isOperating = true
        activity = "Committing (hooks may run)…"
        lastError = nil
        let result = await execute(["git", "commit", "-m", message], in: dir)
        isOperating = false
        activity = nil
        await refresh()
        guard result.status == 0 else {
            // A hook that rejects the commit, a missing identity, nothing staged: say why and keep the message.
            guard !Task.isCancelled else { return false }
            lastError = result.output.contains("nothing to commit") ? "Nothing to commit" : Self.explain(result)
            return false
        }
        return true
    }

    func push() async -> Bool {
        await transfer(["push"], activity: "Pushing…")
    }

    func pull() async -> Bool {
        await transfer(["pull"], activity: "Pulling…")
    }

    /// Push or pull: the network can take a while, so the progress line says what is going on, and a
    /// failure (rejected, no upstream, a hook) is shown with git's own words.
    private func transfer(_ args: [String], activity label: String) async -> Bool {
        guard let dir = workingDirectory else { return false }
        isOperating = true
        activity = label
        lastError = nil
        let result = await execute(["git"] + args, in: dir)
        isOperating = false
        activity = nil
        guard result.status == 0 else {
            if !Task.isCancelled { lastError = Self.explain(result) }
            await refresh()
            return false
        }
        await refresh()
        return true
    }

    func diff(file: String, staged: Bool = false) async -> String {
        guard let dir = workingDirectory else { return "" }
        if staged { return await run("git", "diff", "--cached", "--", file, in: dir) ?? "" }
        return await run("git", "diff", "--", file, in: dir) ?? ""
    }

    func untrackedDiff(file: String) async -> String {
        guard let dir = workingDirectory else { return "" }
        return await run(["git", "diff", "--no-index", "--", "/dev/null", file], in: dir) ?? ""
    }

    /// Files and patch in a commit, including root commits and merge first-parent changes.
    func commitFiles(_ hash: String) async -> [String] {
        guard let dir = workingDirectory else { return [] }
        let output = await run(["git", "diff-tree", "--root", "-m", "--first-parent", "--no-commit-id", "--name-only", "-r", "-z", hash], in: dir) ?? ""
        return output.split(separator: "\0").map(String.init)
    }

    func commitDiff(_ hash: String, file: String) async -> String {
        guard let dir = workingDirectory else { return "" }
        return await run(["git", "show", "--format=", "--first-parent", "--no-ext-diff", hash, "--", file], in: dir) ?? ""
    }

    // MARK: - Actions on single paths (the Changes list's context menu)

    func stage(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        mutate(["add", "--"] + paths, activity: "Staging…")
    }

    func unstage(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        mutate(["reset", "-q", "HEAD", "--"] + paths, activity: "Unstaging…")
    }

    /// Stop tracking a file or folder but keep it on disk (`git rm --cached`).
    func untrack(_ path: String) {
        mutate(["rm", "-r", "--cached", "-q", "--", path], activity: "Untracking…")
    }

    /// Resolve a conflicted file by taking one side wholesale (`ours` or `theirs`), then stage it.
    func resolve(_ path: String, taking side: String) async {
        guard let dir = workingDirectory else { return }
        lastError = nil
        activity = "Taking \(side)…"
        defer { activity = nil }
        var result = await execute(["git", "checkout", "--\(side)", "--", path], in: dir)
        if result.status == 0 { result = await execute(["git", "add", "--", path], in: dir) }
        if result.status != 0, !Task.isCancelled { lastError = Self.explain(result) }
        await refreshStatus()
        await refresh()
    }

    /// Commit only these paths (new files are added first); the message is kept by the caller on failure.
    func commit(paths: [String], message: String) async -> Bool {
        guard let dir = workingDirectory, !message.isEmpty, !paths.isEmpty else { return false }
        isOperating = true
        activity = "Committing (hooks may run)…"
        lastError = nil
        var result = await execute(["git", "add", "--"] + paths, in: dir)
        if result.status == 0 { result = await execute(["git", "commit", "-m", message, "--"] + paths, in: dir) }
        isOperating = false
        activity = nil
        await refresh()
        if result.status != 0, !Task.isCancelled { lastError = Self.explain(result) }
        return result.status == 0
    }

    /// Append `/path` (or `/path/`) to the repository's `.gitignore`, once.
    func ignore(_ path: String, isDirectory: Bool) async {
        guard let dir = workingDirectory else { return }
        let top = await run("git", "rev-parse", "--show-toplevel", in: dir)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // The window closed while git was asked: nothing is written for it now.
        guard !Task.isCancelled else { return }
        let repo = URL(fileURLWithPath: top.isEmpty ? dir.path : top)
        var clean = path
        while clean.hasSuffix("/") { clean.removeLast() }
        let entry = "/" + clean + (isDirectory ? "/" : "")
        let file = repo.appendingPathComponent(".gitignore")
        var text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        if !text.components(separatedBy: "\n").contains(where: { $0.trimmingCharacters(in: .whitespaces) == entry }) {
            if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
            text += entry + "\n"
            do { try AtomicFile.write(text, to: file) } catch {
                lastError = "Couldn't update .gitignore: \(error.localizedDescription)"
                return
            }
        }
        await refresh()
    }

    func discardChanges(_ file: String) {
        guard workingDirectory != nil else { return }
        mutate(["checkout", "--", file], activity: "Discarding changes…")
    }
}
