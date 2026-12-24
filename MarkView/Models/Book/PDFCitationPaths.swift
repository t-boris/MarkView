import Foundation

/// Strict project containment and relative-path helpers for PDF citations (DEC-006).
enum PDFCitationPaths {
    /// Returns the POSIX path of `fileURL` relative to `projectRoot` iff the resolved real file sits
    /// strictly inside the resolved `projectRoot`. Symlinks escaping `projectRoot` and sibling prefixes
    /// (e.g. `/tmp/proj2` vs `/tmp/proj`) are rejected.
    static func projectRelativePath(for fileURL: URL, in projectRoot: URL) -> String? {
        guard fileURL.isFileURL, projectRoot.isFileURL else { return nil }
        let resolvedRoot = projectRoot.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedFile = fileURL.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"
        guard resolvedFile.hasPrefix(prefix) else { return nil }
        let relative = String(resolvedFile.dropFirst(prefix.count))
        return relative.isEmpty ? nil : relative
    }

    /// Resolves a stored project-relative path strictly inside `projectRoot`. Rejects absolute paths,
    /// `..` traversal, control characters, URL schemes, and symlinks pointing outside `projectRoot`.
    static func resolve(relativePath: String, in projectRoot: URL) -> URL? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.contains("://"),
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            return nil
        }
        let components = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !components.contains(""), !components.contains("."), !components.contains("..") else { return nil }
        let candidate = components.reduce(projectRoot.standardizedFileURL) { $0.appendingPathComponent($1) }
        guard FileManager.default.fileExists(atPath: candidate.path),
              projectRelativePath(for: candidate, in: projectRoot) != nil else {
            return nil
        }
        return candidate.standardizedFileURL
    }

    /// Finds the project root containing `noteURL`. Prefers `openProjectRoot` when it contains `noteURL`;
    /// otherwise detects a feature object note at `<root>/docs/features/<slug>/<kind>/<file>.md` so
    /// citations still reopen after an app restart even if the note was opened directly.
    static func projectRoot(forNote noteURL: URL, openProjectRoot: URL?) -> URL? {
        if let openProjectRoot, projectRelativePath(for: noteURL, in: openProjectRoot) != nil {
            return openProjectRoot.standardizedFileURL
        }
        let resolved = noteURL.resolvingSymlinksInPath().standardizedFileURL
        let components = resolved.pathComponents
        // Look for .../docs/features/<slug>/<folder>/<note>.md
        for index in stride(from: components.count - 4, through: 1, by: -1) {
            if components[index] == "docs", index + 1 < components.count, components[index + 1] == "features" {
                let rootComponents = Array(components[0..<index])
                let path = NSString.path(withComponents: rootComponents)
                if !path.isEmpty { return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL }
            }
        }
        return nil
    }

    /// Computes a percent-encoded relative Markdown link path from `noteURL`'s folder to the project-relative
    /// `pdfPath` inside `projectRoot`. Always starts with `./` or `../` so DOMPurify treats it as relative.
    static func markdownLinkPath(fromNote noteURL: URL, toProjectRelative pdfPath: String, projectRoot: URL) -> String {
        let noteDirRelative = projectRelativePath(for: noteURL.deletingLastPathComponent(), in: projectRoot)
        let fromParts = (noteDirRelative?.split(separator: "/").map(String.init)) ?? []
        let toParts = pdfPath.split(separator: "/").map(String.init)
        var common = 0
        while common < fromParts.count, common < toParts.count, fromParts[common] == toParts[common] {
            common += 1
        }
        let ups = Array(repeating: "..", count: fromParts.count - common)
        let downs = toParts[common...].map(encodePathComponent)
        let combined = ups + downs
        if combined.isEmpty { return "./" }
        let joined = combined.joined(separator: "/")
        return ups.isEmpty ? "./" + joined : joined
    }

    private static let pathSegmentAllowed: CharacterSet = {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/:?#[]@!$&'()*+,;=% ")
        return allowed
    }()

    private static func encodePathComponent(_ segment: String) -> String {
        segment.addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed) ?? segment
    }
}

/// Builds and parses citation link fragments (`#page=2&mv-citation=CIT-001`).
enum PDFCitationLink {
    static let citationKey = "mv-citation"
    static let pageKey = "page"

    static func href(fromNote noteURL: URL, citation: PDFCitation, projectRoot: URL) -> String {
        let path = PDFCitationPaths.markdownLinkPath(fromNote: noteURL, toProjectRelative: citation.document, projectRoot: projectRoot)
        let encodedID = citation.id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? citation.id
        return "\(path)#\(pageKey)=\(citation.page)&\(citationKey)=\(encodedID)"
    }

    static func citationID(in fragment: String?) -> String? {
        guard let value = fragmentValue(for: citationKey, in: fragment), !value.isEmpty else { return nil }
        return value
    }

    static func pageNumber(in fragment: String?) -> Int? {
        guard let value = fragmentValue(for: pageKey, in: fragment), let page = Int(value), page > 0 else { return nil }
        return page
    }

    private static func fragmentValue(for key: String, in fragment: String?) -> String? {
        guard let fragment, !fragment.isEmpty else { return nil }
        for part in fragment.split(separator: "&") {
            let pair = part.split(separator: "=", maxSplits: 1)
            guard pair.count == 2, pair[0] == key else { continue }
            return String(pair[1]).removingPercentEncoding ?? String(pair[1])
        }
        return nil
    }
}
