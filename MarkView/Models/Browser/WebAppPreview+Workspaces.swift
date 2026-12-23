import Foundation

extension WebAppPreview {
    // MARK: - Workspaces

    /// How far below the project root a workspace declaration is looked for (`apps/strikedesk/app` is three levels down).
    static let workspaceDepth = 4
    /// At most this many folders are listed while looking for workspaces, shallowest first, so a huge tree cannot stall the discovery.
    private static let workspaceScanLimit = 400
    /// At most this many packages are taken from one workspace declaration.
    private static let workspaceMemberLimit = 200

    /// The packages of every workspace declared in `root` or up to `workspaceDepth` levels below it: the `packages:` of
    /// a `pnpm-workspace.yaml` and the `workspaces` of a `package.json`, with their globs expanded. An app of a monorepo
    /// usually lives there (`apps/strikedesk/app/packages/shell`), deeper than the plain two-level scan reaches.
    static func workspacePackages(root: URL, fileManager: FileManager = .default) -> [URL] {
        var members: [URL] = []
        var queue: [(folder: URL, depth: Int)] = [(root, 0)]
        var index = 0
        while index < queue.count, index < workspaceScanLimit {
            let (folder, depth) = queue[index]
            index += 1
            members += workspaceMembers(of: folder, fileManager)
            if depth < workspaceDepth { queue += subfolders(of: folder, fileManager).map { ($0, depth + 1) } }
        }
        var seen = Set<String>()
        return members.filter { seen.insert($0.standardizedFileURL.path).inserted }.sorted { $0.path < $1.path }
    }

    private static func workspaceMembers(of folder: URL, _ fileManager: FileManager) -> [URL] {
        var patterns: [String] = []
        if let text = try? String(contentsOf: folder.appendingPathComponent("pnpm-workspace.yaml"), encoding: .utf8) {
            patterns += yamlList(named: "packages", in: text)
        }
        if let package = readJSON(folder.appendingPathComponent("package.json")) {
            if let list = package["workspaces"] as? [String] {
                patterns += list
            } else if let list = (package["workspaces"] as? [String: Any])?["packages"] as? [String] {
                patterns += list
            }
        }
        let includes = patterns.filter { !$0.hasPrefix("!") }
        guard !includes.isEmpty else { return [] }
        let excluded = Set(patterns.filter { $0.hasPrefix("!") }.flatMap { expand(String($0.dropFirst()), in: folder, fileManager) }
            .map { $0.standardizedFileURL.path })
        return includes.flatMap { expand($0, in: folder, fileManager) }
            .filter { !excluded.contains($0.standardizedFileURL.path) }
            .prefix(workspaceMemberLimit).map { $0 }
    }

    /// The folders a workspace glob names, relative to `folder`: `packages/*`, `apps/**`, `libs/ui-*`, `tools/cli`.
    private static func expand(_ pattern: String, in folder: URL, _ fileManager: FileManager) -> [URL] {
        var text = pattern.trimmingCharacters(in: .whitespaces)
        while text.hasPrefix("./") { text.removeFirst(2) }
        while text.hasSuffix("/") { text.removeLast() }
        let segments = text.split(separator: "/").map(String.init)
        guard !segments.isEmpty, !segments.contains("..") else { return [] }
        return folders(matching: segments[...], under: folder, levels: 0, fileManager)
    }

    /// The folders under `current` that the remaining glob `segments` name; `levels` counts the folders `**` went down.
    private static func folders(matching segments: ArraySlice<String>, under current: URL, levels: Int, _ fileManager: FileManager) -> [URL] {
        guard let first = segments.first else { return [current] }
        let rest = segments.dropFirst()
        if first == "**" {
            // Zero or more folders, a few levels at most.
            let here = folders(matching: rest, under: current, levels: levels, fileManager)
            guard levels < 3 else { return here }
            return here + subfolders(of: current, fileManager).flatMap { folders(matching: segments, under: $0, levels: levels + 1, fileManager) }
        }
        if first.contains(where: { "*?[".contains($0) }) {
            return subfolders(of: current, fileManager).filter { fnmatch(first, $0.lastPathComponent, 0) == 0 }
                .flatMap { folders(matching: rest, under: $0, levels: levels, fileManager) }
        }
        let child = current.appendingPathComponent(first)
        return isFolder(child) ? folders(matching: rest, under: child, levels: levels, fileManager) : []
    }

    /// The `- item` lines under a top-level `key:` of a small YAML file such as pnpm-workspace.yaml, or an inline
    /// `key: [a, b]`. Quotes and comments are dropped; nothing else of YAML is understood.
    static func yamlList(named key: String, in text: String) -> [String] {
        func unquoted(_ item: some StringProtocol) -> String {
            item.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'")))
        }
        var items: [String] = []
        var inside = false
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? raw
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("-") {
                if inside { items.append(unquoted(trimmed.dropFirst())) }
                continue
            }
            guard line.first?.isWhitespace == false else { continue }
            inside = false
            guard trimmed.hasPrefix(key + ":") else { continue }
            let rest = trimmed.dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix("[") {
                items += rest.dropFirst().prefix { $0 != "]" }.split(separator: ",").map { unquoted($0) }
            } else {
                inside = rest.isEmpty
            }
        }
        return items.filter { !$0.isEmpty }
    }
}
