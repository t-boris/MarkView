import Foundation

extension FeatureAssistant {
    // MARK: - Context (spec §31)

    /// The feature as the AI needs it for an operation on `focus`: overview, the user's own words,
    /// understanding, the focused objects in full with their linked objects, a digest of the rest
    /// (answered questions with their answers), accepted facts, the discussion, and related
    /// project documentation.
    func context(_ feature: Feature, focus: [String] = [], query: String = "", budget: Int = 45_000,
                 discussion: Bool = true) async -> String {
        var out = "# Feature: \(feature.title) (\(feature.slug)) — status \(feature.status)\n\n"
        out += feature.overviewBody.prefix(6_000) + "\n\n"
        out += Self.originalRequestSection(feature)
        out += Self.documentsSection(feature)
        out += "## Understanding\n" + feature.understanding.map { "- \($0.dimension): \($0.state)" }.joined(separator: "\n") + "\n\n"
        // Focus objects and one hop around them, in full.
        let full = Self.neighbourhood(of: focus, in: feature)
        out += Self.focusSection(full, in: feature)
        out += Self.digest(feature, excluding: Set(full))
        out += Self.acceptedFactsSection(feature)
        // The conversation so far (answers and chat): the AI's memory between stateless calls.
        if discussion {
            let transcript = store.discussion(feature.slug, limit: 6_000)
            if !transcript.isEmpty { out += "## Discussion so far\n\(transcript)\n\n" }
        }
        // Related project documentation (search index).
        let related = await relatedDocuments(query.isEmpty ? feature.title : query)
        if !related.isEmpty { out += "## Related project documentation\n" + related + "\n" }
        return String(out.prefix(budget))
    }

    /// What the user wrote, verbatim: later calls work from the request, not from its paraphrase.
    private static func originalRequestSection(_ feature: Feature) -> String {
        let original = feature.list(.source).filter { ["intake", "voice"].contains($0.front.string("origin")) }
        guard !original.isEmpty else { return "" }
        var out = "## Original request (the user's own words)\n\n"
        var left = 10_000
        for source in original where left > 0 {
            let text = String(source.section("Content").prefix(left))
            guard !text.isEmpty else { continue }
            left -= text.count
            out += "### \(source.id) \(source.title)\n\n\(text)\n\n"
        }
        return out
    }

    /// A feature's own documents (hand-written specs: requirements.md, design.md, …).
    private static func documentsSection(_ feature: Feature) -> String {
        var out = ""
        var documentBudget = 20_000
        for document in feature.documents where documentBudget > 0 {
            guard let text = try? String(contentsOf: document, encoding: .utf8) else { continue }
            let part = String(text.prefix(min(12_000, documentBudget)))
            documentBudget -= part.count
            out += "## Document \(document.lastPathComponent)\n\n\(part)\n\n"
        }
        return out
    }

    /// The ids of `focus` and of the objects one link away from them.
    private static func neighbourhood(of focus: [String], in feature: Feature) -> [String] {
        focus.flatMap { id in [id] + feature.outgoing(id).map(\.to.id) + feature.incoming(id).map(\.from.id) }
    }

    private static func focusSection(_ ids: [String], in feature: Feature) -> String {
        var seen = Set<String>()
        let objects = ids.compactMap { id in seen.insert(id).inserted ? feature.object(id) : nil }
        guard !objects.isEmpty else { return "" }
        var out = "## In focus\n\n"
        for object in objects { out += "### \(object.id)\n" + object.text().prefix(5_000) + "\n\n" }
        return out
    }

    /// One line per object that is not shown in full.
    private static func digest(_ feature: Feature, excluding shown: Set<String>) -> String {
        var out = ""
        for kind in [FeatureObjectKind.requirement, .decision, .question, .finding, .research] {
            // Merged (superseded) requirements are history, not specification.
            let rest = feature.list(kind).filter { !shown.contains($0.id) && $0.status != "superseded" }
            guard !rest.isEmpty else { continue }
            out += "## \(kind.title)\n"
            for object in rest { out += "- \(object.id) [\(object.status)] \(object.title)" + digestDetail(object, kind: kind) + "\n" }
            out += "\n"
        }
        return out
    }

    private static func digestDetail(_ object: FeatureObject, kind: FeatureObjectKind) -> String {
        switch kind {
        case .decision:
            let decision = object.section("Decision")
            return decision.isEmpty ? "" : " — \(decision.prefix(200))"
        case .requirement:
            return " — \(object.section("Statement").prefix(200))"
        case .finding:
            // A closed finding carries how it was settled: what was settled is never reported again.
            return object.settlement.isEmpty ? "" : " — \(object.settlement.prefix(300))"
        case .question:
            return questionDetail(object)
        case .research, .source:
            return ""
        }
    }

    /// An answered question carries its answer: what was settled is never asked again.
    private static func questionDetail(_ question: FeatureObject) -> String {
        let answer = question.front.string("answer")
        if question.status == "answered", !answer.isEmpty { return " — answer: \(answer.prefix(300))" }
        let recommended = question.front.string("recommended")
        if question.status == "open", !recommended.isEmpty { return " — recommended: \(recommended.prefix(120))" }
        return ""
    }

    /// Accepted facts from sources (spec §10).
    private static func acceptedFactsSection(_ feature: Feature) -> String {
        let facts = feature.list(.source).flatMap { source in
            (source.front["facts"]?.list ?? []).filter { $0["status"]?.string == "accepted" }
                .compactMap { $0["text"]?.string.map { "- \($0) (\(source.id))" } }
        }
        return facts.isEmpty ? "" : "## Accepted facts\n" + facts.joined(separator: "\n") + "\n\n"
    }

    private func relatedDocuments(_ query: String, limit: Int = 5) async -> String {
        guard let db = project?.database else { return "" }
        let terms = query.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).filter { $0.count > 3 }.prefix(6).map(String.init)
        guard !terms.isEmpty else { return "" }
        let results = await db.search(query: terms.joined(separator: " OR "))
            .filter { !$0.documentId.hasPrefix(FeatureStore.folderName + "/") }
            .prefix(limit)
        return results.map { "- \($0.documentId): " + $0.snippet.replacingOccurrences(of: ">>>", with: "").replacingOccurrences(of: "<<<", with: "") }
            .joined(separator: "\n")
    }
}
