import Foundation

/// Reading the feature and bug files, finding the item a file belongs to, and their Git history.
extension FeatureStore {
    nonisolated static func loadBugs(_ folder: URL) -> [BugReport] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "md" && $0.lastPathComponent.lowercased() != "readme.md" }
            .compactMap(BugReport.load)
            .sorted { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedDescending }
    }

    nonisolated static func loadAll(_ folder: URL) -> [Feature] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return dirs.filter { $0.hasDirectoryPath || (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .compactMap(Feature.load(folder:))
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// Paths and modification dates of every file under `features/`.
    nonisolated static func fingerprint(_ folder: URL) -> String {
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
                                                              options: [.skipsHiddenFiles]) else { return "" }
        var parts: [String] = []
        while let url = enumerator.nextObject() as? URL {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
            parts.append(url.path + "@" + String(date))
        }
        return parts.sorted().joined(separator: "|")
    }

    /// Is `url` a file of one of the features? Returns the feature and, for an object, the object.
    func locate(_ url: URL) -> (feature: Feature, object: FeatureObject?)? {
        let path = url.standardizedFileURL.path
        for feature in features where path.hasPrefix(feature.folder.standardizedFileURL.path + "/") {
            let object = feature.allObjects.first { $0.url.standardizedFileURL.path == path }
            return (feature, object)
        }
        return nil
    }

    func bug(at url: URL) -> BugReport? {
        let path = url.standardizedFileURL.path
        return bugs.first { $0.url.standardizedFileURL.path == path }
    }

    // MARK: History (spec §30)

    /// Recent commits touching a path: "abc1234 · 2 days ago · Boris · message".
    func history(of url: URL, limit: Int = 15) async -> [String] {
        guard let root else { return [] }
        let output = await GitHubClient.execute(["log", "-n", String(limit), "--format=%h · %ar · %an · %s", "--", url.path],
                                                in: root, git: true)
        return output.stdout.split(separator: "\n").map(String.init)
    }

    /// Project-relative path for display and for the AI.
    func relativePath(_ url: URL) -> String {
        guard let root else { return url.path }
        let base = root.standardizedFileURL.path + "/"
        let path = url.standardizedFileURL.path
        return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : path
    }
}
