import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The HTML preview of a feature that changes the UI (feature required-html-previews-for-ui-features): what the feature records
/// about changing the UI, the link from the overview to the HTML stored with the feature, and the automated check: the link
/// opens a local HTML file inside the feature folder (DEC-004) and the scripts its pages run parse (BUG-151, DEC-008).
enum FeaturePreview {
    /// Front matter of the overview: `yes` when the feature changes what a user sees, `no` when it does not. A feature without
    /// the key has no record yet.
    static let uiChangeKey = "ui_change"
    /// Where MarkView itself puts a preview: `<feature>/preview/index.html` with its local assets beside it.
    static let folderName = "preview"
    static let entryName = "index.html"
    static let sectionTitle = "Preview"
    static let linkTitle = "Open the HTML preview"
    /// The intake value of a feature made by UI Studio: its change is visible in the running application (DEC-006).
    static let uiStudioIntake = "ui-studio"

    static var entryLink: String { folderName + "/" + entryName }

    // MARK: The record

    /// Whether the feature records a UI change; nil when it records nothing.
    static func changesUI(_ front: FrontMatter) -> Bool? {
        switch front.string(uiChangeKey).trimmingCharacters(in: .whitespaces).lowercased() {
        case "yes", "true": return true
        case "no", "false": return false
        default: return nil
        }
    }

    static func record(_ changesUI: Bool, in front: inout FrontMatter) {
        front.set(uiChangeKey, changesUI ? "yes" : "no")
    }

    // MARK: The link

    private static let linkPattern = try? NSRegularExpression(pattern: #"\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)"#)

    /// The targets of the Markdown links to a local HTML file, in order, without a fragment or a query.
    static func htmlLinks(in markdown: String) -> [String] {
        guard let linkPattern else { return [] }
        let text = markdown as NSString
        return linkPattern.matches(in: markdown, range: NSRange(location: 0, length: text.length)).compactMap { match in
            var target = text.substring(with: match.range(at: 1))
            if let cut = target.firstIndex(where: { $0 == "#" || $0 == "?" }) { target = String(target[..<cut]) }
            let lower = target.lowercased()
            guard lower.hasSuffix(".html") || lower.hasSuffix(".htm") else { return nil }
            // A link with a scheme (https:, file:) or a host is not a file stored with the feature.
            guard !target.contains(":"), !target.hasPrefix("//") else { return nil }
            return target.removingPercentEncoding ?? target
        }
    }

    /// The text of the section `## <title>`, without its heading; nil when the document has no such section.
    private static func section(_ title: String, of markdown: String) -> String? {
        var lines: [String] = []
        var inside = false
        for line in markdown.components(separatedBy: "\n") {
            if line.hasPrefix("## ") {
                if inside { break }
                inside = line.dropFirst(3).trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(title) == .orderedSame
                continue
            }
            if inside { lines.append(line) }
        }
        return inside || !lines.isEmpty ? lines.joined(separator: "\n") : nil
    }

    /// The preview link of an overview: the first link to a local HTML file in its Preview section, else the first one anywhere.
    static func link(in overview: String) -> String? {
        if let own = section(sectionTitle, of: overview).flatMap({ htmlLinks(in: $0).first }) { return own }
        return htmlLinks(in: overview).first
    }

    /// The overview with its Preview section linking to `link`: the section is replaced when there is one, else it is put before
    /// the acceptance criteria (or at the end), so the link is on the page a reviewer opens first.
    static func settingLink(_ link: String, in overview: String) -> String {
        let block = "## \(sectionTitle)\n\n[\(linkTitle)](\(link))\n"
        var lines = overview.components(separatedBy: "\n")
        func heading(_ line: String, is title: String) -> Bool {
            line.hasPrefix("## ") && line.dropFirst(3).trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(title) == .orderedSame
        }
        if let start = lines.firstIndex(where: { heading($0, is: sectionTitle) }) {
            let end = lines[(start + 1)...].firstIndex { $0.hasPrefix("## ") } ?? lines.count
            lines.replaceSubrange(start..<end, with: block.components(separatedBy: "\n"))
            return lines.joined(separator: "\n")
        }
        if let criteria = lines.firstIndex(where: { heading($0, is: "Acceptance Criteria") }) {
            lines.insert(contentsOf: block.components(separatedBy: "\n"), at: criteria)
            return lines.joined(separator: "\n")
        }
        return overview.trimmingCharacters(in: .newlines) + "\n\n" + block
    }

    // MARK: The check

    enum Check: Equatable {
        case opens(link: String, file: URL)
        /// The link opens, but a script its pages run does not parse, so the page opens blank or half drawn (BUG-151).
        case scriptFails(link: String, file: URL, problem: String)
        /// What is missing or broken, written for the author.
        case failed(String)

        var problem: String? {
            switch self {
            case .opens: return nil
            case .scriptFails(_, _, let problem), .failed(let problem): return problem
            }
        }
        /// The page the link opens, also when its script fails: the author may still look at it.
        var file: URL? {
            switch self {
            case .opens(_, let file), .scriptFails(_, let file, _): return file
            case .failed: return nil
            }
        }
    }

    /// Whether the overview's link opens a local HTML file stored with the feature, and whether the scripts of the pages beside it
    /// parse. Nothing else is checked: a page whose stylesheet is missing passes, and the reviewer judges the rendering (DEC-004).
    static func check(overview: String, folder: URL) -> Check {
        guard let link = link(in: overview) else {
            return .failed("The overview has no link to an HTML preview. Save the preview in the feature folder "
                           + "(for example \(entryLink)) and link it from the overview: [\(linkTitle)](\(entryLink)).")
        }
        guard !link.hasPrefix("/") else {
            return .failed("The preview link \(link) is an absolute path. Link the HTML file by its path inside the feature folder.")
        }
        let file = folder.appendingPathComponent(link).standardizedFileURL
        guard ProjectPaths.containsStrictly(file, root: folder) else {
            return .failed("The preview link \(link) points outside the feature folder. Store the HTML and its local assets with the feature.")
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return .failed("The preview link \(link) does not open: the file is missing from the feature folder.")
        }
        guard let handle = try? FileHandle(forReadingFrom: file) else {
            return .failed("The preview link \(link) does not open: the file cannot be read.")
        }
        defer { try? handle.close() }
        guard let start = try? handle.read(upToCount: 1), !start.isEmpty else {
            return .failed("The preview link \(link) opens an empty file.")
        }
        let problems = FeaturePreviewScripts.problems(inFolder: file.deletingLastPathComponent(), base: folder)
        if !problems.isEmpty { return .scriptFails(link: link, file: file, problem: scriptProblem(problems)) }
        return .opens(link: link, file: file)
    }

    /// The author's words for scripts of a preview that do not parse.
    static func scriptProblem(_ problems: [FeaturePreviewScripts.Problem]) -> String {
        let listed = problems.prefix(3).map(\.text).joined(separator: "; ") + (problems.count > 3 ? "; and \(problems.count - 3) more" : "")
        return "The HTML preview opens blank: its script does not parse (\(listed)). Update the preview to repair it."
    }

    /// What a transition to Ready or a start of implementation reads (`LifecycleCondition.htmlPreview`).
    /// `atReadyOrLater`: the feature already is in the Ready status or past it. A feature there with no record got there before
    /// the rule and keeps its exemption until its UI requirements change, which records `ui_change: yes` (DEC-003).
    static func evidence(front: FrontMatter, overview: String, folder: URL, atReadyOrLater: Bool) -> PreviewEvidence {
        if front.string("intake") == uiStudioIntake {
            return .notRequired("made by UI Studio: the change is visible in the application")
        }
        switch changesUI(front) {
        case false?:
            return .notRequired("the feature records no UI change")
        case nil:
            if atReadyOrLater { return .notRequired("ready before the preview rule, and its UI requirements have not changed since") }
            return .broken("The feature does not record whether it changes the UI. Record it in the feature panel "
                           + "(Changes the UI: yes or no) or with markview_update_feature (changes_ui).")
        case true?:
            switch check(overview: overview, folder: folder) {
            case .opens(let link, _): return .working(link: link)
            case .scriptFails(_, _, let problem), .failed(let problem): return .broken(problem)
            }
        }
    }

    // MARK: Files

    /// File types a preview may be made of. Text only for what an assistant writes; a copied prototype also brings images and fonts.
    static let writableExtensions: Set<String> = ["html", "htm", "css", "js", "json", "svg", "txt"]

    /// A safe relative path for a preview file an assistant returned: no absolute path, no `..`, no hidden part, a known text type.
    static func validFilePath(_ path: String) -> String? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/"), !trimmed.contains("\\") else { return nil }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0.hasPrefix(".") }) else { return nil }
        guard let last = parts.last, writableExtensions.contains((last as NSString).pathExtension.lowercased()) else { return nil }
        return parts.joined(separator: "/")
    }

    /// The text files of a preview folder (relative path, text), the entry page first, up to `limit` characters in all; empty
    /// when there is no folder. What a revision is given to revise.
    static func textFiles(in folder: URL, limit: Int) -> [(path: String, content: String)] {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                          options: [.skipsHiddenFiles]) else { return [] }
        let root = folder.standardizedFileURL.path + "/"
        var files: [(path: String, content: String)] = []
        for case let url as URL in walker where writableExtensions.contains(url.pathExtension.lowercased()) {
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(root), (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let content = try? String(contentsOf: url, encoding: .utf8) else { continue }
            files.append((String(path.dropFirst(root.count)), content))
        }
        files.sort { ($0.path == entryName ? "" : $0.path) < ($1.path == entryName ? "" : $1.path) }
        var left = limit
        return files.compactMap { file in
            guard left > 0 else { return nil }
            left -= file.content.count
            return file
        }
    }

    struct WriteFailure: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    /// Replaces the feature's preview folder with `files` (relative path, text). The entry page must be among them. The new
    /// folder is built beside the old one and swapped in, so a failed write leaves the earlier preview as it was.
    static func write(files: [(path: String, content: String)], to featureFolder: URL) throws {
        var valid: [(path: String, content: String)] = []
        for file in files {
            guard let path = validFilePath(file.path) else { throw WriteFailure(message: "The preview file \"\(file.path)\" has a path or a type that cannot be saved.") }
            valid.append((path, file.content))
        }
        guard valid.contains(where: { $0.path == entryName }) else { throw WriteFailure(message: "The preview has no \(entryName).") }
        let fm = FileManager.default
        let staging = featureFolder.appendingPathComponent(".\(folderName)-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        for file in valid {
            let target = staging.appendingPathComponent(file.path)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try AtomicFile.write(Data(file.content.utf8), to: target)
        }
        try install(staging, in: featureFolder)
    }

    /// Copies a folder that opens from disk (a prototype's `site/`) as the feature's preview folder, with everything in it.
    static func copy(site: URL, to featureFolder: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: site.appendingPathComponent(entryName).path) else {
            throw WriteFailure(message: "The prototype has no \(entryName) to copy as the preview.")
        }
        try fm.createDirectory(at: featureFolder, withIntermediateDirectories: true)
        let staging = featureFolder.appendingPathComponent(".\(folderName)-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        try fm.copyItem(at: site, to: staging)
        try install(staging, in: featureFolder)
    }

    /// What an attachment may bring as a preview: a page, and the files a page loads from beside it.
    static func isPage(_ url: URL) -> Bool { ["html", "htm"].contains(url.pathExtension.lowercased()) }
    static let assetExtensions: Set<String> = ["css", "js", "json", "svg", "png", "jpg", "jpeg", "gif", "webp", "woff", "woff2", "ttf", "otf"]
    static func isAsset(_ url: URL) -> Bool { assetExtensions.contains(url.pathExtension.lowercased()) }

    /// Makes `page` the entry page of the feature's preview folder, with `assets` beside it under their own names.
    static func importFiles(page: URL, assets: [URL], to featureFolder: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: featureFolder, withIntermediateDirectories: true)
        let staging = featureFolder.appendingPathComponent(".\(folderName)-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        try fm.copyItem(at: page, to: staging.appendingPathComponent(entryName))
        for asset in assets where asset.lastPathComponent != entryName {
            let target = staging.appendingPathComponent(asset.lastPathComponent)
            if !fm.fileExists(atPath: target.path) { try fm.copyItem(at: asset, to: target) }
        }
        try install(staging, in: featureFolder)
    }

    private static func install(_ staging: URL, in featureFolder: URL) throws {
        let fm = FileManager.default
        let target = featureFolder.appendingPathComponent(folderName, isDirectory: true)
        if fm.fileExists(atPath: target.path) {
            _ = try fm.replaceItemAt(target, withItemAt: staging)
        } else {
            try fm.moveItem(at: staging, to: target)
        }
    }

    // MARK: Words for the hand-off

    /// The reminder a hand-off shows and sends: the reviewer looks at the rendered page before implementation starts (DEC-004,
    /// DEC-005). Nothing is recorded and nothing is blocked by it.
    static func reviewReminder(link: String) -> String {
        "This feature changes the UI. Before implementation, open its HTML preview (\(link)) and check the rendering: styling and "
        + "layout are intact, every new or changed component is shown in context, and every affected screen and visually distinct "
        + "state of the requirements can be reached. Return the feature for correction if the preview is stale or incomplete."
    }
}
