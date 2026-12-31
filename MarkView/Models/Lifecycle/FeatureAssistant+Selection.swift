import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension FeatureAssistant {
    // MARK: - Contextual actions (spec §8)

    /// An action on text selected in a document. Answers appear in the Feature tab; the
    /// object actions create the object in the feature.
    func perform(_ action: FeatureAction, selection: String, document: String?, question: String = "", feature slug: String?) async {
        let feature = slug.flatMap { store.feature($0) }
        let where_ = document.map { " (in \($0))" } ?? ""
        var featureContext = ""
        if let feature { featureContext = await context(feature, query: selection) }
        let base = featureContext + "\n\n## Selected text\(where_)\n\n\(selection.prefix(12_000))\n"
        switch action {
        case .requirement, .decision, .question:
            guard let slug, feature != nil else {
                error = "Open or create a feature first: the object is stored in a feature."
                return
            }
            await createFromSelection(action, base: base, selection: selection, document: document, slug: slug)
        case .research:
            guard let slug else { error = "Open or create a feature first."; return }
            await researchSelection(selection, slug: slug)
        default:
            let prompt = base + "\n" + action.instruction + (question.isEmpty ? "" : "\n\nThe user's question: \(question)")
                + "\n\nAnswer in Markdown, concisely."
            await answerInResults(action, prompt: prompt, feature: slug)
        }
    }

    private func researchSelection(_ selection: String, slug: String) async {
        guard let note = await research(slug, topic: selection) else { return }
        results.insert(FeatureResult(title: "Research: \(note.title)", text: note.section("Summary"), pending: false, feature: slug), at: 0)
    }

    /// The answer to a text action, streamed into a result of the Feature tab.
    private func answerInResults(_ action: FeatureAction, prompt: String, feature slug: String?) async {
        let item = FeatureResult(title: action.title, text: "", pending: true, feature: slug)
        results.insert(item, at: 0)
        let resultID = item.id
        let streamed = StreamedText()
        let result = await run("action:\(action.rawValue):" + resultID.uuidString, as: .featureAction, for: slug.map(UsageTask.feature), prompt: prompt, schema: nil, onDelta: { text in
            Task { @MainActor in
                streamed.value += text
                self.updateResult(resultID) { $0.text = streamed.value }
            }
        })
        updateResult(resultID) { r in
            r.text = result.map { $0.text.isEmpty ? streamed.value : $0.text } ?? (streamed.value.isEmpty ? (self.error ?? "Failed") : streamed.value)
            r.pending = false
            if action == .diagram, let mermaid = Self.mermaidBlock(r.text) { r.diagram = mermaid }
        }
    }

    func updateResult(_ id: UUID, _ change: (inout FeatureResult) -> Void) {
        guard let index = results.firstIndex(where: { $0.id == id }) else { return }
        change(&results[index])
    }

    private func createFromSelection(_ action: FeatureAction, base: String, selection: String, document: String?, slug: String) async {
        let provenance = "Created from selection" + (document.map { " in \($0)" } ?? "")
        switch action {
        case .requirement:
            let prompt = base + "\nTask: turn the selected text into one well-formed requirement with acceptance criteria."
            guard let result = await run("create-req:" + slug, as: .createRequirement, for: .feature(slug), prompt: prompt, schema: Self.object(["requirement": Self.requirementSchema])),
                  let r = (result.structured as? [String: Any])?["requirement"] as? [String: Any] else { return }
            if let req = makeRequirement(r, in: slug, sources: document.map { [$0] } ?? [], decisions: [], provenance: provenance) {
                results.insert(FeatureResult(title: "Created \(req.id)", text: req.title, pending: false, feature: slug), at: 0)
            }
        case .decision:
            let prompt = base + "\nTask: write the decision the selected text states or implies (context, alternatives, decision, reason, consequences)."
            guard let result = await run("create-dec:" + slug, as: .createDecision, for: .feature(slug), prompt: prompt, schema: Self.object(["decision": Self.decisionSchema])),
                  let d = (result.structured as? [String: Any])?["decision"] as? [String: Any] else { return }
            if let decision = makeDecision(d, in: slug, status: "proposed", sources: document.map { [$0] } ?? [], provenance: provenance) {
                results.insert(FeatureResult(title: "Created \(decision.id)", text: decision.title, pending: false, feature: slug), at: 0)
            }
        case .question:
            let prompt = base + "\nTask: phrase the open question the selected text raises, with 0–4 options."
            let schema = Self.object(["question": Self.object(["text": Self.string, "why": Self.string,
                                                               "q_type": ["type": "string", "enum": FeatureVocabulary.questionTypes],
                                                               "options": Self.array(Self.optionSchema)])])
            guard let result = await run("create-q:" + slug, as: .createQuestion, for: .feature(slug), prompt: prompt, schema: schema),
                  let q = (result.structured as? [String: Any])?["question"] as? [String: Any] else { return }
            let text = q["text"] as? String ?? ""
            let body = "## Question\n\n\(text)\n\n## Why it matters\n\n\(q["why"] as? String ?? "")\n\n> \(selection.prefix(600))\n"
            if let question = store.create(.question, in: slug, FeatureObjectDraft(
                title: String(text.prefix(140)),
                fields: [("q_type", .string(q["q_type"] as? String ?? "clarification")),
                         ("priority", .string("normal")), ("blocking", .list([])),
                         ("refs", .list(document.map { [.string($0)] } ?? [])),
                         ("options", options(q["options"] as? [[String: Any]] ?? []))],
                body: body, provenance: provenance)) {
                results.insert(FeatureResult(title: "Created \(question.id)", text: question.title, pending: false, feature: slug), at: 0)
            }
        default: break
        }
    }

    static func mermaidBlock(_ text: String) -> String? {
        guard let start = text.range(of: "```mermaid") else { return nil }
        let rest = text[start.upperBound...]
        guard let end = rest.range(of: "```") else { return nil }
        return rest[..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Save a generated diagram into the feature (diagrams/<name>.md) and return its file.
    func saveDiagram(_ mermaid: String, title: String, in slug: String) -> URL? {
        guard let feature = store.feature(slug) else { return nil }
        let name = featureSlug(title).isEmpty ? "diagram" : featureSlug(title)
        var url = feature.folder.appendingPathComponent("diagrams/\(name).md")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = feature.folder.appendingPathComponent("diagrams/\(name)-\(n).md"); n += 1 }
        let text = "# \(title)\n\n```mermaid\n\(mermaid)\n```\n"
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try AtomicFile.write(text, to: url)
            return url
        } catch {
            AppLog.store.error("A feature diagram could not be saved: error \((error as NSError).code)")
            return nil
        }
    }
}
