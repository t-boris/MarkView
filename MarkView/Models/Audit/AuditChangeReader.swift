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

    /// The repository a change is read from, and how GitHub may be asked about it.
    private struct Repository {
        let root: URL
        let repo: GitHubRepo?
        let gitHub: Bool

        func git(_ arguments: [String]) -> String? { ChangeSource.git(arguments, in: root) }

        func trimmed(_ text: String?) -> String? {
            let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty ? nil : text
        }
    }

    /// The two sides of a change.
    private struct Revisions {
        let base: String
        /// Nil for the working copy.
        let head: String?
        let baseName: String
    }

    /// Reads and measures the change of `source`.
    static func audit(_ source: PRSource, root: URL, repo: GitHubRepo?, gitHub: Bool, now: Date = Date()) -> Result<Audited, Failure> {
        let repository = Repository(root: root, repo: repo, gitHub: gitHub)
        do {
            let sides = try revisions(of: source, in: repository)
            let changed = AuditChange.parse(diff: try diff(of: sides, in: repository))
                .filter { !$0.path.hasPrefix(ProjectPaths.localFolderName + "/") }
            return .success(measure(changed, of: source, revisions: sides, repository: repository, now: now))
        } catch let failure as Failure {
            return .failure(failure)
        } catch {
            return .failure(Failure(message: error.localizedDescription))
        }
    }

    private static func revisions(of source: PRSource, in repository: Repository) throws -> Revisions {
        let root = repository.root
        guard repository.git(["rev-parse", "--is-inside-work-tree"]) != nil else {
            throw Failure(message: "This folder is not a git repository: there is no change to compare.")
        }
        guard let baseRef = ChangeSource.baseBranch(root: root) else {
            throw Failure(message: "The repository has no default branch (origin/HEAD, main or master) to compare with.")
        }
        let baseName = baseRef.replacingOccurrences(of: "origin/", with: "")
        if source.id == "local" {
            guard let fork = repository.trimmed(repository.git(["merge-base", baseRef, "HEAD"])) else {
                throw Failure(message: "This checkout and \(baseName) have no common commit.")
            }
            return Revisions(base: fork, head: nil, baseName: baseName)
        }
        if source.id.hasPrefix("gh:") {
            return try pullRequest(number: String(source.id.dropFirst(3)), baseName: baseName, in: repository)
        }
        if let chosen = ChangeSource.comparison(source.id), chosen.reverse {
            guard let commit = ChangeSource.commit(of: chosen.ref, root: root),
                  let fork = repository.trimmed(repository.git(["merge-base", baseRef, commit])) else {
                throw Failure(message: "The branch \(chosen.ref) is not in this repository, or has no common commit with \(baseName).")
            }
            return Revisions(base: fork, head: commit, baseName: baseName)
        }
        throw Failure(message: "This change cannot be audited.")
    }

    /// `baseName` is the default branch, used when GitHub does not name the pull request's own.
    private static func pullRequest(number: String, baseName: String, in repository: Repository) throws -> Revisions {
        let root = repository.root, repo = repository.repo, gitHub = repository.gitHub
        guard gitHub else {
            throw Failure(message: "Pull requests need the GitHub integration, which is off. A branch can be audited without it.")
        }
        guard let checkout = ChangeSource.fetch(number: number, root: root, repo: repo, gitHub: gitHub) else {
            throw Failure(message: "Pull request #\(number) could not be read or fetched from GitHub.")
        }
        let named = repository.trimmed(ChangeSource.gh(["pr", "view", number, "--json", "baseRefName", "--jq", ".baseRefName"],
                                                       root: root, repo: repo, gitHub: gitHub))
        return Revisions(base: checkout.mergeBase, head: checkout.head, baseName: named ?? baseName)
    }

    private static func diff(of revisions: Revisions, in repository: Repository) throws -> String {
        let arguments = ["-c", "core.quotePath=false", "diff", "-U0", "--no-color", "--no-renames", "--no-ext-diff", revisions.base]
            + (revisions.head.map { [$0] } ?? [])
        guard var diff = repository.git(arguments) else {
            throw Failure(message: "git could not compare the two revisions.")
        }
        if revisions.head == nil { diff += ChangeSource.untrackedDiff(root: repository.root) }
        return diff
    }

    /// Both sides of every file, and the text of those that exist after the change.
    private static func contents(of files: [AuditChange.DiffFile], revisions: Revisions,
                                 repository: Repository) -> (inputs: [AuditChange.Input], texts: [String: String]) {
        let canonicalRoot = ProjectPaths.canonical(repository.root)
        func show(_ commit: String, _ path: String) -> String? {
            guard let text = repository.git(["show", "\(commit):\(path)"]), text.utf8.count <= AuditSource.maxFileBytes,
                  !text.utf8.contains(0) else { return nil }
            return text
        }
        var texts: [String: String] = [:]
        let inputs = files.map { file -> AuditChange.Input in
            let before = file.status == .added ? nil : show(revisions.base, file.path)
            var after: String?
            if file.status != .deleted {
                after = revisions.head.map { show($0, file.path) } ?? (try? AuditSource.text(of: file.path, canonicalRoot: canonicalRoot).get())
            }
            if let after { texts[file.path] = after }
            return AuditChange.Input(file: file, before: before, after: after)
        }
        return (inputs, texts)
    }

    private static func measure(_ changed: [AuditChange.DiffFile], of source: PRSource, revisions: Revisions,
                                repository: Repository, now: Date) -> Audited {
        let sourceFiles = changed.filter { AuditSource.skipReason(for: $0.path) == nil }.sorted { $0.path < $1.path }
        // A changed file that says a tool wrote it is not measured and takes no place under the limit.
        var inputs: [AuditChange.Input] = [], texts: [String: String] = [:]
        var generated = 0, read = 0
        while inputs.count < AuditChange.fileLimit, read < sourceFiles.count {
            let page = Array(sourceFiles[read...].prefix(AuditChange.fileLimit - inputs.count))
            read += page.count
            let side = contents(of: page, revisions: revisions, repository: repository)
            for input in side.inputs {
                if (input.after ?? input.before).map(AuditSource.saysGenerated) == true {
                    generated += 1
                } else {
                    inputs.append(input)
                    texts[input.file.path] = side.texts[input.file.path]
                }
            }
        }
        let measured = inputs.map(\.file)
        let head = revisions.head
        let compared = AuditChange.compare(inputs)
        let after = AuditRun(date: now, git: AuditSource.GitFacts(commit: head.map { String($0.prefix(8)) }, history: .unavailable(.available)),
                             contents: AuditRun.Contents(files: compared.after.map(\.file), functions: compared.after.flatMap(\.functions),
                                                         types: compared.after.flatMap(\.types)))
        let ranges = Dictionary(uniqueKeysWithValues: measured.filter { texts[$0.path] != nil }.map { file in
            (file.path, file.ranges.map { [$0.lowerBound, $0.upperBound] })
        })
        let run = AuditChangeRun(
            date: now,
            revision: AuditChangeRevision(title: source.title, baseName: revisions.baseName, base: String(revisions.base.prefix(8)),
                                          head: head.map { String($0.prefix(8)) }),
            measurement: AuditChangeMeasurement(files: compared.files, functions: compared.functions, after: after, ranges: ranges),
            coverage: AuditChangeCoverage(notMeasured: changed.count - sourceFiles.count + generated, overLimit: sourceFiles.count - read))
        let folderIsHead = head == nil || head == repository.trimmed(repository.git(["rev-parse", "HEAD"]))
        return Audited(run: run, inputs: inputs, texts: texts, folderIsHead: folderIsHead)
    }

    /// The project as the folder holds it, read and measured: what both sides of a change are laid over. The files that
    /// did not change are read from the folder, so for a branch that is far from this checkout a use of a type that only
    /// exists there is not seen.
    static func project(root: URL) async -> AuditChange.Project {
        let files = await AuditSource.readFiles(root: root)
        // The configurations are kept with the sources: they say what the imports of a changed file lead to.
        let texts = files.texts.merging(files.configurations) { source, _ in source }
        return await AuditChange.Project(texts: texts, measurements: await AuditSource.measure(files.texts))
    }

    /// The dependency rule for a change (REQ-004, REQ-010): the violations of the changed files, new ones apart from the ones
    /// that were there. Nil while the project has no usable rules file.
    static func violations(of audited: Audited, project: AuditChange.Project, root: URL) -> [AuditChangedViolation]? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent(AuditRules.fileName)),
              case .success(let rules) = AuditRules.parse(data) else { return nil }
        return AuditChange.violations(rules: rules, project: project.texts, inputs: audited.inputs)
    }
}
