
extension FeatureAssistant {
    // MARK: - Explore: guided discovery (spec §6–7)

    /// Ask the next round of questions (0–3 Q files with options and a recommended answer) and
    /// update the understanding notes. Nothing is asked while a question is still open or when
    /// discovery is done.
    /// Requirements and decisions the team deleted since (`removed_since_explore`, "REQ-003 Title")
    /// are named in the prompt, so what they settled is asked again where the feature still needs
    /// it; the record is cleared once a round was asked. Returns whether a round was asked.
    @discardableResult
    func exploreNext(_ slug: String) async -> Bool {
        preparing.insert("explore:" + slug)
        defer { preparing.remove("explore:" + slug) }
        guard let feature = store.feature(slug) else { return false }
        // A question is still waiting for its answer: the Explore stage shows it; a new one
        // would repeat it (BUG-011).
        guard feature.openQuestions.isEmpty else { return false }
        // Done (nothing open, the AI expects no more): nothing to ask. "Ask more questions" or a
        // dimension marked partial or unknown by hand opens discovery again.
        if feature.isUnderstood, feature.questionsLeft == 0 {
            store.updateFeature(slug) { front, _ in front.set("questions_left", "1") }
        }

        let asked = feature.list(.question).map { "- \($0.id) [\($0.status)] \($0.title)" }.joined(separator: "\n")
        let removed = feature.front.strings("removed_since_explore")
        let prompt = await context(feature) + """

        ## Questions already asked
        \(asked.isEmpty ? "(none)" : asked)

        \(removed.isEmpty ? "" : """
        ## Removed by the team
        These requirements and decisions were deleted, so what they settled is no longer specified:
        \(removed.map { "- " + $0 }.joined(separator: "\n"))
        Ask again about what they covered only where the feature still needs an answer; do not bring \
        them back by yourself.

        """)
        Task: \(Self.discoveryInstruction) Add up to 3 short suggestions (things to consider or add).
        """
        let schema = Self.object([
            "understanding": Self.understandingSchema,
            "questions": Self.array(Self.questionSchema),
            "questions_left": ["type": "integer"],
            "suggestions": Self.strings,
        ])
        guard let result = await run("explore:" + slug, as: .explore, for: .feature(slug), prompt: prompt, schema: schema, options: AskOptions(effort: "medium")),
              let object = result.structured as? [String: Any] else { return false }
        applyDiscovery(object, to: slug)
        if !removed.isEmpty { store.updateFeature(slug) { front, _ in front["removed_since_explore"] = nil } }
        if feature.status == "idea" { store.moveFeature(slug, to: "exploring", by: .system("Explore")) }
        let suggestions = object["suggestions"] as? [String] ?? []
        if !suggestions.isEmpty {
            results.insert(FeatureResult(title: "Suggestions", text: suggestions.map { "• " + $0 }.joined(separator: "\n"),
                                         pending: false, feature: slug), at: 0)
        }
        return true
    }

    /// After requirements or decisions were deleted: a question round about what they settled.
    /// While a question is open no round is asked (BUG-011); the next one covers the removals.
    func reexplore(_ slug: String) async {
        guard let feature = store.feature(slug) else { return }
        guard feature.openQuestions.isEmpty else {
            results.insert(FeatureResult(title: "Answer the open question first",
                                         text: "The next question round also covers what was removed.",
                                         pending: false, feature: slug), at: 0)
            return
        }
        if feature.questionsLeft == 0 { store.updateFeature(slug) { front, _ in front.set("questions_left", "1") } }
        await exploreNext(slug)
    }

    /// A question as discovery and the intake ask it: the text, why it matters, the dimension it
    /// clarifies, 2–4 options, and the answer the AI recommends (an option's label, or the answer
    /// itself for an open-ended question) with its reason.
    static let questionSchema: [String: Any] = [
        "type": "object",
        "properties": ["text": ["type": "string"], "why": ["type": "string"],
                       "dimension": ["type": "string", "enum": FeatureVocabulary.understanding],
                       "q_type": ["type": "string", "enum": FeatureVocabulary.questionTypes],
                       "blocking": ["type": "boolean"], "options": ["type": "array", "items": optionSchema],
                       "recommended": ["type": "string"], "recommended_why": ["type": "string"]],
        "required": ["text", "why", "dimension", "q_type", "blocking", "options", "recommended", "recommended_why"],
    ]

    /// How many questions one round may ask.
    static let questionsPerRound = 3

    static let discoveryInstruction = """
    Decide what still has to be asked. First establish what is already settled: by the original request \
    (the user's own words), the recorded answers and decisions, the requirements, and the project itself — \
    read its documents and code for existing behaviour, conventions and similar features. Nothing settled is \
    asked again, and what the project already does is stated as a fact, never asked. A question is worth \
    asking only when the product owner's answer changes the specification and cannot be found out otherwise. \
    Implementation details (formats, schemas, file layouts, naming, internal APIs) and the edge cases the \
    review covers are never asked; the implementer decides them. Ask the fewest questions needed — at most \
    \(questionsPerRound) in this round, independent of each other, the most important first; an empty list \
    when the specification can be written now. Each question: 2–4 concrete options (labelled A, B, C…) with \
    short pros and cons, unless it is open-ended (then no options); `recommended`: the option you would \
    choose for this feature and project (its label, or the answer itself when open-ended) and \
    `recommended_why` in one line; `blocking` true when requirements cannot be written without the answer; \
    `dimension`: the understanding dimension it clarifies most. `questions_left`: your honest estimate of \
    how many questions are still needed in all, including the ones asked now (0 when none). \
    Scope: stay inside the feature's idea and scope as written in its overview. Never grow the feature — \
    a question whose answer would add capabilities beyond the idea is out of scope. \
    `understanding`: rate every dimension (known / partial / unknown / n/a) with a short note of what is \
    known or missing, as a summary for the user; a partial or unknown dimension is not by itself a reason \
    to ask — many do not apply to a small feature.
    """

    /// States and notes of the understanding dimensions from an answer. `replacingNotes`: the notes are written as the answer
    /// gives them (the intake of a new feature) instead of being merged into the recorded ones.
    func applyUnderstanding(_ object: [String: Any], to slug: String, replacingNotes: Bool = false) {
        let items = object["understanding"] as? [[String: Any]] ?? []
        let states = items.reduce(into: [String: String]()) {
            if let d = $1["dimension"] as? String, let s = $1["state"] as? String { $0[d] = s }
        }
        store.setUnderstanding(slug, states)
        let notes = items.compactMap { item -> (String, YAMLValue)? in
            guard let d = item["dimension"] as? String, let n = item["note"] as? String, !n.isEmpty else { return nil }
            return (d, .string(n))
        }
        if !notes.isEmpty {
            store.updateFeature(slug) { front, _ in
                if replacingNotes {
                    front["understanding_notes"] = .map(notes)
                } else {
                    Self.mergeUnderstandingNotes(notes, into: &front)
                }
            }
        }
    }

    private static func mergeUnderstandingNotes(_ notes: [(String, YAMLValue)], into front: inout FrontMatter) {
        var current = front["understanding_notes"]?.entries ?? []
        for (dimension, note) in notes {
            if let i = current.firstIndex(where: { $0.key == dimension }) {
                current[i].value = note
            } else {
                current.append((dimension, note))
            }
        }
        front["understanding_notes"] = .map(current)
    }

    /// Understanding, the next round of questions and the estimate of questions left, from a
    /// discovery answer. Returns the questions created.
    @discardableResult
    func applyDiscovery(_ object: [String: Any], to slug: String) -> [FeatureObject] {
        applyUnderstanding(object, to: slug)
        let asked = (object["questions"] as? [[String: Any]] ?? []).prefix(Self.questionsPerRound)
            .compactMap { makeQuestion($0, in: slug, provenance: "Generated by AI (guided discovery)") }
        // The estimate never says "none" while questions were just asked.
        let left = max(object["questions_left"] as? Int ?? 0, asked.count)
        store.updateFeature(slug) { front, _ in front.set("questions_left", String(max(0, left))) }
        return asked
    }

    /// A question file from an AI question. Nothing is created for an empty text or one already
    /// asked (same wording) — the AI cannot repeat a question by accident.
    @discardableResult
    func makeQuestion(_ q: [String: Any], in slug: String, provenance: String) -> FeatureObject? {
        let text = (q["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = String(text.prefix(140))
        guard !text.isEmpty, let feature = store.feature(slug),
              !feature.list(.question).contains(where: { $0.title.lowercased() == title.lowercased() }) else { return nil }
        let optionList = q["options"] as? [[String: Any]] ?? []
        let recommended = (q["recommended"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let recommendedWhy = (q["recommended_why"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var body = "## Question\n\n\(text)\n\n## Why it matters\n\n\(q["why"] as? String ?? "")\n"
        if !optionList.isEmpty {
            body += "\n## Options\n\n" + optionList.map { "- **\($0["label"] as? String ?? "")**: \($0["text"] as? String ?? "")" }.joined(separator: "\n") + "\n"
        }
        if !recommended.isEmpty {
            body += "\n## Recommended\n\n\(recommended)" + (recommendedWhy.isEmpty ? "" : " — \(recommendedWhy)") + "\n"
        }
        var fields: [(String, YAMLValue)] = [
            ("q_type", .string(q["q_type"] as? String ?? "clarification")),
            ("priority", .string(q["blocking"] as? Bool == true ? "blocking" : "normal")),
            ("origin", .string("explore")), ("dimension", .string(q["dimension"] as? String ?? "")),
            ("blocking", .list([])), ("options", options(optionList)),
        ]
        if !recommended.isEmpty {
            fields.append(("recommended", .string(recommended)))
            fields.append(("recommended_why", .string(recommendedWhy)))
        }
        return store.create(.question, in: slug, FeatureObjectDraft(title: title, fields: fields, body: body, provenance: provenance))
    }

    func skip(_ slug: String, question id: String) async {
        store.setStatus(id, in: slug, to: "deferred")
        await exploreNext(slug)
    }

    /// "Suggest another approach": more options for a question.
    func moreOptions(_ slug: String, question id: String) async {
        preparing.insert("options:" + id)
        defer { preparing.remove("options:" + id) }
        guard let feature = store.feature(slug), let question = feature.object(id) else { return }
        let existing = (question.front["options"]?.list ?? []).map { "\($0["label"]?.string ?? ""): \($0["text"]?.string ?? "")" }
        let prompt = await context(feature, focus: [id]) + """

        Question \(id): \(question.title)
        Options so far:
        \(existing.joined(separator: "\n"))

        Task: propose 1–3 further, genuinely different approaches, labelled after the existing ones.
        """
        let schema = Self.object(["options": Self.array(Self.optionSchema)])
        guard let result = await run("options:" + id, as: .options, for: .feature(slug), prompt: prompt, schema: schema),
              let list = (result.structured as? [String: Any])?["options"] as? [[String: Any]] else { return }
        store.update(id, in: slug) { front, _ in
            front["options"] = .list((front["options"]?.list ?? []) + options(list).list)
        }
    }

    /// "Show pros/cons": fill in pros and cons of every option.
    func prosAndCons(_ slug: String, question id: String) async {
        preparing.insert("pros:" + id)
        defer { preparing.remove("pros:" + id) }
        guard let feature = store.feature(slug), let question = feature.object(id) else { return }
        let existing = (question.front["options"]?.list ?? []).map { "\($0["label"]?.string ?? ""): \($0["text"]?.string ?? "")" }
        let prompt = await context(feature, focus: [id]) + """

        Question \(id): \(question.title)
        Options:
        \(existing.joined(separator: "\n"))

        Task: for every option give 2–4 concrete pros and cons for this feature and project.
        """
        let schema = Self.object(["options": Self.array(Self.optionSchema)])
        guard let result = await run("pros:" + id, as: .pros, for: .feature(slug), prompt: prompt, schema: schema),
              let list = (result.structured as? [String: Any])?["options"] as? [[String: Any]] else { return }
        store.update(id, in: slug) { front, _ in
            var current = front["options"]?.list ?? []
            for option in list {
                guard let label = option["label"] as? String,
                      let index = current.firstIndex(where: { $0["label"]?.string == label }) else { continue }
                var entries = current[index].entries.filter { $0.key != "pros" && $0.key != "cons" }
                entries.append(("pros", .list((option["pros"] as? [String] ?? []).map { .string($0) })))
                entries.append(("cons", .list((option["cons"] as? [String] ?? []).map { .string($0) })))
                current[index] = .map(entries)
            }
            front["options"] = .list(current)
        }
    }
}
