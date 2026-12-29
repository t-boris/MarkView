import Foundation
import MarkViewCore

/// The Living view's tools: comparison of revisions, the scenario from one block, and the person's regrouping.
extension LivingMapStore {
    /// The commits and branches a comparison may start from.
    func revisions(root: URL) {
        run { try await ["revisions": LivingRevisions.list(root)] }
    }

    /// What differs from `base` to `target` ("" is the working tree), by file and function.
    func compare(base: String, target: String, root: URL) {
        run { try await ["compare": LivingRevisions.compare(base: base, target: target, root: root)] }
    }

    func scenario(from brick: Int, root: URL) {
        guard let map, map.root == root else { return }
        let value = map.value
        run {
            await Task.detached(priority: .userInitiated) {
                ["scenario": LivingScenario.walk(value, from: brick) { Self.lines(root, $0) }]
            }.value
        }
    }

    /// The lines of one block, as they are on disk now.
    func source(of brick: Int, root: URL) {
        guard let map, map.root == root, map.value.bricks.indices.contains(brick) else { return }
        let block = map.value.bricks[brick], path = map.value.files[block.file]
        run {
            await Task.detached(priority: .userInitiated) {
                let lines = Self.lines(root, path)
                let first = max(0, block.line - 1), last = min(lines.count, block.end, first + 200)
                let text = first < last ? lines[first..<last].joined(separator: "\n") : ""
                return ["source": Source(brick: brick, text: block.end > last ? text + "\n…" : text)]
            }.value
        }
    }

    private struct Source: Encodable, Sendable {
        let brick: Int
        let text: String
    }

    /// Saves one regrouping rule, or with nil forgets them all, and draws the map again.
    func regroup(_ rule: LivingGroups.Rule?, root: URL) {
        do {
            var groups = try LivingGroupsStore.load(root)
            if let rule { groups.rules.append(rule) } else { groups.rules = [] }
            try LivingGroupsStore.save(groups, root: root)
            build(root: root, scope: map?.scope ?? "")
        } catch {
            report(error)
        }
    }

    /// Declares one of the project's own ways to a model, a database or a cache, or takes one back, and draws the map
    /// again. A declaration the code does not hold is refused with the reason; the file gets no entry that marks nothing.
    func change(contact change: LivingContactChange, root: URL) {
        let scope = map?.scope ?? ""
        toolTask?.cancel()
        toolTask = Task {
            do {
                // The index is read to check the declaration: off the main thread.
                try await Task.detached(priority: .userInitiated) { try ContactPointsStore.apply(change, root: root) }.value
                build(root: root, scope: scope)
            } catch {
                report(error)
            }
        }
    }

    private func run<Value: Encodable & Sendable>(_ work: @escaping @Sendable () async throws -> Value) {
        toolTask?.cancel()
        toolTask = Task {
            do {
                let value = try await work()
                guard !Task.isCancelled else { return }
                tool = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
            } catch {
                if !Task.isCancelled { report(error) }
            }
        }
    }

    private func report(_ error: Error) {
        tool = (try? JSONEncoder().encode(["error": error.localizedDescription])).map { String(decoding: $0, as: UTF8.self) }
    }
}

/// The regrouping rules of a project, in `.dde/living-groups.json`.
enum LivingGroupsStore {
    private static func url(_ root: URL) -> URL {
        ProjectPaths.localFolder(root).appendingPathComponent("living-groups.json")
    }

    /// No file means no rules; a file that cannot be read is an error, so it is never replaced by an empty one.
    static func load(_ root: URL) throws -> LivingGroups {
        let result = SchemaVersionedStore<LivingGroups>().load(from: url(root))
        if case .missing = result { return LivingGroups() }
        return try result.get()
    }

    static func save(_ groups: LivingGroups, root: URL) throws {
        try SchemaVersionedStore<LivingGroups>().save(groups, to: url(root))
    }
}

/// The project's own ways to a model, a database or a cache, in `xray-contact-points.json` in its root: committed with
/// the code, and written by hand as well as from the Living page.
enum ContactPointsStore {
    struct Refused: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    private static func url(_ root: URL) -> URL { root.appendingPathComponent(ContactPoints.fileName) }

    /// No file means nothing is declared; a file that cannot be read is an error, so it is never replaced by an empty one.
    nonisolated static func load(_ root: URL) throws -> ContactPoints {
        let result = SchemaVersionedStore<ContactPoints>().load(from: url(root))
        if case .missing = result { return ContactPoints() }
        return try result.get()
    }

    /// Saves one change. A declaration is checked against the indexed code first: it must name one type or function.
    nonisolated static func apply(_ change: LivingContactChange, root: URL) throws {
        var points = try load(root)
        switch change {
        case .declare(let entry):
            guard let index = try SourceCodeIndex.stored(root: root, scope: "xray") else {
                throw Refused(reason: "The code is not indexed yet. Press Rescan in the Code view first.")
            }
            points.entries.removeAll { $0.name == entry.name && $0.file == entry.file }
            points.entries.append(entry)
            if let problem = points.read(in: index).last?.problem, !problem.isEmpty { throw Refused(reason: problem) }
        case .remove(let name, let file):
            points.entries.removeAll { $0.name == name && $0.file == file }
        }
        try SchemaVersionedStore<ContactPoints>().save(points, to: url(root))
    }
}

/// Differences between revisions of a repository, read through git.
enum LivingRevisions {
    struct Revision: Encodable, Sendable {
        let id: String
        let title: String
    }

    struct Comparison: Encodable, Sendable {
        let base: String
        let target: String
        let files: [DevelopmentFileDetail]
        /// More files differ than are compared.
        let cut: Bool
    }

    struct Failed: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static let maxFiles = 400

    private static func git(_ arguments: [String], in root: URL) async throws -> String {
        let result = await Subprocess.run(SubprocessSpec(
            executable: "/usr/bin/env", arguments: ["git", "-C", root.path, "-c", "core.quotepath=false"] + arguments,
            timeout: 60, maxOutputBytes: 4 * 1024 * 1024))
        guard result.succeeded else {
            throw Failed(message: "git \(arguments.first ?? "") failed: \(result.stderr.prefix(200))")
        }
        return result.stdout
    }

    static func list(_ root: URL) async throws -> [Revision] {
        let branches = try await git(["for-each-ref", "--sort=-committerdate", "--count=20", "--format=%(refname:short)",
                                      "refs/heads", "refs/remotes"], in: root)
        let commits = try await git(["log", "-n", "30", "--no-color", "--format=%h%x1f%s"], in: root)
        return branches.split(separator: "\n").map { Revision(id: String($0), title: "branch " + $0) }
            + commits.split(separator: "\n").compactMap { line in
                let parts = line.split(separator: "\u{1F}", maxSplits: 1)
                guard parts.count == 2 else { return nil }
                return Revision(id: String(parts[0]), title: "\(parts[0]) \(parts[1].prefix(70))")
            }
    }

    private static func commit(_ revision: String, in root: URL) async throws -> String {
        guard !revision.hasPrefix("-") else { throw Failed(message: "Not a revision: \(revision)") }
        return try await git(["rev-parse", "--verify", revision + "^{commit}"], in: root)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func compare(base: String, target: String, root: URL) async throws -> Comparison {
        let from = try await commit(base, in: root)
        let to = target.isEmpty ? nil : try await commit(target, in: root)
        var changed: [(status: String, path: String)] = []
        let names = try await git(["diff", "--name-status", "--no-renames", "--relative", from] + (to.map { [$0] } ?? []), in: root)
        for line in names.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1)
            if parts.count == 2 { changed.append((String(parts[0].prefix(1)), String(parts[1]))) }
        }
        if to == nil {
            let untracked = try await git(["ls-files", "--others", "--exclude-standard"], in: root)
            changed += untracked.split(separator: "\n").map { ("A", String($0)) }
        }
        let source = changed.filter { OrganismModelBuilder.detectLanguage(for: $0.path) != "unknown" }
        var ledger = DevelopmentAnalysisLedger()
        var files: [DevelopmentFileDetail] = []
        for entry in source.prefix(maxFiles) {
            try Task.checkCancellation()
            let kind: ProjectChange.Kind = entry.status == "A" ? .added : entry.status == "D" ? .deleted : .modified
            let before = kind == .added ? nil : try await git(["show", "\(from):./\(entry.path)"], in: root)
            let current: String?
            if kind == .deleted {
                current = nil
            } else if let to {
                current = try await git(["show", "\(to):./\(entry.path)"], in: root)
            } else {
                current = try? String(contentsOf: root.appendingPathComponent(entry.path), encoding: .utf8)
            }
            let change = ProjectChange(path: entry.path, kind: kind, before: before, current: current, fingerprint: entry.status)
            if let analysis = DevelopmentMeasures.analysis(of: change) { ledger.record(analysis, for: entry.path) }
            files.append(ledger.detail(for: DevelopmentSession.fileChange(change), lastChange: nil, active: false))
        }
        return Comparison(base: base, target: target, files: files, cut: source.count > maxFiles)
    }
}
