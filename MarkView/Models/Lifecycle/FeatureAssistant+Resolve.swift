import Foundation

extension FeatureAssistant {
    // MARK: - Resolve (spec §17)

    /// Resolution options for a finding (conflict, ambiguity…), kept on the finding.
    func resolutionOptions(_ slug: String, finding id: String) async {
        preparing.insert("resolveopts:" + id)
        defer { preparing.remove("resolveopts:" + id) }
        guard let feature = store.feature(slug), let finding = feature.object(id) else { return }
        let prompt = await context(feature, focus: [id]) + """

        Task: \(id) (\(finding.title)) must be resolved. Phrase the decision the team has to make as one \
        question, and give 2–4 concrete ways to resolve it (short button labels plus what each means and its \
        consequence for the requirements).
        """
        let optionSchema = Self.object(["label": Self.string, "text": Self.string, "consequence": Self.string])
        let schema = Self.object(["question": Self.string, "options": Self.array(optionSchema)])
        guard let result = await run("resolveopts:" + id, as: .resolveopts, for: .feature(slug), prompt: prompt, schema: schema),
              let object = result.structured as? [String: Any] else { return }
        let list = object["options"] as? [[String: Any]] ?? []
        store.update(id, in: slug) { front, _ in
            front.set("status", "discussing")
            front.set("resolution_question", object["question"] as? String ?? "")
            front["options"] = .list(list.map { o in
                .map([("label", .string(o["label"] as? String ?? "")), ("text", .string(o["text"] as? String ?? "")),
                      ("consequence", .string(o["consequence"] as? String ?? ""))])
            })
        }
    }

    /// Resolve a finding with one of its options (or the user's own text): an accepted decision
    /// linked to the finding and the requirements it is about. `delegated`: "Decide for me" — the AI
    /// chooses the resolution itself and the decision is recorded as proposed.
    func resolve(_ slug: String, finding id: String, with choice: String, delegated: Bool = false) async {
        preparing.insert("resolve:" + id)
        defer { preparing.remove("resolve:" + id) }
        guard let feature = store.feature(slug), let finding = feature.object(id) else { return }
        let options = (finding.front["options"]?.list ?? []).compactMap { $0["text"]?.string }
        let task = delegated ? """
        \(id): \(finding.title)
        \(finding.front.string("resolution_question"))
        \(options.isEmpty ? "" : "Ways proposed so far: " + options.joined(separator: " | "))

        Task: the team asked you to decide this yourself. Choose the best resolution for this feature as \
        an experienced product owner would — one of the proposed ways or a better one — and state it in \
        `chosen` (one or two sentences). \(Self.findingDecisionRule)
        """ : """
        \(id): \(finding.title)
        The team chose: \(choice)
        Other options were: \(options.filter { $0 != choice }.joined(separator: " | "))

        Task: record this as a decision (context, alternatives, decision, reason, consequences).
        """
        var properties: [String: Any] = ["decision": Self.decisionSchema]
        if delegated {
            properties["chosen"] = Self.string
            properties["needs_decision"] = ["type": "boolean"]
        }
        guard let object = await structured("resolve:" + id, as: .resolve, for: .feature(slug), prompt: context(feature, focus: [id]) + "\n" + task,
                                            schema: Self.object(properties)) else { return }
        let decision = delegated && object["needs_decision"] as? Bool == false ? nil : object["decision"] as? [String: Any]
        closeFinding(finding, in: slug, decision: decision, choice: delegated ? "AI: " + (object["chosen"] as? String ?? "") : choice,
                     delegated: delegated)
        await applyDecisions(slug)
    }

    /// When an AI resolution of a finding is worth a decision file, and when the finding is
    /// simply closed with its resolution text.
    private static let findingDecisionRule = """
    Record it as a decision (context, alternatives, decision, reason, consequences; needs_decision true) only \
    when the resolution is a product choice the specification must remember. A finding settled by an \
    implementation detail the implementer decides anyway, a wording fix, or something an existing \
    requirement or decision already covers is closed with its resolution text alone (needs_decision false). \
    Settle the finding with the least new detail that resolves it: no new rules, numbers or cases beyond \
    what it asks; what the implementer decides while building stays with the implementer.
    """

    /// "Decide all for me": the AI resolves every open finding itself, a few per call; the decisions
    /// are proposed. `decideProgress` tells the view how far it got.
    func decideAllFindings(_ slug: String) async {
        let key = "decideall:" + slug
        preparing.insert(key)
        defer { preparing.remove(key); decideProgress[slug] = nil }
        guard let feature = store.feature(slug) else { return }
        let open = feature.list(.finding).filter { !$0.isClosed }
        var done = 0
        decideProgress[slug] = (0, open.count)
        for start in stride(from: 0, to: open.count, by: 8) {
            guard let current = store.feature(slug) else { return }
            // Findings closed meanwhile (by hand or another action) are skipped.
            let chunk = open[start..<min(start + 8, open.count)].compactMap { current.object($0.id) }.filter { !$0.isClosed }
            guard !chunk.isEmpty else { continue }
            guard await decideFindings(chunk, of: current, key: key) else { return }
            done += chunk.count
            decideProgress[slug] = (min(done, open.count), open.count)
        }
        await applyDecisions(slug)
        results.insert(FeatureResult(title: "AI resolved \(done) findings",
                                     text: "Their decisions are proposed and already written into the requirements: accept or reject them under Before Build.",
                                     pending: false, feature: slug), at: 0)
    }

    /// One call that resolves a few findings and closes them. False when the call failed.
    private func decideFindings(_ chunk: [FeatureObject], of feature: Feature, key: String) async -> Bool {
        let list = chunk.map { Self.findingToResolve($0) }.joined(separator: "\n\n")
        let prompt = await context(feature, focus: chunk.map(\.id)) + """

        ## Findings to resolve
        \(list)

        Task: the team asked you to resolve these findings yourself. For each one choose the best \
        resolution for this feature as an experienced product owner would — a proposed way or a better \
        one, consistent with the other resolutions — and state it in `chosen` (one or two sentences). \
        \(Self.findingDecisionRule) One entry per finding, with its id.
        """
        let item = Self.object(["id": Self.string, "chosen": Self.string, "needs_decision": ["type": "boolean"],
                                "decision": Self.decisionSchema])
        guard let object = await structured(key, as: .decideall, for: .feature(feature.slug), prompt: prompt, schema: Self.object(["resolutions": Self.array(item)]),
                                            options: AskOptions(timeout: 900)) else { return false }
        for entry in object["resolutions"] as? [[String: Any]] ?? [] {
            guard let fid = entry["id"] as? String, let finding = chunk.first(where: { $0.id == fid }) else { continue }
            let decision = entry["needs_decision"] as? Bool == false ? nil : entry["decision"] as? [String: Any]
            closeFinding(finding, in: feature.slug, decision: decision, choice: "AI: " + (entry["chosen"] as? String ?? ""), delegated: true)
        }
        return true
    }

    private static func findingToResolve(_ f: FeatureObject) -> String {
        let options = (f.front["options"]?.list ?? []).compactMap { $0["text"]?.string }
        return "### \(f.id) [\(f.front.string("severity"))] \(f.title)\n\(f.section("Finding").prefix(1_200))"
            + (f.front.string("resolution_question").isEmpty ? "" : "\nQuestion: " + f.front.string("resolution_question"))
            + (options.isEmpty ? "" : "\nWays proposed: " + options.joined(separator: " | "))
    }

    /// A finding resolved: closed with its resolution and, when the resolution is a product choice
    /// (`d` given), the decision that records it, linked to the finding's requirements.
    private func closeFinding(_ finding: FeatureObject, in slug: String, decision d: [String: Any]?, choice: String, delegated: Bool) {
        let id = finding.id
        let decision = d.flatMap {
            makeDecision($0, in: slug, status: delegated ? "proposed" : "accepted", sources: [id],
                         provenance: delegated ? "Chosen by AI (\(id))" : "Resolved \(id)")
        }
        if d != nil, decision == nil { return }
        store.update(id, in: slug) { front, body in
            front.set("status", "resolved")
            if let decision { front.set("resolved_by", decision.id) }
            if delegated { front.set("answered_by", "ai") }
            body += "\n## Resolution\n\n\(choice)" + (decision.map { " — see \($0.id)." } ?? "") + "\n"
        }
        guard let decision else { return }
        for target in finding.front.strings("refs") where FeatureObjectKind.of(id: target) == .requirement {
            store.update(target, in: slug) { front, _ in
                front.set("decisions", list: Array(Set(front.strings("decisions") + [decision.id])).sorted())
            }
        }
    }
}
