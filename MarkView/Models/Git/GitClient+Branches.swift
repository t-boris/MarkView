import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension GitClient {
    // MARK: - Branches

    /// Check out a branch; a remote branch ("origin/x") gets a local tracking branch.
    /// Git refuses when uncommitted changes would be overwritten. Returns an error to show.
    func switchBranch(_ name: String) async -> String? {
        let args = remoteBranches.contains(name) ? ["switch", "--track", name] : ["switch", name]
        return await branchOperation(args, failure: "Could not switch to \(name)")
    }

    /// Create a branch from `base` (the current commit when nil) and check it out.
    /// A new branch does not track its base, so the first push sets its own upstream.
    func createBranch(_ name: String, from base: String?) async -> String? {
        guard let dir = workingDirectory else { return "No folder open." }
        let check = await GitHubClient.execute(["check-ref-format", "--branch", name], in: dir, git: true)
        guard check.status == 0 else { return "“\(name)” is not a valid branch name." }
        var args = ["switch", "--no-track", "-c", name]
        if let base { args.append(base) }
        return await branchOperation(args, failure: "Could not create \(name)")
    }

    private func branchOperation(_ args: [String], failure: String) async -> String? {
        guard let dir = workingDirectory else { return "No folder open." }
        isOperating = true
        activity = args.contains("-c") ? "Creating the branch…" : "Switching branch…"
        lastError = nil
        let result = await GitHubClient.execute(args, in: dir, git: true)
        isOperating = false
        activity = nil
        await refresh()
        guard result.status != 0 else { return nil }
        let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return detail.isEmpty ? failure + "." : failure + ": " + String(detail.prefix(300))
    }

    /// A quick check while typing a new branch name; `git check-ref-format` decides on create.
    static func isPlausibleBranchName(_ name: String) -> Bool {
        !name.isEmpty
            && !["-", "/"].contains(where: { name.hasPrefix($0) })
            && !["/", ".", ".lock"].contains(where: { name.hasSuffix($0) })
            && !["..", "@{", "//"].contains(where: { name.contains($0) })
            && !name.contains(where: isForbiddenInBranchName)
    }

    private static func isForbiddenInBranchName(_ character: Character) -> Bool {
        if character.isWhitespace || "~^:?*[\\".contains(character) { return true }
        return character.asciiValue.map { $0 < 32 || $0 == 127 } == true
    }

    // MARK: - Init repo

    func initRepo() async {
        guard let dir = workingDirectory else { return }
        _ = await run("git", "init", in: dir)
        await refresh()
    }
}
