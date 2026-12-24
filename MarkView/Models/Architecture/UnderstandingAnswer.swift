import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The transient, cited answer to an I Need to Understand question. Topic filters keep
/// their existing contract; this contract requires meaning and provenance as well as places.
struct UnderstandingAnswer: Codable {
    struct Section: Codable {
        var text: String
        var sources: [String]
    }
    struct Source: Codable {
        enum Kind: String, Codable { case code, document, component, deployment, commit, pr }
        var id: String
        var kind: Kind
        var label: String
        var path: String
        var start: Int
        var end: Int
        /// Component/deployment id, commit hash or PR number.
        var target: String
        var url: String

        var markdownLink: String? {
            if kind == .code || kind == .document {
                let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
                // A file outside the X-Ray's folder (answered from a folder X-Ray) is kept absolute.
                return (path.hasPrefix("/") ? "file://" + encoded : "../../" + encoded) + "#L\(start)-L\(end)"
            }
            if !url.isEmpty { return url }
            return nil
        }
    }
    var what: Section
    var why: Section
    var how: Section
    var origin: Section
    var originFound: Bool
    var sources: [Source]

    static var schema: [String: Any] {
        let section: [String: Any] = ["type": "object", "properties": [
            "text": ["type": "string"], "sources": ["type": "array", "items": ["type": "string"]]
        ], "required": ["text", "sources"]]
        let source: [String: Any] = ["type": "object", "properties": [
            "id": ["type": "string"], "kind": ["type": "string", "enum": ["code", "document", "component", "deployment", "commit", "pr"]],
            "label": ["type": "string"], "path": ["type": "string"], "start": ["type": "integer"], "end": ["type": "integer"],
            "target": ["type": "string"], "url": ["type": "string"]
        ], "required": ["id", "kind", "label", "path", "start", "end", "target", "url"]]
        return ["type": "object", "properties": ["what": section, "why": section, "how": section, "origin": section,
            "originFound": ["type": "boolean"], "sources": ["type": "array", "items": source]],
            "required": ["what", "why", "how", "origin", "originFound", "sources"]]
    }

    enum Failure: LocalizedError {
        case invalid(String)
        var errorDescription: String? {
            if case .invalid(let reason) = self { return reason }
            return nil
        }
    }

    /// What an answer's citations are checked against.
    struct Evidence {
        let root: URL
        /// The open folder when `root` is one of its sub-folders (a folder X-Ray); a cited
        /// file outside `root` but inside the project is kept by its absolute path.
        var project: URL?
        let components: Set<String>
        let deployment: Set<String>
        let commits: Set<String>
        let pullRequests: Set<String>
    }

    /// Reject incomplete/location-only answers and unreachable evidence rather than
    /// presenting them as a successful answer. File reads run off the main actor.
    static func parse(_ value: Any?, evidence: Evidence) throws -> Self {
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value),
              var answer = try? JSONDecoder().decode(Self.self, from: data) else {
            throw Failure.invalid("The AI returned an empty or incomplete explanatory answer.")
        }
        var ids = Set<String>()
        for i in answer.sources.indices {
            let source = answer.sources[i]
            guard !source.id.isEmpty, source.id.count <= 32, source.id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }),
                  !source.label.isEmpty, ids.insert(source.id).inserted else {
                throw Failure.invalid("The AI returned missing or duplicate evidence identifiers.")
            }
            answer.sources[i] = try verified(source, evidence: evidence)
        }
        try answer.checkSections(sourceIDs: ids)
        return answer
    }

    /// `source` with its location normalized, or an error when what it cites does not exist.
    private static func verified(_ source: Source, evidence: Evidence) throws -> Source {
        var source = source
        switch source.kind {
        case .code, .document:
            return try located(source, evidence: evidence)
        case .component:
            guard evidence.components.contains(source.target) else { throw Failure.invalid("The cited component is absent from X-Ray: \(source.label)") }
            source.url = ""
        case .deployment:
            guard evidence.deployment.contains(source.target) else { throw Failure.invalid("The cited deployment node is absent from X-Ray: \(source.label)") }
            source.url = ""
        case .commit, .pr:
            try checkHistory(source, evidence: evidence)
        }
        return source
    }

    /// A cited commit or pull request is one of the supplied history.
    private static func checkHistory(_ source: Source, evidence: Evidence) throws {
        if source.kind == .pr {
            guard evidence.pullRequests.contains(source.url), isGitHubURL(source.url, kind: .pr, target: source.target) else {
                throw Failure.invalid("The cited pull request was not found in the supplied history.")
            }
            return
        }
        guard evidence.commits.contains(source.target) else { throw Failure.invalid("The cited commit was not found in the supplied history: \(source.label)") }
        // A commit without a remote opens locally through git show.
        if !source.url.isEmpty && !isGitHubURL(source.url, kind: .commit, target: source.target) {
            throw Failure.invalid("The cited commit link is invalid.")
        }
    }

    /// A code or document citation: a readable file with a line range inside it.
    private static func located(_ source: Source, evidence: Evidence) throws -> Source {
        var source = source
        guard let resolved = resolve(source.path, evidence: evidence),
              let text = try? String(contentsOf: resolved.url, encoding: .utf8) else {
            throw Failure.invalid("The cited file could not be read: \(source.path)")
        }
        source.path = resolved.stored
        let count = max(1, text.components(separatedBy: "\n").count)
        source.start = min(max(1, source.start), count)
        source.end = min(max(source.start, source.end), count)
        source.url = ""
        return source
    }

    private static func resolve(_ cited: String, evidence: Evidence) -> (stored: String, url: URL)? {
        if let path = relativePath(cited, root: evidence.root) {
            return (path, evidence.root.appendingPathComponent(path))
        }
        guard let project = evidence.project, let path = relativePath(cited, root: project) else { return nil }
        let url = project.appendingPathComponent(path).standardizedFileURL
        return (url.path, url)
    }

    private func checkSections(sourceIDs: Set<String>) throws {
        for section in [what, why, how, origin] {
            guard !section.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw Failure.invalid("The AI omitted a What, Why, How or Origin section.")
            }
            guard section.sources.allSatisfy(sourceIDs.contains) else { throw Failure.invalid("The answer cites evidence that was not provided.") }
        }
        if originFound {
            guard sources.contains(where: { origin.sources.contains($0.id) && [.document, .commit, .pr].contains($0.kind) }) else {
                throw Failure.invalid("The AI claimed an origin without citing a document, commit or pull request.")
            }
        }
    }

    /// `path` relative to `root`, from a relative path or an absolute one inside `root`.
    static func relativePath(_ path: String, root: URL) -> String? {
        let base = root.standardizedFileURL
        let file = path.hasPrefix("/") ? URL(fileURLWithPath: path).standardizedFileURL : base.appendingPathComponent(path).standardizedFileURL
        guard !path.isEmpty, !path.split(separator: "/").contains(".."),
              file.path.hasPrefix(base.path + "/"),
              file.resolvingSymlinksInPath().path.hasPrefix(base.resolvingSymlinksInPath().path + "/") else { return nil }
        return String(file.path.dropFirst(base.path.count + 1))
    }

    static func isGitHubURL(_ text: String, kind: Source.Kind, target: String) -> Bool {
        guard let url = URL(string: text), url.scheme == "https", url.host == "github.com", url.user == nil,
              url.password == nil, url.query == nil, url.fragment == nil else { return false }
        let parts = url.path.split(separator: "/").map(String.init)
        return parts.count == 4 && parts[2] == (kind == .pr ? "pull" : "commit") && parts[3] == target
    }

    func markdown(question: String) -> String {
        var body = "# \(String(question.prefix(90)).replacingOccurrences(of: "\n", with: " "))\n\n## Question\n\n\(question)\n"
        for (title, section) in [("What", what), ("Why", why), ("How", how), ("Origin", origin)] {
            body += "\n## \(title)\n\n\(section.text)\n"
            if title == "Origin", !originFound { body += "\nNo origin source found.\n" }
            body += citationLine(section.sources)
        }
        body += "\n## Sources\n"
        for source in sources {
            let label = source.label.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
            body += "\n### Source \(source.id)\n\n"
            body += source.markdownLink.map { "[\(label)](<\($0)>)" } ?? "**\(label)**"
            body += " — \(source.kind.rawValue)"
            if source.kind == .component || source.kind == .deployment || source.kind == .commit { body += " (`\(source.target)`)" }
            body += "\n"
        }
        return body
    }

    private func citationLine(_ ids: [String]) -> String {
        guard !ids.isEmpty else { return "" }
        let links = ids.map { id in
            sources.first { $0.id == id }?.markdownLink.map { "[\(id)](<\($0)>)" } ?? "[\(id)]"
        }
        return "\nSources: " + links.joined(separator: ", ") + "\n"
    }

    /// Reserve the numeric id exclusively, so concurrent saves/windows cannot share an
    /// id or overwrite another research file. An unsuccessful save leaves no placeholder.
    func save(question: String, root: URL, author: String, date: String, attachments: [URL] = []) throws -> URL {
        let folder = root.appendingPathComponent("docs/research", isDirectory: true)
        guard ProjectPaths.containsStrictly(folder, root: root) else {
            throw Failure.invalid("The research folder is outside this workspace.")
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var number = try Self.highestResearchNumber(in: folder) + 1
        let filing = Filing(question: question, author: author, date: date, attachments: attachments, root: root)
        while true {
            let id = String(format: "RES-%03d", number)
            let reservation = folder.appendingPathComponent(id + ".reserve")
            do { try AtomicFile.create(Data(), to: reservation) }
            catch let error as POSIXError where error.code == .EEXIST { number += 1; continue }
            defer { try? FileManager.default.removeItem(at: reservation) }
            // Another writer may have occupied this id after our initial directory read.
            let occupied = try FileManager.default.contentsOfDirectory(atPath: folder.path)
                .contains { $0 != reservation.lastPathComponent && ($0 == id + ".md" || $0.hasPrefix(id + "-")) }
            if occupied { number += 1; continue }
            return try write(filing, id: id, in: folder)
        }
    }

    /// What a saved research record holds besides the answer itself.
    private struct Filing {
        let question: String
        let author: String
        let date: String
        let attachments: [URL]
        let root: URL
    }

    private static func highestResearchNumber(in folder: URL) throws -> Int {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        return names.compactMap { name -> Int? in
            guard name.hasPrefix("RES-") else { return nil }
            return Int(name.dropFirst(4).prefix { $0.isNumber })
        }.max() ?? 0
    }

    /// Writes the record under `id` with copies of its attachments; a failure removes the copies.
    private func write(_ filing: Filing, id: String, in folder: URL) throws -> URL {
        let title = String(filing.question.prefix(90)).replacingOccurrences(of: "\n", with: " ")
        let slug = String(title.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }).split(separator: "-").joined(separator: "-")
        let file = folder.appendingPathComponent("\(id)-\(slug.prefix(50)).md")
        var front = FrontMatter()
        front.set("type", "research"); front.set("id", id); front.set("title", title)
        front.set("question", filing.question); front.set("created", filing.date); front.set("author", filing.author)
        front.set("provenance", "I Need to Understand — X-Ray")
        var body = markdown(question: filing.question)
        let assets = folder.appendingPathComponent("assets/" + id + "-" + UUID().uuidString)
        do {
            if !filing.attachments.isEmpty {
                body += try Self.attachmentSection(filing.attachments, to: assets, root: filing.root)
            }
            try AtomicFile.create(front.join(body: body), to: file)
        } catch {
            if !filing.attachments.isEmpty { try? FileManager.default.removeItem(at: assets) }
            throw error
        }
        return file
    }

    private static func attachmentSection(_ files: [URL], to folder: URL, root: URL) throws -> String {
        var section = "\n## Question attachments\n\n"
        for path in try UnderstandingAttachments.copy(files, to: folder, root: root) {
            let relative = String(path.dropFirst("docs/research/".count))
            let image = ["png", "jpg", "jpeg", "gif", "webp", "tiff", "heic"].contains((path as NSString).pathExtension.lowercased())
            section += "\(image ? "!" : "")[\((path as NSString).lastPathComponent)](<\(relative)>)\n\n"
        }
        return section
    }
}

enum UnderstandingAttachments {
    static func copy(_ files: [URL], to folder: URL, root: URL) throws -> [String] {
        guard ProjectPaths.containsStrictly(folder, root: root) else {
            throw UnderstandingAnswer.Failure.invalid("The attachment folder is outside this workspace.")
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            return try files.enumerated().map { index, source in
                let target = folder.appendingPathComponent("\(index + 1)-" + source.lastPathComponent)
                try FileManager.default.copyItem(at: source, to: target)
                return String(target.path.dropFirst(root.standardizedFileURL.path.count + 1))
            }
        } catch { try? FileManager.default.removeItem(at: folder); throw error }
    }
}
