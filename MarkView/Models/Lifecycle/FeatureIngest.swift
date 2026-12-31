#if canImport(MarkViewCore)
import MarkViewCore
#endif
import PDFKit
import UniformTypeIdentifiers

/// Bringing material into a feature (spec §9–10): files, PDFs, images, URLs, GitHub issues,
/// pasted text and voice notes become sources (references/SRC-…); the AI names their role and
/// extracts candidate facts, which the user accepts or rejects before they count.
extension FeatureAssistant {
    enum SourceOrigin {
        case file(URL)
        case url(URL)
        case gitHubIssue(Int)
        case text(title: String, text: String, kind: String)
        case voice(text: String)
    }

    /// Add a source and extract its facts. Returns the source id.
    @discardableResult
    func ingest(_ origin: SourceOrigin, into slug: String) async -> String? {
        guard let added = await addSource(origin, into: slug) else { return nil }
        await extractFacts(slug, source: added.id, content: added.content)
        return added.id
    }

    /// The files attached to a new feature. Each becomes a source in the order given, so their ids follow it; then their facts are
    /// extracted `CLICompletion.sideBySide` at a time, since no file's facts depend on another's.
    func ingestFiles(_ urls: [URL], into slug: String) async {
        var added: [(id: String, content: String)] = []
        for url in urls {
            if let source = await addSource(.file(url), into: slug) { added.append(source) }
        }
        do {
            _ = try await SideBySide.map(added, limit: CLICompletion.sideBySide, work: { @MainActor [weak self] source in
                await self?.extractFacts(slug, source: source.id, content: source.content)
            })
        } catch {
            // Only a cancellation gets here: the sources are already saved, without the facts not yet extracted.
            AppLog.store.notice("Fact extraction of attached files was cancelled; the sources are kept")
        }
    }

    /// What a source is made of: its title, where it came from, and the text its facts are extracted from.
    private struct SourceMaterial {
        var title: String
        var origin: String
        var content: String
    }

    /// The source object of `origin` (a file is copied in under its id), with the text its facts are extracted from.
    private func addSource(_ origin: SourceOrigin, into slug: String) async -> (id: String, content: String)? {
        guard store.feature(slug) != nil else { return nil }
        let material: SourceMaterial
        do {
            material = try await read(origin)
        } catch {
            self.error = "Could not add the source: \(error.localizedDescription)"
            return nil
        }
        var body = "## Origin\n\n\(material.origin)\n"
        if case .file = origin {} else { body += "\n## Content\n\n\(material.content.prefix(60_000))\n" }
        // The object first (it reserves the id), then the file copied under that id.
        guard let source = store.create(.source, in: slug, FeatureObjectDraft(
            title: material.title,
            fields: [("origin", .string(material.origin)), ("file", .string("")),
                     ("role", .string("")), ("facts", .list([]))],
            body: body, provenance: Self.provenance(origin))) else { return nil }
        if case .file(let url) = origin { await attach(url, to: source, in: slug) }
        return (source.id, material.content)
    }

    private func read(_ origin: SourceOrigin) async throws -> SourceMaterial {
        switch origin {
        case .file(let url):
            return SourceMaterial(title: url.lastPathComponent, origin: "file", content: await Self.readableText(of: url))
        case .url(let url):
            let title = url.host.map { "\($0)\(url.path)" } ?? url.absoluteString
            return SourceMaterial(title: title, origin: url.absoluteString, content: try await Self.fetchText(url))
        case .gitHubIssue(let number):
            return try await gitHubMaterial(number)
        case .text(let title, let text, let kind):
            return SourceMaterial(title: title.isEmpty ? kind.capitalized : title, origin: kind, content: text)
        case .voice(let text):
            return SourceMaterial(title: "Voice note", origin: "voice", content: text)
        }
    }

    private func gitHubMaterial(_ number: Int) async throws -> SourceMaterial {
        guard let client = gitHubClient() else {
            throw GitHubError(message: "Turn on the GitHub integration to import issues.")
        }
        let issue = try await client.issue(number)
        let content = "# \(issue.title)\n\n\(issue.body ?? "")\n\n"
            + (issue.comments ?? []).map { "**\($0.author?.login ?? "someone")**: \($0.body)" }.joined(separator: "\n\n")
        return SourceMaterial(title: "#\(number) \(issue.title)", origin: issue.url, content: content)
    }

    /// Copies an attached file beside its source object and names it there.
    private func attach(_ url: URL, to source: FeatureObject, in slug: String) async {
        let copy = source.url.deletingLastPathComponent().appendingPathComponent("\(source.id)-\(url.lastPathComponent)")
        let copied = await Task.detached { () -> Bool in
            do {
                try FileManager.default.copyItem(at: url, to: copy)
                return true
            } catch {
                AppLog.store.error("An attached file could not be copied beside its source: error \((error as NSError).code)")
                return false
            }
        }.value
        guard copied else { return }
        store.update(source.id, in: slug) { front, body in
            front.set("file", copy.lastPathComponent)
            body += "\nFile: [\(copy.lastPathComponent)](\(copy.lastPathComponent))\n"
        }
    }

    private static func provenance(_ origin: SourceOrigin) -> String {
        switch origin {
        case .file(let url): return url.pathExtension.lowercased() == "pdf" ? "Extracted from PDF" : "Imported file"
        case .url: return "Imported from URL"
        case .gitHubIssue: return "Imported from GitHub"
        case .text(_, _, let kind): return "Pasted \(kind)"
        case .voice: return "Transcribed voice note"
        }
    }

    /// Role of a source and the facts it states, as candidates (spec §10).
    func extractFacts(_ slug: String, source id: String, content: String) async {
        guard let feature = store.feature(slug), let source = feature.object(id) else { return }
        let file = source.front.string("file")
        let fileNote = file.isEmpty ? "" : "\nThe source file is at \(store.relativePath(source.url.deletingLastPathComponent().appendingPathComponent(file))) — read it when its text below is empty or partial (images: look at them)."
        let prompt = await context(feature, query: String(content.prefix(300))) + """

        ## New source \(id): \(source.title)\(fileNote)

        \(content.prefix(50_000))

        Task: decide the role this source plays for the feature, summarise it in 2–3 sentences, and extract \
        the facts relevant to the feature as candidates (not yet requirements). Mark each fact "stated" when \
        the source says it explicitly, "likely" when it is only implied.
        """
        let factSchema: [String: Any] = ["type": "object",
                                         "properties": ["text": ["type": "string"], "certainty": ["type": "string", "enum": ["stated", "likely"]]],
                                         "required": ["text", "certainty"]]
        let schema: [String: Any] = ["type": "object",
                                     "properties": ["role": ["type": "string", "enum": FeatureVocabulary.sourceRoles],
                                                    "summary": ["type": "string"],
                                                    "facts": ["type": "array", "items": factSchema]],
                                     "required": ["role", "summary", "facts"]]
        // Sources added one by one (each file chosen on the Sources panel is its own job) and a new feature's attachments share the
        // assistant's slots instead of all asking at once.
        guard let object = try? await factSlots.run({ await structured("ingest:" + id, as: .ingest, for: .feature(slug), prompt: prompt, schema: schema) }) else { return }
        // The user's own words (the intake text, a voice note) state facts nobody needs to accept;
        // material from elsewhere stays pending until the user accepts it.
        let own = ["intake", "voice"].contains(source.front.string("origin"))
        let facts = (object["facts"] as? [[String: Any]] ?? []).map { f -> YAMLValue in
            let certainty = f["certainty"] as? String ?? "likely"
            return .map([("text", .string(f["text"] as? String ?? "")), ("certainty", .string(certainty)),
                         ("status", .string(own && certainty == "stated" ? "accepted" : "pending"))])
        }
        store.update(id, in: slug) { front, body in
            front.set("role", object["role"] as? String ?? "")
            front["facts"] = .list(facts)
            body = "## Summary\n\n\(object["summary"] as? String ?? "")\n\n" + body
        }
    }

    /// Accept, reject or edit one extracted fact.
    func setFact(_ slug: String, source id: String, index: Int, status: String, text: String? = nil) {
        store.update(id, in: slug) { front, _ in
            var facts = front["facts"]?.list ?? []
            guard facts.indices.contains(index) else { return }
            var entries = facts[index].entries
            if let i = entries.firstIndex(where: { $0.key == "status" }) { entries[i].value = .string(status) } else { entries.append(("status", .string(status))) }
            if let text, let i = entries.firstIndex(where: { $0.key == "text" }) { entries[i].value = .string(text) }
            facts[index] = .map(entries)
            front["facts"] = .list(facts)
        }
    }

    // MARK: Reading sources

    /// Text of a file: Markdown/text/code as is, PDFs through PDFKit, audio through Whisper,
    /// images left for the assistant to look at.
    nonisolated static func readableText(of url: URL) async -> String {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            guard let document = PDFDocument(url: url) else { return "" }
            return (0..<document.pageCount).compactMap { document.page(at: $0)?.string }.joined(separator: "\n\n")
        }
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .audio) {
                return await MainActor.run { WhisperClient() }.transcribe(fileURL: url) ?? ""
            }
            if type.conforms(to: .image) { return "" }
        }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    /// A web page as plain text (scripts, styles and tags removed).
    nonisolated static func fetchText(_ url: URL) async throws -> String {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { throw GitHubError(message: "Only web addresses can be added.") }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("Mozilla/5.0 MarkView", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw GitHubError(message: "The page answered \(http.statusCode).")
        }
        let html = String(decoding: data.prefix(3_000_000), as: UTF8.self)
        var text = html
        for pattern in ["(?is)<script.*?</script>", "(?is)<style.*?</style>", "(?is)<!--.*?-->"] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: "(?i)<(br|/p|/div|/li|/h[1-6]|/tr)[^>]*>", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        for (entity, char) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")] {
            text = text.replacingOccurrences(of: entity, with: char)
        }
        text = text.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\n\\s*\\n+", with: "\n\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
