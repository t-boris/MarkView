import Foundation

extension FeatureAssistant {
    // MARK: - Discussion (free-form chat, with decision detection — spec §16, §32)

    /// A message of the person in the feature's discussion (BUG-153). The facilitator replies, and what the message tells
    /// MarkView to change is carried out: a change of the feature is recorded as the person's accepted decision, written into the
    /// requirements and the overview and drawn into the preview; a change of the preview alone redraws it. The discussion log says
    /// what was done. The next message waits until this one is carried out, so changes apply in the order they were asked.
    func chat(_ slug: String, message: String) async {
        preparing.insert("chat:" + slug)
        defer { preparing.remove("chat:" + slug) }
        guard let feature = store.feature(slug) else { return }
        let person = store.defaultOwner.isEmpty ? "User" : store.defaultOwner
        store.appendDiscussion(slug, speaker: person, text: message)
        var item = FeatureResult(title: "Discussion", text: "", pending: true, feature: slug)
        results.insert(item, at: 0)
        let prompt = await context(feature, query: message) + Self.previewState(feature) + """

        ## New message from \(person)
        \(message)

        Task: reply as the facilitator (Markdown, concise; ask back when something is unclear). You cannot write files; \
        MarkView carries out what you return:
        - `changes`: what this message tells you to change in the feature itself (how it behaves or what a user sees), each \
        written as the person's decision. MarkView records each as an accepted decision, writes it into the requirements and \
        the overview, and redraws the HTML preview. Empty when the message asks something, weighs options, or concerns only \
        the preview.
        - `preview_request`: when the message asks to fix or change only the HTML preview (it is blank or broken, or misses a \
        screen or state the specification already names) without changing the feature: what to change in it. Empty otherwise.
        - `has_decision` and `decision`: a decision the conversation reached that the person has not given as an instruction, \
        offered to them to confirm. False when `changes` holds it.
        In `reply`, say what will change. Never say that you changed, saved or verified a file, and never ask for permission \
        to write: MarkView does the writing and reports it in the discussion.
        """
        let schema = Self.object(["reply": Self.string, "changes": Self.array(Self.decisionSchema), "preview_request": Self.string,
                                  "has_decision": ["type": "boolean"], "decision": Self.decisionSchema])
        let result = await run("chat:" + slug, as: .featureChat, for: .feature(slug), prompt: prompt, schema: schema)
        let object = result?.structured as? [String: Any] ?? [:]
        item.text = object["reply"] as? String ?? (error ?? "No answer")
        item.pending = false
        if object["has_decision"] as? Bool == true, let d = object["decision"] as? [String: Any] {
            item.decision = DecisionCandidate(title: d["title"] as? String ?? "", context: d["context"] as? String ?? "",
                                              alternatives: d["alternatives"] as? [String] ?? [],
                                              decision: d["decision"] as? String ?? "", reason: d["reason"] as? String ?? "")
        }
        let resultID = item.id
        updateResult(resultID) { $0 = item }
        store.appendDiscussion(slug, speaker: "AI", text: item.text)
        guard result != nil else { return }
        let recorded = (object["changes"] as? [[String: Any]] ?? []).compactMap { change in
            makeDecision(change, in: slug, status: "accepted", sources: ["discussion"], provenance: "Stated by \(person) in the discussion")
        }.map(\.id)
        if !recorded.isEmpty {
            store.appendDiscussion(slug, speaker: "AI recorded the decision",
                                   text: "\(recorded.joined(separator: ", ")) recorded from \(person)'s message.")
        }
        let previewRequest = (object["preview_request"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        await carryOut(slug, decisions: recorded, previewRequest: previewRequest)
    }

    /// The HTML preview as the facilitator should know it: whether there is one and whether it works, so that "the preview is
    /// empty" is understood as a request to repair it.
    private static func previewState(_ feature: Feature) -> String {
        guard FeaturePreview.changesUI(feature.front) == true, feature.front.string("intake") != FeaturePreview.uiStudioIntake else { return "" }
        let check = FeaturePreview.check(overview: feature.overviewBody, folder: feature.folder)
        let state = check.problem ?? "it opens (\(FeaturePreview.link(in: feature.overviewBody) ?? FeaturePreview.entryLink))"
        return "## HTML preview\n\nThe feature changes the UI and has an HTML preview that MarkView draws: \(state)\n\n"
    }

    /// Carries out decisions settled in the discussion and a request for the preview (BUG-153): the decisions are written into the
    /// requirements and the overview (an apply that changes the UI redraws the preview itself); the preview is redrawn, with the
    /// discussion and the request, when the request asks for it or when decisions of a UI feature did not reach it. Every
    /// outcome is written into the discussion.
    func carryOut(_ slug: String, decisions: [String], previewRequest: String) async {
        var previewHandled = false
        if !decisions.isEmpty { previewHandled = await writeIntoSpecification(slug, decisions: decisions) }
        guard !previewHandled, let feature = store.feature(slug) else { return }
        guard !previewRequest.isEmpty || (!decisions.isEmpty && Self.drawsOwnPreview(feature)) else { return }
        if let problem = await generatePreview(slug, instruction: previewRequest) {
            store.appendDiscussion(slug, speaker: "AI updated the preview", text: "The HTML preview was not updated: \(problem)")
        } else {
            store.appendDiscussion(slug, speaker: "AI updated the preview", text: "The HTML preview was updated.")
        }
    }

    /// Applies the recorded decisions and says in the discussion how that went. True when the apply handled the preview.
    private func writeIntoSpecification(_ slug: String, decisions: [String]) async -> Bool {
        let applied = await applyDecisions(slug)
        let ids = decisions.joined(separator: ", ")
        if applied.failed {
            store.appendDiscussion(slug, speaker: "AI updated the requirements",
                                   text: "\(ids) is recorded, but it was not written into the requirements: "
                                       + "\(error ?? "the assistant did not answer."). It is written with the next review or resolution.")
        } else if applied.written.isEmpty, store.feature(slug)?.list(.decision).contains(where: { decisions.contains($0.id) && !$0.front.string("applied").isEmpty }) == true {
            store.appendDiscussion(slug, speaker: "AI updated the requirements", text: "\(ids) needed no change of the requirements or the overview.")
        }
        return applied.previewHandled
    }

    /// A UI feature whose preview MarkView draws (not one the author linked elsewhere, nor one from the UI Studio).
    private static func drawsOwnPreview(_ feature: Feature) -> Bool {
        let ownPreview = FeaturePreview.link(in: feature.overviewBody).map { $0 == FeaturePreview.entryLink } ?? true
        let uiFeature = FeaturePreview.changesUI(feature.front) == true && feature.front.string("intake") != FeaturePreview.uiStudioIntake
        return uiFeature && ownPreview
    }

    /// "Create Decision" on a detected decision: it is recorded and carried out like a decision the person stated.
    func saveDecision(_ candidate: DecisionCandidate, in slug: String, from resultID: UUID) {
        let d: [String: Any] = ["title": candidate.title, "context": candidate.context, "alternatives": candidate.alternatives,
                                "decision": candidate.decision, "reason": candidate.reason, "consequences": ""]
        if let decision = makeDecision(d, in: slug, status: "accepted", sources: ["discussion"], provenance: "Generated from discussion") {
            updateResult(resultID) { $0.decision = nil; $0.text += "\n\n→ Saved as \(decision.id)." }
            // Under the discussion's own key: the next message waits until this decision is carried out.
            start("chat:" + slug) { assistant in
                await assistant.whilePreparing("chat:" + slug) { await assistant.carryOut(slug, decisions: [decision.id], previewRequest: "") }
            }
        }
    }

    func dismissResult(_ id: UUID) { results.removeAll { $0.id == id } }

    /// "Continue Discussion": keep talking, drop the decision proposal.
    func dismissDecision(_ id: UUID) { updateResult(id) { $0.decision = nil } }
}
