import CryptoKit
import Foundation

/// Atomic file writer (`AR-24`, `FU-04`, `FU-23`): the data is written to a private temporary file that already has the
/// final mode and metadata, then renamed over the target in one step, so a reader sees the old file or the new one and
/// never a partial write.
///
/// - A symbolic link is followed: the file it points at is replaced and the link stays a link.
/// - The temporary file lives in the volume's item replacement directory (`FileManager.url(for: .itemReplacementDirectory)`,
///   on the target's volume so the rename stays atomic), never next to the target: file watchers and `git status` of the
///   target's folder do not see it, and it is removed on every exit. A crash leaves it in the system's temporary area.
/// - An existing file keeps its extended attributes (quarantine, Finder tags) and ACL; a new file gets none.
/// - The mode is set before the rename, so a file never exists with a mode weaker than the one requested (`FU-04`).
/// - The rename gives the file a new inode: other hard links to the old file keep its old content.
/// - `create` is the same write for a file that must not exist yet, and `append` adds to a log.
public enum AtomicFile {
    /// Replaces the file at `url` with `data` in one step, creating it and its folder when missing. `permissions` sets the
    /// file mode; without it an existing file keeps its mode and a new one gets 0o644.
    public static func write(_ data: Data, to url: URL, permissions: Int16? = nil) throws {
        try publish(data, to: url, permissions: permissions, replacing: true)
    }

    /// Replaces the file at `url` with the UTF-8 bytes of `text`, by the rules of `write(_:to:permissions:)` for data.
    public static func write(_ text: String, to url: URL, permissions: Int16? = nil) throws {
        try write(Data(text.utf8), to: url, permissions: permissions)
    }

    /// Writes a file that does not exist yet and never replaces one: when the target exists (also when another writer
    /// creates it meanwhile) nothing is written and `POSIXError(.EEXIST)` is thrown. A reader sees no file or the whole file.
    /// A volume that cannot rename exclusively (FAT, exFAT, some network volumes) takes the file in place instead: it still
    /// never replaces one, but a reader can see the file while it is written, and a failed write removes it again.
    public static func create(_ data: Data, to url: URL, permissions: Int16? = nil) throws {
        try publish(data, to: url, permissions: permissions, replacing: false)
    }

    /// Writes the UTF-8 bytes of `text` to a file that must not exist yet, by the rules of `create(_:to:permissions:)` for data.
    public static func create(_ text: String, to url: URL, permissions: Int16? = nil) throws {
        try create(Data(text.utf8), to: url, permissions: permissions)
    }

    /// Adds `data` to the end of the file (created, with its folder, when missing) in one `O_APPEND` write, so two writers
    /// (two windows, two processes) never overwrite each other and a check-then-create race cannot lose the first record.
    /// A new file gets `permissions` (default 0o644, less the process's umask). A write that fails half way can leave a
    /// partial last record: the logs that use this skip damaged lines when they read.
    public static func append(_ data: Data, to url: URL, permissions: Int16? = nil) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = Darwin.open(url.path, O_WRONLY | O_APPEND | O_CREAT, mode_t(permissions ?? 0o644))
        guard fd >= 0 else { throw currentPOSIXError() }
        defer { Darwin.close(fd) }
        try writeAll(data, to: fd)
    }

    private static func publish(_ data: Data, to url: URL, permissions: Int16?, replacing: Bool) throws {
        let fm = FileManager.default
        let target = try resolvingSymbolicLinks(url)
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)

        var existingStat = stat()
        let exists = stat(target.path, &existingStat) == 0
        if exists && !replacing { throw POSIXError(.EEXIST) }
        let targetMode = permissions.map { mode_t($0) } ?? (exists ? existingStat.st_mode & 0o777 : mode_t(0o644))

        let scratch = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? fm.removeItem(at: scratch) }
        let tmpURL = scratch.appendingPathComponent(target.lastPathComponent)
        try writeTemporary(data, at: tmpURL, mode: targetMode, metadataFrom: exists ? target : nil)

        if replacing {
            guard Darwin.rename(tmpURL.path, target.path) == 0 else { throw currentPOSIXError() }
        } else if Darwin.renamex_np(tmpURL.path, target.path, UInt32(RENAME_EXCL)) != 0 {
            guard errno == ENOTSUP else { throw currentPOSIXError() }
            try createInPlace(data, at: target, mode: targetMode)
        }
    }

    /// Writes the private temporary file that `publish` renames over the target: it carries the metadata of the file it
    /// replaces (`existing`) and has its final mode and content on disk when this returns.
    private static func writeTemporary(_ data: Data, at url: URL, mode: mode_t, metadataFrom existing: URL?) throws {
        let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw currentPOSIXError() }

        var closed = false
        do {
            if let existing { copyMetadata(from: existing.path, to: fd) }
            // Apply target permissions before rename so atomic overwrites never weaken existing or requested modes (`FU-04`).
            guard Darwin.fchmod(fd, mode) == 0 else { throw currentPOSIXError() }

            try writeAll(data, to: fd)
            _ = Darwin.fsync(fd)
            closed = true
            guard Darwin.close(fd) == 0 else { throw currentPOSIXError() }
        } catch {
            if !closed { Darwin.close(fd) }
            throw error
        }
    }

    /// The error of the system call that just failed, from `errno`.
    private static func currentPOSIXError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    /// The exclusive create for a volume without exclusive rename: `O_EXCL` keeps the rule that nothing is replaced.
    private static func createInPlace(_ data: Data, at target: URL, mode: mode_t) throws {
        let fd = Darwin.open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode)
        guard fd >= 0 else { throw currentPOSIXError() }
        do {
            guard Darwin.fchmod(fd, mode) == 0 else { throw currentPOSIXError() }
            try writeAll(data, to: fd)
            _ = Darwin.fsync(fd)
        } catch {
            Darwin.close(fd)
            Darwin.unlink(target.path)
            throw error
        }
        guard Darwin.close(fd) == 0 else {
            Darwin.unlink(target.path)
            throw currentPOSIXError()
        }
    }

    private static func writeAll(_ data: Data, to fd: Int32) throws {
        try data.withUnsafeBytes { buffer in
            var written = 0
            while written < buffer.count {
                written += try writeSome(UnsafeRawBufferPointer(rebasing: buffer[written...]), to: fd)
            }
        }
    }

    /// One `write` call: the number of bytes it took, 0 when a signal interrupted it and it has to be repeated.
    private static func writeSome(_ bytes: UnsafeRawBufferPointer, to fd: Int32) throws -> Int {
        let count = Darwin.write(fd, bytes.baseAddress, bytes.count)
        if count >= 0 { return count }
        guard errno == EINTR else { throw currentPOSIXError() }
        return 0
    }

    /// The file `url` stands for: a link as the last component is replaced by what it points at, until the last component
    /// is not a link. The folder is resolved physically at every step, so a relative link is read from where the link
    /// really is. A link to a missing file resolves to where that file would be created, as a shell redirect does.
    private static func resolvingSymbolicLinks(_ url: URL) throws -> URL {
        let fm = FileManager.default
        var current = url
        for _ in 0..<32 { // the depth at which the kernel itself reports a loop of links
            let folder = physicalPath(current.deletingLastPathComponent().path) ?? current.deletingLastPathComponent().path
            let folderURL = URL(fileURLWithPath: folder, isDirectory: true)
            let candidate = folderURL.appendingPathComponent(current.lastPathComponent)
            guard let destination = try? fm.destinationOfSymbolicLink(atPath: candidate.path) else { return candidate }
            current = URL(fileURLWithPath: destination, relativeTo: folderURL).absoluteURL
        }
        throw POSIXError(.ELOOP)
    }

    /// Extended attributes and ACL, byte for byte (`copyfile` would rewrite the quarantine record). Best effort: a file
    /// whose attributes cannot be copied is still saved.
    private static func copyMetadata(from source: String, to fd: Int32) {
        if let acl = acl_get_file(source, ACL_TYPE_EXTENDED) {
            _ = acl_set_fd_np(fd, acl, ACL_TYPE_EXTENDED)
            acl_free(UnsafeMutableRawPointer(acl))
        }
        let listSize = listxattr(source, nil, 0, 0)
        guard listSize > 0 else { return }
        var list = [CChar](repeating: 0, count: listSize)
        guard listxattr(source, &list, listSize, 0) == listSize else { return }
        for nameBytes in list.split(separator: 0) {
            let name = String(decoding: nameBytes.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            let valueSize = getxattr(source, name, nil, 0, 0, 0)
            guard valueSize >= 0 else { continue }
            var value = [UInt8](repeating: 0, count: valueSize)
            guard getxattr(source, name, &value, valueSize, 0, 0) == valueSize else { continue }
            _ = fsetxattr(fd, name, value, valueSize, 0, 0)
        }
    }

    private static func physicalPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

/// Canonical project path utilities with symlink-resolving containment checks (`AR-24`, `AR-38`).
public enum ProjectPaths {
    /// Anything in the project's `docs` folder that is not a Markdown document: previews, mock-ups and samples that
    /// illustrate the program and are no part of it. Architecture is read from the code, so these are never read as
    /// code. `path` is relative to the project root; a `docs` folder deeper in the tree (a `/docs` route) is code.
    public static func isNotProgramCode(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        guard parts.count > 1, parts[0] == "docs" else { return false }
        return !["md", "markdown"].contains((path as NSString).pathExtension.lowercased())
    }

    /// Returns the standardized, symlink-resolved URL. If the leaf does not exist yet,
    /// resolves symlinks on the nearest existing ancestor directory and appends the remaining components.
    public static func canonical(_ url: URL) -> URL {
        let std = url.standardizedFileURL
        let fm = FileManager.default
        if fm.fileExists(atPath: std.path) {
            return std.resolvingSymlinksInPath()
        }
        var current = std
        var trailing: [String] = []
        while !fm.fileExists(atPath: current.path) && current.path != "/" {
            trailing.append(current.lastPathComponent)
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            current = parent
        }
        var resolved = current.resolvingSymlinksInPath()
        for part in trailing.reversed() {
            resolved.appendPathComponent(part)
        }
        return resolved.standardizedFileURL
    }

    /// True when `url` resolves inside `root` (or equals `root`) after resolving symlinks (`AR-24`).
    public static func contains(_ url: URL, root: URL) -> Bool {
        let base = canonical(root).path
        let target = canonical(url).path
        if target == base { return true }
        let prefix = base.hasSuffix("/") ? base : base + "/"
        return target.hasPrefix(prefix)
    }

    /// True when `url` resolves strictly inside `root`: under it, and not `root` itself (`AR-24`).
    public static func containsStrictly(_ url: URL, root: URL) -> Bool {
        relativePath(of: url, under: root)?.isEmpty == false
    }

    /// Relative path of `url` under `root` if `contains(url, root: root)` holds; nil otherwise.
    public static func relativePath(of url: URL, under root: URL) -> String? {
        let base = canonical(root).path
        let target = canonical(url).path
        if target == base { return "" }
        let prefix = base.hasSuffix("/") ? base : base + "/"
        guard target.hasPrefix(prefix) else { return nil }
        return String(target.dropFirst(prefix.count))
    }

    /// Stable, collision-free per-project cache identifier derived from canonical path SHA-256 (`AR-38`).
    public static func projectCacheIdentifier(for root: URL) -> String {
        let canonicalPath = canonical(root).path
        let leaf = URL(fileURLWithPath: canonicalPath).lastPathComponent
            .replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        let hash = SHA256.hash(data: Data(canonicalPath.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
            .prefix(12)
        return "\(leaf)-\(hash)"
    }
}

// MARK: - Where MarkView keeps its own files in a project (AR-24)

/// The one place that names the folders and files MarkView keeps inside a project. A `".dde` or `".markview-` literal anywhere
/// else is a finding (tools/lint/architecture-lint.sh, rule `project-paths`): add the location here, with a test in
/// MarkViewCoreTests that asserts its relative path.
extension ProjectPaths {
    /// MarkView's local folder in a project: caches, run records and the stores that are never committed.
    public static let localFolderName = ".dde"
    /// The folder the Recursive Insight pages are written to.
    public static let insightFolderName = ".markview-insight"

    // MARK: Relative paths (prose, pickers, stored relative names)

    public static let workflowRelativePath = localFolderName + "/workflow/workflow.json"
    public static let githubConnectionRelativePath = localFolderName + "/github-connection.json"
    public static let studioRelativePath = localFolderName + "/studio"
    public static let studioAttachmentsRelativePath = studioRelativePath + "/attachments"
    public static let studioTitaniumDataRelativePath = studioRelativePath + "/titanium-data"
    public static let legacyPrototypesRelativePath = localFolderName + "/prototypes"
    public static let prototypeExportsRelativePath = localFolderName + "/exports/prototypes"
    public static let cockpitRelativePath = localFolderName + "/cockpit"
    public static let qaRelativePath = localFolderName + "/qa"
    /// The project's operations (build, test, deploy commands), as people and assistants are told to find them.
    public static let operationsRelativePath = localFolderName + "/operations.json"
    /// A folder's own declaration of its development server, as people and assistants are told to write it.
    public static let previewRelativePath = localFolderName + "/preview.json"
    /// The folder MarkView kept a project's scenarios, operations and server declaration in before they moved into `.dde`
    /// (`adoptLegacyFolder`). Only that move and the lists of folders that are not the project's sources name it.
    public static let legacyFolderName = ".markview"

    /// The relative path of a UI Studio capture picture.
    public static func studioCaptureRelativePath(id: String) -> String { studioRelativePath + "/captures/\(id).png" }

    // MARK: Folders and files under `.dde`

    /// The project's `.dde` folder.
    public static func localFolder(_ root: URL) -> URL { root.appendingPathComponent(localFolderName, isDirectory: true) }
    /// The project's workflow definition.
    public static func workflowFile(_ root: URL) -> URL { root.appendingPathComponent(workflowRelativePath) }
    /// The records of how issues and features moved through the workflow.
    public static func lifecycleFolder(_ root: URL) -> URL { localFolder(root).appendingPathComponent("lifecycle", isDirectory: true) }
    /// The saved Cycle Time report.
    public static func cycleTimeFile(_ root: URL) -> URL { lifecycleFolder(root).appendingPathComponent("cycle-time.json") }
    /// The append-only log of issue status transitions.
    public static func transitionsLog(_ root: URL) -> URL { lifecycleFolder(root).appendingPathComponent("transitions.jsonl") }
    /// The append-only log of the work sessions on issues.
    public static func sessionsLog(_ root: URL) -> URL { lifecycleFolder(root).appendingPathComponent("sessions.jsonl") }
    /// What background works went on with because nobody answered their questions.
    public static func assistantAssumptionsFile(_ root: URL) -> URL {
        localFolder(root).appendingPathComponent("assistant", isDirectory: true).appendingPathComponent("assumptions.json")
    }
    /// End-to-End QA: the scenarios, the workflow links and the runs.
    public static func qaFolder(_ root: URL) -> URL { root.appendingPathComponent(qaRelativePath, isDirectory: true) }
    /// The project's operations.
    public static func operationsFile(_ root: URL) -> URL { root.appendingPathComponent(operationsRelativePath) }
    /// The development server `folder` declares for itself: the project root or the folder of one of its applications.
    public static func previewFile(_ folder: URL) -> URL { folder.appendingPathComponent(previewRelativePath) }
    /// Where `folder` kept these files before (`legacyFolderName`).
    public static func legacyFolder(_ folder: URL) -> URL { folder.appendingPathComponent(legacyFolderName, isDirectory: true) }
    /// UI Studio: the environment, the scenarios, the screens and the session's own data.
    public static func studioFolder(_ root: URL) -> URL { root.appendingPathComponent(studioRelativePath, isDirectory: true) }
    /// The local data of the Cockpit.
    public static func cockpitFolder(_ root: URL) -> URL { root.appendingPathComponent(cockpitRelativePath, isDirectory: true) }
    /// The records of Cockpit runs.
    /// The switches of the plan the person last approved in the project: what its next plan starts with.
    public static func cockpitControlsFile(_ root: URL) -> URL { cockpitFolder(root).appendingPathComponent("controls.json") }
    public static func cockpitRunsFolder(_ root: URL) -> URL { cockpitFolder(root).appendingPathComponent("runs", isDirectory: true) }
    /// The results that the steps of Cockpit runs report.
    public static func cockpitResultsFolder(_ root: URL) -> URL { cockpitFolder(root).appendingPathComponent("results", isDirectory: true) }
    /// The state of the Cockpit's Temporal runtime.
    public static func cockpitTemporalFolder(_ root: URL) -> URL { cockpitFolder(root).appendingPathComponent("temporal", isDirectory: true) }
    /// The Cockpit plan drafts of features, one file per feature (agent-aware-implementation-runs).
    public static func cockpitDraftsFolder(_ root: URL) -> URL { cockpitFolder(root).appendingPathComponent("drafts", isDirectory: true) }
    /// The saved runs of the Project Audit tool.
    public static func sourceIndexFile(_ root: URL) -> URL {
        localFolder(canonical(root)).appendingPathComponent("code-index.sqlite")
    }

    public static func auditFolder(_ root: URL) -> URL { localFolder(root).appendingPathComponent("audit", isDirectory: true) }
    /// The project's discussions.
    public static func discussionsFolder(_ root: URL) -> URL { localFolder(root).appendingPathComponent("discussions", isDirectory: true) }
    /// The project's presentations: each team member's own, kept out of version control by an ignore file of the folder's own.
    public static func presentationsFolder(_ root: URL) -> URL { localFolder(root).appendingPathComponent("presentations", isDirectory: true) }
    /// The files attached to X-Ray questions, one folder per question.
    public static func understandingFolder(_ root: URL) -> URL { localFolder(root).appendingPathComponent("understanding", isDirectory: true) }
    /// The X-Ray data of single folders of the project.
    public static func xrayFoldersFolder(_ root: URL) -> URL { localFolder(root).appendingPathComponent("xray-folders", isDirectory: true) }
    /// Data that can be rebuilt from the project.
    public static func cacheFolder(_ root: URL) -> URL { localFolder(root).appendingPathComponent("cache", isDirectory: true) }
    /// The cached X-Ray snapshots.
    public static func xrayCacheFolder(_ root: URL) -> URL { cacheFolder(root).appendingPathComponent("xray", isDirectory: true) }
    /// The cached content of the X-Ray's nodes.
    public static func xrayContentFolder(_ root: URL) -> URL { cacheFolder(root).appendingPathComponent("xray-content", isDirectory: true) }
    /// The cached explanations of code.
    public static func explainCacheFolder(_ root: URL) -> URL { cacheFolder(root).appendingPathComponent("explain", isDirectory: true) }
    /// The folder of the Recursive Insight pages (outside `.dde`).
    public static func insightFolder(_ root: URL) -> URL { root.appendingPathComponent(insightFolderName, isDirectory: true) }

    // MARK: Placeholder names

    /// The name of a tab that has no file behind it ("never read or written"): `.markview-<kind>`.
    public static func placeholderName(_ kind: String) -> String { ".markview-" + kind }

    /// The path of a tool's sentinel file, relative to the project: `.dde/.markview-<tool>`.
    public static func sentinelRelativePath(_ tool: String) -> String { localFolderName + "/" + placeholderName(tool) }

    /// True when `url` is the local folder or lies inside one: some ancestor is named `.dde`.
    public static func isInLocalFolder(_ url: URL) -> Bool { url.pathComponents.contains(localFolderName) }
}

// MARK: - One folder per project

/// What `ProjectPaths.adoptLegacyFolder` did, as paths relative to the old folder.
public struct LegacyFolderAdoption: Equatable, Sendable {
    /// What moved into `.dde`.
    public var moved: [String] = []
    /// What stayed where it was: `.dde` already holds a file of that name, or the move failed.
    public var left: [String] = []
    public var isEmpty: Bool { moved.isEmpty && left.isEmpty }
    public var summary: String { "\(moved.count) moved, \(left.count) left in place" + (left.isEmpty ? "" : " (\(left.joined(separator: ", ")))") }
}

extension ProjectPaths {
    /// MarkView kept a project's files in two folders: `.dde` and, for the scenarios, the operations and the declared server,
    /// `.markview`. This moves what `folder/.markview` holds to the same relative path in `folder/.dde`, once: a folder that is in
    /// both is merged, a file `.dde` already has stays where it was and is reported, and the old folder goes when it is empty. A
    /// `.markview` that is a link to somewhere else is not followed. Call it off the main thread, before the folder is read.
    @discardableResult
    public static func adoptLegacyFolder(_ folder: URL, fileManager: FileManager = .default) -> LegacyFolderAdoption {
        let old = legacyFolder(folder)
        var result = LegacyFolderAdoption()
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: old.path, isDirectory: &isDirectory), isDirectory.boolValue else { return result }
        guard !isLink(old, fileManager) else { result.left.append("."); return result }
        move(contentsOf: old, into: localFolder(folder), prefix: "", fileManager, &result)
        removeIfEmpty(old, fileManager)
        return result
    }

    private static func move(contentsOf source: URL, into destination: URL, prefix: String, _ fileManager: FileManager,
                             _ result: inout LegacyFolderAdoption) {
        guard let names = try? fileManager.contentsOfDirectory(atPath: source.path) else {
            result.left.append(prefix.isEmpty ? "." : prefix)
            return
        }
        for name in names.sorted() {
            let from = source.appendingPathComponent(name), to = destination.appendingPathComponent(name)
            let relative = prefix.isEmpty ? name : prefix + "/" + name
            // Finder's own file is nobody's data and would keep the old folder from ever being empty.
            if name == ".DS_Store" { try? fileManager.removeItem(at: from); continue }
            var fromIsDirectory: ObjCBool = false, toIsDirectory: ObjCBool = false
            _ = fileManager.fileExists(atPath: from.path, isDirectory: &fromIsDirectory)
            if !fileManager.fileExists(atPath: to.path, isDirectory: &toIsDirectory), !isLink(to, fileManager) {
                do {
                    try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
                    try fileManager.moveItem(at: from, to: to)
                    result.moved.append(relative)
                } catch {
                    result.left.append(relative)
                }
            } else if fromIsDirectory.boolValue, toIsDirectory.boolValue, !isLink(from, fileManager), !isLink(to, fileManager) {
                move(contentsOf: from, into: to, prefix: relative, fileManager, &result)
                removeIfEmpty(from, fileManager)
            } else {
                result.left.append(relative)
            }
        }
    }

    private static func isLink(_ url: URL, _ fileManager: FileManager) -> Bool {
        (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    private static func removeIfEmpty(_ folder: URL, _ fileManager: FileManager) {
        if (try? fileManager.contentsOfDirectory(atPath: folder.path))?.isEmpty == true { try? fileManager.removeItem(at: folder) }
    }
}

// MARK: - What "Remove MarkView data" leaves

extension ProjectPaths {
    /// The files of `.dde` that the project's people made and that no scan makes again, as paths relative to `.dde`: the
    /// operations, the declared server, the QA scenarios with their workflow links and the edits saved beside a conflict, and UI
    /// Studio's environment, scenarios, packages and lists of screens. They are what lived in `.markview`, which "Remove MarkView
    /// data" never touched; `removeLocalData` leaves them now that they are in `.dde`.
    public static func isKeptProjectFile(_ relative: String) -> Bool {
        if keptProjectFiles.contains(relative) { return true }
        // UI Studio's lists of screens: `screens.json`, and `screens-<application>.json` for each further application.
        let name = relative.dropFirst("studio/".count)
        return relative.hasPrefix("studio/screens") && relative.hasSuffix(".json") && !name.contains("/")
    }

    private static let keptProjectFiles: Set<String> = [
        "operations.json", "preview.json",
        "qa/scenarios", "qa/workflow-links.json", "qa/conflicts",
        "studio/environment.json", "studio/scenarios", "studio/packages",
    ]
    /// The folders of `.dde` that hold kept files beside data that goes.
    private static let foldersWithKeptFiles: Set<String> = ["qa", "studio"]

    /// Deletes from the project's `.dde` everything but the files `isKeptProjectFile` names. A folder's own `.gitignore` stays
    /// with what stays in it, and `.dde` goes when nothing is left. Returns what could not be deleted, relative to `.dde`.
    public static func removeLocalData(_ root: URL, fileManager: FileManager = .default) -> [String] {
        let folder = localFolder(root)
        guard fileManager.fileExists(atPath: folder.path) else { return [] }
        var failures: [String] = []
        prune(folder, prefix: "", fileManager, &failures)
        return failures
    }

    /// Whether anything stays in `folder`; a folder nothing stays in is deleted.
    @discardableResult
    private static func prune(_ folder: URL, prefix: String, _ fileManager: FileManager, _ failures: inout [String]) -> Bool {
        guard let names = try? fileManager.contentsOfDirectory(atPath: folder.path) else {
            failures.append(prefix.isEmpty ? "." : prefix)
            return true
        }
        var stays = false
        var ignoreFile: URL?
        for name in names {
            let url = folder.appendingPathComponent(name)
            let relative = prefix.isEmpty ? name : prefix + "/" + name
            if isKeptProjectFile(relative) { stays = true; continue }
            if name == ".gitignore", !prefix.isEmpty { ignoreFile = url; continue }
            var isDirectory: ObjCBool = false
            if foldersWithKeptFiles.contains(relative), fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
               isDirectory.boolValue, !isLink(url, fileManager) {
                if prune(url, prefix: relative, fileManager, &failures) { stays = true }
                continue
            }
            do { try fileManager.removeItem(at: url) } catch { failures.append(relative); stays = true }
        }
        if let ignoreFile, !stays { try? fileManager.removeItem(at: ignoreFile) }
        if !stays { try? fileManager.removeItem(at: folder) }
        return stays
    }
}
