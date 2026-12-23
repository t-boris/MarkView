import Foundation

/// One run of `PrototypeStyles.copy`: what was copied so far, how much of the size limits is used and what could not be copied.
struct PrototypeStyleCopier {
    /// A file to copy: where it is, and where it goes under `site/original/`.
    private struct Source {
        var url: URL
        /// The destination relative to `site/original/`. The project-relative path for the project's own files; for a
        /// stylesheet of an installed package, `node_modules/<specifier>`, so a pnpm store path is never reproduced.
        var destination: String
        /// True for a package stylesheet: references inside it are placed relative to its destination.
        var virtual = false
    }

    private(set) var result = PrototypeStyles.Copied()
    private let fm: FileManager
    private let base: URL
    private let basePrefix: String
    private let storage: String
    private let target: URL
    private var listed: [String] = []
    private var copied = Set<String>()
    private var total = 0
    private var limitReported = false
    /// Package stylesheets met while following the current listed stylesheet, dependencies first.
    private var packageLinks: [String] = []

    init(root: URL, site: URL, fileManager: FileManager) {
        fm = fileManager
        base = root.standardizedFileURL.resolvingSymlinksInPath()
        basePrefix = base.path + "/"
        storage = PrototypeFiles.storage(root: base).path + "/"
        target = site.appendingPathComponent(PrototypeFiles.originalFolder, isDirectory: true)
    }

    /// Copies one stylesheet named by the plan, with everything it imports or loads, and records what `index.html` links.
    mutating func add(listed raw: String) {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while path.hasPrefix("./") { path.removeFirst(2) }
        guard !path.isEmpty, !path.hasPrefix("/"), !listed.contains(path) else { return }
        listed.append(path)
        guard let file = listedStylesheet(path), place(file, limit: PrototypeStyles.maxStyleBytes) else { return }
        if !result.stylesheets.contains(file.destination) { result.stylesheets.append(file.destination) }
        packageLinks = []
        follow(file, depth: 0)
        for link in packageLinks where !result.links.contains(link) { result.links.append(link) }
        result.links.append(PrototypeFiles.originalFolder + "/" + file.destination)
    }

    /// The file of a listed path when it is a plain stylesheet of the project; otherwise nil, with the reason as a gap.
    private mutating func listedStylesheet(_ path: String) -> Source? {
        guard let file = resolve(path, from: base) else { gap("Stylesheet \(path) named by the plan is not inside the project; not copied."); return nil }
        guard isFile(file.url) else { gap("Stylesheet \(path) named by the plan was not found in the project."); return nil }
        guard file.url.pathExtension.lowercased() == "css" else {
            gap("Stylesheet \(path) is not plain CSS (it needs a build step); not copied."); return nil
        }
        return file
    }

    private mutating func gap(_ text: String) {
        if !result.gaps.contains(text) { result.gaps.append(text) }
    }

    // MARK: Finding files

    private func isFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    /// A project path is usable when it is inside the project, not the prototypes themselves and not hidden. What
    /// follows a `node_modules` folder is the package manager's own layout (pnpm keeps packages in `.pnpm`).
    private func usable(_ url: URL) -> String? {
        guard url.path.hasPrefix(basePrefix), !url.path.hasPrefix(storage) else { return nil }
        let projectRelative = String(url.path.dropFirst(basePrefix.count))
        var parts = projectRelative.split(separator: "/")
        if let installed = parts.firstIndex(of: "node_modules") { parts = Array(parts[..<installed]) }
        guard !parts.contains(where: { $0.hasPrefix(".") }) else { return nil }
        return projectRelative
    }

    /// A project file named by a path relative to `folder`.
    private func resolve(_ reference: String, from folder: URL) -> Source? {
        let url = folder.appendingPathComponent(reference).standardizedFileURL.resolvingSymlinksInPath()
        guard let relative = usable(url) else { return nil }
        return Source(url: url, destination: relative)
    }

    /// `a/b/../c` as `a/c`; nil when the path climbs out of its root.
    private static func normalised(_ path: String) -> String? {
        var parts: [Substring] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." { continue }
            if part == ".." { guard !parts.isEmpty else { return nil }; parts.removeLast() } else { parts.append(part) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "/")
    }

    /// The stylesheet path a package specifier names; nil when the reference is not one.
    private static func packageName(_ specifier: String) -> String? {
        var name = specifier
        if name.hasPrefix("~") { name.removeFirst() }
        guard name.lowercased().hasSuffix(".css"), let clean = normalised(name), clean == name,
              !name.hasPrefix("."), !name.contains(":") else { return nil }
        return name
    }

    /// A stylesheet named by a package specifier, found in the `node_modules` of `folder` or of a folder above it.
    private func resolvePackage(_ specifier: String, from folder: URL) -> Source? {
        guard let name = Self.packageName(specifier) else { return nil }
        var directory = folder.standardizedFileURL.resolvingSymlinksInPath()
        while directory.path == base.path || directory.path.hasPrefix(basePrefix) {
            let candidate = directory.appendingPathComponent("node_modules/" + name).standardizedFileURL.resolvingSymlinksInPath()
            if usable(candidate) != nil, isFile(candidate) {
                return Source(url: candidate, destination: "node_modules/" + name, virtual: true)
            }
            if directory.path == base.path { break }
            directory = directory.deletingLastPathComponent()
        }
        return nil
    }

    /// What a relative reference of `css` names: a file beside it, or else a stylesheet of an installed package.
    private func locate(_ reference: String, from css: Source) -> (file: Source, viaPackage: Bool)? {
        let folder = css.url.deletingLastPathComponent()
        // A name written with %20 is found by what it decodes to.
        let name = reference.removingPercentEncoding ?? reference
        if let local = resolve(name, from: folder), fm.fileExists(atPath: local.url.path) {
            guard css.virtual else { return (local, false) }
            return packageMember(local, named: name, in: css).map { ($0, false) }
        }
        return resolvePackage(name, from: folder).map { ($0, true) }
    }

    /// Inside a package the copy keeps the package's own layout, whatever the store path is.
    private func packageMember(_ file: Source, named name: String, in css: Source) -> Source? {
        let joined = (css.destination as NSString).deletingLastPathComponent + "/" + name
        guard let place = Self.normalised(joined), place.hasPrefix("node_modules/") else { return nil }
        return Source(url: file.url, destination: place, virtual: true)
    }

    // MARK: Copying

    /// Copies one file; false (with a gap) when a limit stops it. A file already copied counts as done.
    private mutating func place(_ file: Source, limit: Int) -> Bool {
        if copied.contains(file.destination) { return true }
        // A size that cannot be read counts as zero here; the copy below then reports what is wrong with the file.
        let size = (try? file.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= limit else { gap("\(file.destination) is \(size / 1024) KB, over the \(limit / 1024) KB limit; not copied."); return false }
        guard total + size <= PrototypeStyles.maxTotalBytes, copied.count < PrototypeStyles.maxFiles else {
            reportTotalLimit(at: file.destination)
            return false
        }
        let destination = target.appendingPathComponent(file.destination)
        do {
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            try fm.copyItem(at: file.url, to: destination)
        } catch {
            gap("\(file.destination) could not be copied: \(error.localizedDescription)")
            return false
        }
        copied.insert(file.destination)
        total += size
        return true
    }

    private mutating func reportTotalLimit(at destination: String) {
        guard !limitReported else { return }
        gap("The copy of the original styles stopped at its size limit; later files, starting with \(destination), are missing.")
        limitReported = true
    }

    /// Copies what `css` imports or loads, following imported stylesheets.
    private mutating func follow(_ css: Source, depth: Int) {
        guard let text = try? String(contentsOf: css.url, encoding: .utf8) else { return }
        var missing: [String] = []
        var external = 0
        for reference in PrototypeStyles.references(in: text) {
            if PrototypeStyles.isExternal(reference) { external += 1; continue }
            guard !reference.hasPrefix("/"), let found = locate(reference, from: css) else { missing.append(reference); continue }
            take(found.file, viaPackage: found.viaPackage, depth: depth)
        }
        reportUnfollowed(css.destination, missing: missing, external: external)
    }

    private mutating func take(_ file: Source, viaPackage: Bool, depth: Int) {
        let ext = file.url.pathExtension.lowercased()
        if ext == "css" {
            takeStylesheet(file, viaPackage: viaPackage, depth: depth)
        } else if PrototypeStyles.assetExtensions.contains(ext) {
            if !copied.contains(file.destination), place(file, limit: PrototypeStyles.maxAssetBytes) { result.assets.append(file.destination) }
        }
    }

    private mutating func takeStylesheet(_ file: Source, viaPackage: Bool, depth: Int) {
        // A bare name cannot be reached from the copy, even when the package's own files already pulled the file in.
        let link = PrototypeFiles.originalFolder + "/" + file.destination
        if !copied.contains(file.destination), depth < PrototypeStyles.maxImportDepth, place(file, limit: PrototypeStyles.maxStyleBytes) {
            result.stylesheets.append(file.destination)
            follow(file, depth: depth + 1)
        }
        if viaPackage, copied.contains(file.destination), !packageLinks.contains(link) { packageLinks.append(link) }
    }

    private mutating func reportUnfollowed(_ stylesheet: String, missing: [String], external: Int) {
        if !missing.isEmpty {
            let shown = missing.prefix(3).joined(separator: ", ")
            gap("\(stylesheet) refers to \(missing.count) file\(missing.count == 1 ? "" : "s") that could not be found in the project (\(shown)\(missing.count > 3 ? ", …" : "")).")
        }
        if external > 0 {
            gap("\(stylesheet) loads \(external) resource\(external == 1 ? "" : "s") from the network; they stay as written and need a connection.")
        }
    }
}
