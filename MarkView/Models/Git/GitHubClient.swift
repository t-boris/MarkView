import Foundation
import os
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// A GitHub repository the workspace talks to: `origin`, or the repository it was forked from.
struct GitHubRepo: Hashable, Sendable {
    /// "owner/name"
    let slug: String
    /// Git remote (name or URL) that pull request heads are fetched from.
    let remote: String
    /// True for the parent of a fork (the `upstream` remote, or GitHub's parent).
    let isUpstream: Bool

    var webURL: URL? { URL(string: "https://github.com/" + slug) }
}

struct GitHubError: LocalizedError, Sendable {
    let message: String
    var errorDescription: String? { message }
}

/// Runs the GitHub CLI for one repository. Everything happens off the main thread; both
/// pipes are drained while `gh` runs, so a large answer (logs, diffs) cannot deadlock it.
struct GitHubClient: Sendable {
    #if MARKVIEW_HOSTED_TEST_HOST
    private static let testGHExecutable = OSAllocatedUnfairLock(initialState: Optional<URL>.none)
    static func setTestGHExecutable(_ executable: URL?) { testGHExecutable.withLock { $0 = executable } }
    #endif
    let root: URL
    let repo: GitHubRepo

    /// `gh` on the PATH the AI CLIs get (Homebrew and friends), or nil.
    static func ghPath() -> String? {
        let path = CLIToolLocator.subprocessPath(toolPath: nil)
        return path.split(separator: ":").map { $0 + "/gh" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    struct Output: Sendable {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    /// Run `gh` (or, with `git: true`, git) in `root` through the shared runner (`Subprocess`). Never waits for a prompt:
    /// stdin is closed and git's terminal prompt is off. A process that hangs (offline, stalled proxy) is ended with its
    /// whole group after `timeout` seconds, and one that answers with more than 64 MB is ended too. `environment` adds
    /// variables for this run (an index file of its own for a commit built beside the working tree).
    static func execute(_ arguments: [String], in root: URL, git: Bool = false, timeout: TimeInterval = 60, ghExecutable: URL? = nil,
                        environment: [String: String] = [:]) async -> Output {
        guard var spec = spec(arguments, in: root, git: git, timeout: timeout, ghExecutable: ghExecutable) else { return missingGitHubCLI }
        if !environment.isEmpty { spec.environment = (spec.environment ?? [:]).merging(environment) { _, added in added } }
        return output(of: await Subprocess.run(spec), timeout: timeout)
    }

    /// `gh` for code that already runs on its own thread (the X-Ray's pull-request sources and
    /// diffs): the runner of `execute`, blocking that thread. Standard output when `gh` exits with 0,
    /// nil otherwise. GitHub is opt-in: `enabled` is `GitHubSettings.enabled`, read on the main
    /// actor by the caller, and while it is false `gh` is not started at all.
    static func output(_ arguments: [String], in root: URL, enabled: Bool, timeout: TimeInterval = 20, ghExecutable: URL? = nil) -> String? {
        guard enabled, let spec = spec(arguments, in: root, git: false, timeout: timeout, ghExecutable: ghExecutable) else { return nil }
        let output = output(of: Subprocess.runBlocking(spec), timeout: timeout)
        return output.status == 0 ? output.stdout : nil
    }

    private static let missingGitHubCLI = Output(
        status: -1, stdout: "", stderr: "GitHub CLI (gh) is not installed. Install it with `brew install gh`.")
    private static let responseLimit = 64 * 1024 * 1024

    /// The command line and environment of one `gh`/`git` run; nil when `gh` is not installed.
    private static func spec(_ arguments: [String], in root: URL, git: Bool, timeout: TimeInterval, ghExecutable: URL?) -> SubprocessSpec? {
        let executable: String
        if git {
            executable = "/usr/bin/git"
        } else {
            #if MARKVIEW_HOSTED_TEST_HOST
            guard let gh = ghExecutable?.path ?? testGHExecutable.withLock({ $0?.path }) else { return nil }
            #else
            guard let gh = ghExecutable?.path ?? ghPath() else { return nil }
            #endif
            executable = gh
        }
        let inherited = ProcessInfo.processInfo.environment
        var env = inherited
        env["PATH"] = CLIToolLocator.subprocessPath(toolPath: nil)
        env["GH_PROMPT_DISABLED"] = "1"
        env["GH_NO_UPDATE_NOTIFIER"] = "1"
        env["NO_COLOR"] = "1"
        env["GIT_TERMINAL_PROMPT"] = "0"
        GitHubProfile.apply(to: &env, root: root)
        #if MARKVIEW_HOSTED_TEST_HOST
        if !git {
            for key in Array(env.keys) where ["TOKEN", "SECRET", "PASSWORD", "API_KEY"].contains(where: { key.uppercased().contains($0) }) {
                env.removeValue(forKey: key)
            }
            env["GH_CONFIG_DIR"] = root.resolvingSymlinksInPath().appendingPathComponent(".test-gh-config").path
            env.removeValue(forKey: "GIT_SSH_COMMAND")
        }
        #endif
        return SubprocessSpec(
            executable: executable, arguments: arguments, cwd: root,
            timeout: max(0.05, timeout), maxOutputBytes: responseLimit
        ).with {
            $0.environment = env
            $0.removedEnvironment = Set(inherited.keys).subtracting(env.keys)
            $0.terminateOnOverflow = true
        }
    }

    private static func output(of result: SubprocessResult, timeout: TimeInterval) -> Output {
        if result.truncated {
            return Output(status: -1, stdout: "", stderr: "GitHub response exceeded 64 MB. Request a smaller log or fewer results.")
        }
        if result.timedOut {
            return Output(status: -1, stdout: "", stderr: "GitHub did not answer within \(Int(timeout)) s (offline?).")
        }
        return Output(status: result.exitCode, stdout: result.stdout, stderr: result.stderr)
    }

    /// `gh …` for this repository; throws with gh's own message when it fails.
    @discardableResult
    func gh(_ arguments: [String], timeout: TimeInterval = 60) async throws -> String {
        let output = await Self.execute(arguments, in: root, timeout: timeout)
        guard output.status == 0 else {
            let message = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw GitHubError(message: message.isEmpty ? "gh \(arguments.first ?? "") failed" : String(message.prefix(400)))
        }
        return output.stdout
    }

    func decode<T: Decodable>(_ type: T.Type, _ arguments: [String]) async throws -> T {
        let text = try await gh(arguments)
        do { return try JSONDecoder().decode(T.self, from: Data(text.utf8)) } catch {
            throw GitHubError(message: "Unexpected answer from gh: \(error.localizedDescription)")
        }
    }

    var r: [String] { ["-R", repo.slug] }

    // MARK: Repository and account

    /// GitHub repositories of the checkout at `root`: `origin`, then the repository it was
    /// forked from (`upstream` remote, or GitHub's parent fetched by URL).
    static func detectRepos(root: URL) async -> [GitHubRepo] {
        let remotes = await execute(["remote", "-v"], in: root, git: true)
        guard remotes.status == 0 else { return [] }
        var slugs: [String: String] = [:]  // remote name → slug
        for line in remotes.stdout.split(separator: "\n") {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2, let slug = slug(fromRemoteURL: String(parts[1])) else { continue }
            slugs[String(parts[0])] = slug
        }
        var repos: [GitHubRepo] = []
        if let origin = slugs["origin"] ?? slugs.values.sorted().first {
            repos.append(GitHubRepo(slug: origin, remote: slugs["origin"] != nil ? "origin" : (slugs.first { $0.value == origin }?.key ?? "origin"), isUpstream: false))
        }
        if let upstream = slugs["upstream"], upstream != repos.first?.slug {
            repos.append(GitHubRepo(slug: upstream, remote: "upstream", isUpstream: true))
        } else if let origin = repos.first {
            let view = await execute(["repo", "view", origin.slug, "--json", "parent"], in: root)
            if view.status == 0,
               let object = try? JSONSerialization.jsonObject(with: Data(view.stdout.utf8)) as? [String: Any],
               let parent = object["parent"] as? [String: Any],
               let owner = (parent["owner"] as? [String: Any])?["login"] as? String,
               let name = parent["name"] as? String {
                let slug = owner + "/" + name
                repos.append(GitHubRepo(slug: slug, remote: "https://github.com/\(slug).git", isUpstream: true))
            }
        }
        return repos
    }

    /// "owner/name" from git@github.com:owner/name.git or https://github.com/owner/name(.git).
    /// An SSH remote may name a host alias instead of github.com (`git@my-github:owner/name.git`
    /// with the real host in `~/.ssh/config`), so an unrecognized SSH host is resolved through
    /// that configuration before the remote is given up on.
    static func slug(fromRemoteURL url: String, home: URL = SSHHostAliases.defaultHome) -> String? {
        if let slug = githubSlug(fromURL: url) { return slug }
        guard let (host, path) = sshHostAndPath(url) else { return nil }
        let resolved = SSHHostAliases.resolve(host, home: home)
        guard resolved.lowercased() != host.lowercased() else { return nil }
        return githubSlug(fromURL: resolved + ":" + path)
    }

    /// "owner/name" when the URL names github.com itself.
    private static func githubSlug(fromURL url: String) -> String? {
        guard let range = url.range(of: #"github\.com[:/]([^/\s]+)/([^/\s]+?)(\.git)?/?$"#, options: .regularExpression) else { return nil }
        var tail = String(url[range]).dropFirst("github.com".count + 1)
        if tail.hasSuffix("/") { tail = tail.dropLast() }
        if tail.hasSuffix(".git") { tail = tail.dropLast(4) }
        return String(tail)
    }

    /// Host and path of an SSH remote — `ssh://git@host[:port]/owner/name.git` or the scp form
    /// `git@host:owner/name.git` — or nil when the URL is not SSH-like.
    static func sshHostAndPath(_ url: String) -> (host: String, path: String)? {
        let text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        var host: String, path: String
        if let rest = text.range(of: "ssh://").flatMap({ $0.lowerBound == text.startIndex ? String(text[$0.upperBound...]) : nil }) {
            guard let slash = rest.firstIndex(of: "/") else { return nil }
            host = String(rest[rest.startIndex..<slash])
            path = String(rest[rest.index(after: slash)...])
            if let colon = host.lastIndex(of: ":") { host = String(host[host.startIndex..<colon]) }
        } else {
            guard !text.contains("://"), let colon = text.firstIndex(of: ":") else { return nil }
            host = String(text[text.startIndex..<colon])
            path = String(text[text.index(after: colon)...])
        }
        if let at = host.lastIndex(of: "@") { host = String(host[host.index(after: at)...]) }
        guard !host.isEmpty, !host.contains("/"), !path.isEmpty else { return nil }
        return (host, path)
    }

    struct Account: Sendable {
        let login: String
        let scopes: [String]
    }

    /// The signed-in account and its token's scopes.
    static func account(root: URL) async throws -> Account {
        let output = await execute(["api", "-i", "user"], in: root)
        guard output.status == 0 else {
            let message = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw GitHubError(message: message.isEmpty ? "Not signed in to GitHub." : message)
        }
        var scopes: [String] = []
        var login = ""
        let parts = output.stdout.components(separatedBy: "\r\n\r\n")
        for line in (parts.first ?? "").components(separatedBy: "\r\n") where line.lowercased().hasPrefix("x-oauth-scopes:") {
            scopes = line.dropFirst("x-oauth-scopes:".count).split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        if let body = parts.dropFirst().joined(separator: "\r\n\r\n").data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            login = object["login"] as? String ?? ""
        }
        return Account(login: login, scopes: scopes)
    }

    /// One rendered comment per line of `gh` output; a line that is not a comment is skipped.
    static func renderedComments(_ lines: String) -> [GHIssueHTML.Comment] {
        lines.split(separator: "\n").compactMap { line in
            do {
                return try JSONDecoder().decode(GHIssueHTML.Comment.self, from: Data(line.utf8))
            } catch {
                AppLog.workspace.error("Skipped a line of gh output that is not a comment: \(error.localizedDescription)")
                return nil
            }
        }
    }
}
