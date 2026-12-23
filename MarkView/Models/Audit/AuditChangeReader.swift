import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Reads a change for the Audit (Project Audit, REQ-010): this checkout, a pull request or a branch, against the commit where
/// it left the default branch. Nothing is checked out and the working copy stays as it is: the other revision is read with
/// `git show`. A pull request that is not in the repository yet is fetched, as the Pull request X-Ray does. Blocking, so the
/// host runs it off the main actor. `gitHub` is `GitHubSettings.enabled`: while it is false `gh` is never started.
enum AuditChangeReader {
    struct Failure: Error, Sendable {
        let message: String
    }

    /// What the host keeps of a change it read.
    struct Audited: Sendable {
        var run: AuditChangeRun
        /// Both sides of every measured file, for the dependency rule.
        let inputs: [AuditChange.Input]
        /// Path -> text of every measured file as it is after the change, for the semantic pass.
        let texts: [String: String]
        /// The project folder holds the files as they are after the change.
        let folderIsHead: Bool
    }

    /// The changes the person can choose: this checkout, the repository's pull requests (GitHub integration on), and the
    /// other branches, newest first.
    static func sources(root: URL, repo: GitHubRepo?, gitHub: Bool) -> [PRSource] {
        var sources = ChangeSource.list(root: root, repo: repo, gitHub: gitHub)
        guard let base = ChangeSource.baseBranch(root: root) else { return sources }
        let baseName = base.replacingOccurrences(of: "origin/", with: "")
        let current = ChangeSource.git(["rev-parse", "--abbrev-ref", "HEAD"], in: root)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let listed = ChangeSource.git(["for-each-ref", "--sort=-committerdate", "--count=60", "--format=%(refname:short)", "refs/heads", "refs/remotes"],
                                      in: root) ?? ""
        var seen: Set<String> = [baseName, current ?? ""]
        for branch in listed.split(separator: "\n").map(String.init) {
            // `origin/x` and `x` are one branch for the list; `origin/HEAD` (shown as `origin`) names the default branch.
            let name = branch.split(separator: "/", maxSplits: 1).count == 2 && branch.hasPrefix("origin/") ? String(branch.dropFirst(7)) : branch
            guard !branch.hasSuffix("/HEAD"), branch != "origin", seen.insert(name).inserted else { continue }
            sources.append(PRSource(id: "rev:" + branch, title: "Branch \(branch) vs \(baseName)"))
        }
        return sources
    }

    /// Reads and measures the change of `source`.
    static func audit(_ source: PRSource, root: URL, repo: GitHubRepo?, gitHub: Bool, now: Date = Date()) -> Result<Audited, Failure> {
        func git(_ arguments: [String]) -> String? { ChangeSource.git(arguments, in: root) }
        func trimmed(_ text: String?) -> String? {
            let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty ? nil : text
        }
        guard git(["rev-parse", "--is-inside-work-tree"]) != nil else {
            return .failure(Failure(message: "This folder is not a git repository: there is no change to compare."))
        }
        guard let baseRef = ChangeSource.baseBranch(root: root) else {
            return .failure(Failure(message: "The repository has no default branch (origin/HEAD, main or master) to compare with."))
        }
        var baseName = baseRef.replacingOccurrences(of: "origin/", with: "")
        let base: String
        var head: String?
        if source.id == "local" {
            guard let fork = trimmed(git(["merge-base", baseRef, "HEAD"])) else {
                return .failure(Failure(message: "This checkout and \(baseName) have no common commit."))
            }
            base = fork
        } else if source.id.hasPrefix("gh:") {
            guard gitHub else {
                return .failure(Failure(message: "Pull requests need the GitHub integration, which is off. A branch can be audited without it."))
            }
            let number = String(source.id.dropFirst(3))
            guard let checkout = ChangeSource.fetch(number: number, root: root, repo: repo, gitHub: gitHub) else {
                return .failure(Failure(message: "Pull request #\(number) could not be read or fetched from GitHub."))
            }
            base = checkout.mergeBase
            head = checkout.head
            if let named = trimmed(ChangeSource.gh(["pr", "view", number, "--json", "baseRefName", "--jq", ".baseRefName"],
                                                    root: root, repo: repo, gitHub: gitHub)) {
                baseName = named
            }
        } else if let chosen = ChangeSource.comparison(source.id), chosen.reverse {
            guard let commit = ChangeSource.commit(of: chosen.ref, root: root), let fork = trimmed(git(["merge-base", baseRef, commit])) else {
                return .failure(Failure(message: "The branch \(chosen.ref) is not in this repository, or has no common commit with \(baseName)."))
            }
            base = fork
            head = commit
        } else {
            return .failure(Failure(message: "This change cannot be audited."))
        }

        guard var diff = git(["-c", "core.quotePath=false", "diff", "-U0", "--no-color", "--no-renames", "--no-ext-diff", base] + (head.map { [$0] } ?? [])) else {
            return .failure(Failure(message: "git could not compare the two revisions."))
        }
        if head == nil { diff += ChangeSource.untrackedDiff(root: root) }

        let changed = AuditChange.parse(diff: diff).filter { !$0.path.hasPrefix(ProjectPaths.localFolderName + "/") }
        let sourceFiles = changed.filter { AuditSource.skipReason(for: $0.path) == nil }.sorted { $0.path < $1.path }
        let measured = Array(sourceFiles.prefix(AuditChange.fileLimit))
        let canonicalRoot = ProjectPaths.canonical(root)
        func show(_ commit: String, _ path: String) -> String? {
            guard let text = git(["show", "\(commit):\(path)"]), text.utf8.count <= AuditSource.maxFileBytes, !text.utf8.contains(0) else { return nil }
            return text
        }
        var texts: [String: String] = [:]
        let inputs = measured.map { file -> AuditChange.Input in
            let before = file.status == .added ? nil : show(base, file.path)
            var after: String?
            if file.status != .deleted {
                after = head.map { show($0, file.path) } ?? (try? AuditSource.text(of: file.path, canonicalRoot: canonicalRoot).get())
            }
            if let after { texts[file.path] = after }
            return AuditChange.Input(file: file, before: before, after: after)
        }
        let compared = AuditChange.compare(inputs)
        let after = AuditRun(date: now, git: AuditSource.GitFacts(commit: head.map { String($0.prefix(8)) }, history: .unavailable(.available)),
                             contents: AuditRun.Contents(files: compared.after.map(\.file), functions: compared.after.flatMap(\.functions),
                                                         types: compared.after.flatMap(\.types)))
        let ranges = Dictionary(uniqueKeysWithValues: measured.filter { texts[$0.path] != nil }.map { file in
            (file.path, file.ranges.map { [$0.lowerBound, $0.upperBound] })
        })
        let run = AuditChangeRun(
            date: now,
            revision: AuditChangeRevision(title: source.title, baseName: baseName, base: String(base.prefix(8)),
                                          head: head.map { String($0.prefix(8)) }),
            measurement: AuditChangeMeasurement(files: compared.files, functions: compared.functions, after: after, ranges: ranges),
            coverage: AuditChangeCoverage(notMeasured: changed.count - sourceFiles.count, overLimit: sourceFiles.count - measured.count))
        let folderIsHead = head == nil || head == trimmed(git(["rev-parse", "HEAD"]))
        return .success(Audited(run: run, inputs: inputs, texts: texts, folderIsHead: folderIsHead))
    }

    /// The dependency rule for a change (REQ-004, REQ-010): the violations of the changed files, new ones apart from the ones
    /// that were there. Nil while the project has no usable rules file. The files that did not change are read from the
    /// folder, so for a branch that is far from this checkout a use of a type that only exists there is not seen.
    static func violations(of audited: Audited, root: URL) async -> [AuditChangedViolation]? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent(AuditRules.fileName)),
              case .success(let rules) = AuditRules.parse(data) else { return nil }
        let project = await AuditSource.readFiles(root: root).texts
        let types = await AuditSource.measure(project).flatMap(\.types)
        return AuditChange.violations(rules: rules, project: project, projectTypes: types, inputs: audited.inputs)
    }
}
