
extension FeatureAssistant {
    /// One answer of a round: the user's choice or own words, or "let the AI decide".
    struct QuestionAnswer {
        var id: String
        var answer: String
        var delegated = false
    }

    /// The user answered one question. See `answerBatch`.
    func answer(_ slug: String, question id: String, answer: String, next: Bool = true, delegated: Bool = false) async {
        await answerBatch(slug, answers: [QuestionAnswer(id: id, answer: answer, delegated: delegated)], next: next)
    }

    /// A question of a round that is still open, with what the user said to it.
    private typealias RoundItem = (given: QuestionAnswer, question: FeatureObject)

    /// The answers of a round as the prompt lists them.
    private struct AnswerList {
        var text = ""
        /// The delegated answers the AI must still choose (no recommendation recorded).
        var toChoose: [String] = []
    }

    /// The user answered a round of questions (chose options, wrote answers, or let the AI decide
    /// some): one AI call records the answers, turns them into decisions where a real choice was made
    /// and into requirement changes, updates the understanding, and asks the next round.
    /// A delegated question with a recommended answer takes that answer; without one the AI chooses.
    /// Decisions from delegated answers are proposed (the user accepts or overrides them in Review).
    func answerBatch(_ slug: String, answers: [QuestionAnswer], next: Bool = true) async {
        let key = "answer:" + slug
        preparing.insert(key)
        defer { preparing.remove(key) }
        guard let feature = store.feature(slug) else { return }
        let items = answers.compactMap { a -> RoundItem? in
            guard let q = feature.object(a.id), q.kind == .question, q.status == "open" else { return nil }
            return (a, q)
        }
        guard !items.isEmpty else { return }
        let answeredIDs = Set(items.map(\.question.id))
        // Open questions are asked first (the intake's, or ones passed over); a new round only when
        // none is left, so the AI cannot ask again what is already open (BUG-011).
        let next = next && !feature.list(.question).contains { $0.status == "open" && !answeredIDs.contains($0.id) }
        let listed = Self.answerList(items)
        let prompt = await context(feature, focus: items.map(\.question.id)) + Self.answersTask(listed, count: items.count, next: next)
        let schema = Self.answersSchema(next: next, choosing: !listed.toChoose.isEmpty)
        guard let result = await run(key, as: .answer, for: .feature(slug), prompt: prompt, schema: schema, options: AskOptions(effort: "medium")),
              let object = result.structured as? [String: Any] else { return }
        recordAnswers(object, to: items, in: slug)
        if next { applyDiscovery(object, to: slug) } else { applyUnderstanding(object, to: slug) }
    }

    private static func answerList(_ items: [RoundItem]) -> AnswerList {
        var list = AnswerList()
        for (given, question) in items {
            let options = (question.front["options"]?.list ?? []).map { "- \($0["label"]?.string ?? ""): \($0["text"]?.string ?? "")" }
            let recommended = question.front.string("recommended")
            list.text += "### \(question.id): \(question.section("Question").isEmpty ? question.title : question.section("Question"))\n"
            if !options.isEmpty { list.text += "Options:\n" + options.joined(separator: "\n") + "\n" }
            if !given.delegated {
                list.text += "Answer: \(given.answer)\n"
            } else if recommended.isEmpty {
                list.toChoose.append(question.id)
                list.text += "Answer: the user asked you to decide this yourself — choose as an experienced product owner would (one of the options or a better one) and state it in `chosen`.\n"
            } else {
                list.text += "Answer (the user accepted your recommendation): \(recommendedAnswer(question))\n"
            }
            list.text += "\n"
        }
        return list
    }

    private static func answersTask(_ listed: AnswerList, count: Int, next: Bool) -> String {
        let toChoose = listed.toChoose
        return """

        ## The user answered \(count == 1 ? "a question" : "\(count) questions")

        \(listed.text)
        Task: turn these answers into specification, keeping the specification small. Record a decision \
        only when an answer chose between real alternatives the specification must remember: one decision \
        per real choice (it settles several questions only when they are facets of the same choice; list \
        them in `answers`); a plain clarification needs no decision. First UPDATE the existing requirements the answers refine (requirement_updates: their \
        id, the new statement and acceptance criteria); create new requirements (0–3) only for what no \
        existing requirement covers. Never create a requirement that restates or splits an existing one. \
        \(toChoose.isEmpty ? "" : "In `chosen` give your answer for \(toChoose.joined(separator: ", ")) (one or two sentences each, in the conversation language). ")\
        \(next ? "Then, with these answers taken into account: " + discoveryInstruction : "Update the understanding dimensions the answers change.")
        """
    }

    private static func answersSchema(next: Bool, choosing: Bool) -> [String: Any] {
        var properties: [String: Any] = [
            "decisions": array(extendedDecisionSchema(adding: ["answers": strings])),
            "requirements": array(requirementSchema),
            "requirement_updates": array(requirementUpdateSchema),
            "understanding": understandingSchema,
        ]
        if next {
            // The next round comes in the same answer: one AI call per round instead of two.
            properties["questions"] = array(questionSchema)
            properties["questions_left"] = ["type": "integer"]
        }
        if choosing { properties["chosen"] = array(object(["id": string, "answer": string])) }
        return object(properties)
    }

    /// What one AI answer says to a round: its decisions, requirement changes, and the answered question files.
    private func recordAnswers(_ object: [String: Any], to items: [RoundItem], in slug: String) {
        let answerText = Self.answerTexts(object, for: items)
        let decided = recordRoundDecisions(object, for: items, in: slug)
        let produced = applyRequirementChanges(object, in: slug, sources: items.map(\.question.id), decisions: decided.made)
        for decisionID in decided.made { store.update(decisionID, in: slug) { front, _ in front.set("produces", list: produced) } }
        for (given, question) in items {
            let answer = answerText[question.id] ?? given.answer
            store.update(question.id, in: slug) { front, body in
                front.set("status", "answered")
                front.set("answer", answer)
                if given.delegated { front.set("answered_by", "ai") }
                if let decisionID = decided.resolvedBy[question.id] { front.set("resolved_by", decisionID) }
                front.set("produces", list: produced)
                body += "\n## Answer\n\n\(answer)\n"
            }
            store.appendDiscussion(slug, speaker: "Answer to \(question.id)", text: "\(question.title)\n\n\(answer)")
        }
    }

    /// The answer to keep on each question: the user's words, or what the AI chose for a delegated one.
    private static func answerTexts(_ object: [String: Any], for items: [RoundItem]) -> [String: String] {
        let chosen = (object["chosen"] as? [[String: Any]] ?? []).reduce(into: [String: String]()) {
            if let id = $1["id"] as? String, let answer = $1["answer"] as? String { $0[id] = answer }
        }
        var texts: [String: String] = [:]
        for (given, question) in items {
            texts[question.id] = given.delegated
                ? "AI: " + (chosen[question.id] ?? recommendedAnswer(question))
                : given.answer
        }
        return texts
    }

    /// The decisions of a round, each covering the questions it lists (all of the round when it lists none): their ids, and
    /// which decision resolved which question.
    private func recordRoundDecisions(_ object: [String: Any], for items: [RoundItem],
                                      in slug: String) -> (made: [String], resolvedBy: [String: String]) {
        let answeredIDs = Set(items.map(\.question.id))
        let delegatedIDs = Set(items.filter(\.given.delegated).map(\.question.id))
        var resolvedBy: [String: String] = [:]
        var made: [String] = []
        for d in (object["decisions"] as? [[String: Any]] ?? []).prefix(items.count) {
            let listed = (d["answers"] as? [String] ?? []).filter { answeredIDs.contains($0) && resolvedBy[$0] == nil }
            let sources = listed.isEmpty ? items.map(\.question.id).filter { resolvedBy[$0] == nil } : listed
            guard !sources.isEmpty else { continue }
            let delegated = sources.allSatisfy(delegatedIDs.contains)
            guard let decision = makeDecision(d, in: slug, status: delegated ? "proposed" : "accepted", sources: sources,
                                              provenance: (delegated ? "Chosen by AI (" : "Generated from discussion (") + sources.joined(separator: ", ") + ")")
            else { continue }
            for id in sources { resolvedBy[id] = decision.id }
            made.append(decision.id)
        }
        return (made, resolvedBy)
    }

    /// The recommended answer of a question as text: the recommended option ("A. …"), or the
    /// recommendation itself when it names no option.
    static func recommendedAnswer(_ question: FeatureObject) -> String {
        let recommended = question.front.string("recommended")
        let options = question.front["options"]?.list ?? []
        if let option = options.first(where: { ($0["label"]?.string ?? "").caseInsensitiveCompare(recommended) == .orderedSame }) {
            return "\(option["label"]?.string ?? ""). \(option["text"]?.string ?? "")"
        }
        return recommended
    }

    /// `requirement_updates` (refinements in place) and new `requirements` (at most 3) of an AI answer,
    /// linked to the questions (`sources`) and decisions they come from. Returns the requirement ids touched.
    func applyRequirementChanges(_ object: [String: Any], in slug: String, sources: [String], decisions: [String]) -> [String] {
        var produced: [String] = []
        // Refinements of existing requirements, in place.
        for update in object["requirement_updates"] as? [[String: Any]] ?? [] {
            guard let rid = update["id"] as? String, let existing = store.feature(slug)?.object(rid), existing.kind == .requirement,
                  existing.status != "superseded" else { continue }
            let statement = update["statement"] as? String ?? ""
            let criteria = (update["acceptance_criteria"] as? [String] ?? []).map { "- [ ] \($0)" }.joined(separator: "\n")
            store.update(rid, in: slug) { front, body in
                if !statement.isEmpty || !criteria.isEmpty {
                    body = "## Statement\n\n\(statement.isEmpty ? existing.section("Statement") : statement)\n\n## Acceptance Criteria\n\n\(criteria.isEmpty ? existing.section("Acceptance Criteria") : criteria)\n"
                }
                front.set("sources", list: Array(Set(front.strings("sources") + sources)).sorted())
                if !decisions.isEmpty { front.set("decisions", list: Array(Set(front.strings("decisions") + decisions)).sorted()) }
            }
            produced.append(rid)
        }
        let origin = decisions.first ?? sources.first ?? "discussion"
        for r in (object["requirements"] as? [[String: Any]] ?? []).prefix(3) {
            if let req = makeRequirement(r, in: slug, sources: Array(Set(sources + decisions)).sorted(), decisions: decisions,
                                         provenance: "Derived from \(origin)") {
                produced.append(req.id)
            }
        }
        return produced
    }

    /// "Decide the rest and finish": the AI makes the remaining product-owner decisions itself (as
    /// proposed decisions), answers or defers the open discovery questions, and every dimension ends
    /// known or n/a — discovery is over.
    func decideRest(_ slug: String) async {
        let key = "decide:" + slug
        preparing.insert(key)
        defer { preparing.remove(key) }
        guard let feature = store.feature(slug) else { return }
        let open = feature.list(.question).filter { $0.status == "open" }
        let prompt = await context(feature) + Self.decideRestTask(feature, open: open)
        let decisionItem = Self.extendedDecisionSchema(adding: ["answers": Self.strings,
                                                        "requirements": Self.array(Self.requirementSchema),
                                                        "requirement_updates": Self.array(Self.requirementUpdateSchema)])
        let schema = Self.object(["decisions": Self.array(decisionItem), "understanding": Self.understandingSchema])
        guard let object = await structured(key, as: .decide, for: .feature(slug), prompt: prompt, schema: schema, options: AskOptions(timeout: 900)) else { return }
        let decided = recordDiscoveryDecisions(object, open: open, in: slug)
        // Open questions no decision answered are not needed any more.
        for question in open where !decided.answered.contains(question.id) { store.setStatus(question.id, in: slug, to: "deferred") }
        closeDiscovery(object, decided: decided.made, in: slug)
    }

    private static func decideRestTask(_ feature: Feature, open: [FeatureObject]) -> String {
        let openList = open.map { q -> String in
            let options = (q.front["options"]?.list ?? []).map { "  - \($0["label"]?.string ?? ""): \($0["text"]?.string ?? "")" }
            return "- \(q.id) [\(q.front.string("dimension"))] \(q.title)" + (options.isEmpty ? "" : "\n" + options.joined(separator: "\n"))
        }.joined(separator: "\n")
        return """

        ## Dimensions still open
        \(feature.openDimensions.joined(separator: ", "))

        ## Open questions
        \(openList.isEmpty ? "(none)" : openList)

        Task: the product owner asked you to stop asking questions and decide the rest yourself. Make the \
        remaining decisions an experienced product owner would make for this feature, staying inside its \
        scope — one decision per real choice, as few as needed (at most 8), each with the alternatives and \
        the reason. For each decision list the open questions it answers (`answers`: their ids), UPDATE the \
        existing requirements it refines (requirement_updates) and add new requirements (0–2) only for what \
        no requirement covers. Implementation details stay with the implementer. Finally give every \
        understanding dimension its state — known or n/a — with a short note.
        """
    }

    /// The proposed decisions that end discovery, with their requirement changes and the questions they answer.
    private func recordDiscoveryDecisions(_ object: [String: Any], open: [FeatureObject],
                                          in slug: String) -> (made: [String], answered: Set<String>) {
        let openIDs = Set(open.map(\.id))
        var answered: Set<String> = []
        var made: [String] = []
        for item in (object["decisions"] as? [[String: Any]] ?? []).prefix(8) {
            let answers = (item["answers"] as? [String] ?? []).filter { openIDs.contains($0) && !answered.contains($0) }
            guard let decision = makeDecision(item, in: slug, status: "proposed", sources: answers,
                                              provenance: "Decided by AI (discovery finished)") else { continue }
            let produced = applyRequirementChanges(item, in: slug, sources: answers, decisions: [decision.id])
            store.update(decision.id, in: slug) { front, _ in front.set("produces", list: produced) }
            for qid in answers {
                markDecidedByAI(qid, by: decision, in: slug)
                answered.insert(qid)
            }
            made.append("\(decision.id): \(decision.title)")
        }
        return (made, answered)
    }

    private func markDecidedByAI(_ questionID: String, by decision: FeatureObject, in slug: String) {
        store.update(questionID, in: slug) { front, body in
            front.set("status", "answered")
            front.set("answer", "AI: " + decision.title)
            front.set("answered_by", "ai")
            front.set("resolved_by", decision.id)
            body += "\n## Answer\n\nDecided by AI — see \(decision.id): \(decision.title)\n"
        }
    }

    private func closeDiscovery(_ object: [String: Any], decided made: [String], in slug: String) {
        applyUnderstanding(object, to: slug)
        // The user ended discovery: nothing stays open, whatever the assessment said.
        if let current = store.feature(slug), !current.openDimensions.isEmpty {
            store.setUnderstanding(slug, Dictionary(uniqueKeysWithValues: current.openDimensions.map { ($0, "known") }))
        }
        store.updateFeature(slug) { front, _ in front.set("questions_left", "0") }
        store.finishExplore(slug)
        let summary = made.isEmpty ? "No further decisions were needed." : made.map { "• " + $0 }.joined(separator: "\n")
        store.appendDiscussion(slug, speaker: "AI decided the rest", text: summary)
        results.insert(FeatureResult(title: "Discovery finished — AI decided \(made.count)",
                                     text: summary + "\n\nThese decisions are proposed: accept or change them in Review.",
                                     pending: false, feature: slug), at: 0)
    }
}
