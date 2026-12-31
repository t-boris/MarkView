import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension FeatureAssistant {
    // MARK: - Review (spec §12–14)

    /// Review the feature from all perspectives; new findings become F files.
    func review(_ slug: String, focus: String? = nil) async {
        preparing.insert("review:" + slug)
        defer { preparing.remove("review:" + slug) }
        // Reviewing the whole specification after discovery leaves Explore.
        if focus == nil, store.feature(slug)?.discoveryDone == true { store.finishExplore(slug) }
        // Decisions not yet in the requirements are written there first: the review reads one
        // consistent specification instead of reporting each requirement against its decisions.
        await applyDecisions(slug)
        guard let feature = store.feature(slug) else { return }
        let scope = focus.map { "Review only \($0) and what it depends on." } ?? "Review the whole specification."
        let prompt = await context(feature, focus: focus.map { [$0] } ?? feature.activeRequirements.map(\.id), budget: 70_000)
            + Self.reviewTask(scope)
        let findingSchema = Self.object([
            "title": Self.string, "category": ["type": "string", "enum": FeatureVocabulary.findingCategories],
            "severity": ["type": "string", "enum": FeatureVocabulary.severities],
            "perspectives": Self.strings, "quote": Self.string, "target": Self.string,
            "detail": Self.string, "interpretations": Self.strings,
        ])
        let schema = Self.object(["findings": Self.array(findingSchema)])
        guard let result = await run("review:" + slug, as: .featureReview, for: .feature(slug), prompt: prompt, schema: schema, options: AskOptions(timeout: 900)),
              let findings = (result.structured as? [String: Any])?["findings"] as? [[String: Any]] else { return }
        let created = recordFindings(findings, in: slug)
        if focus == nil { announceReview(created: created, slug: slug) }
        if let feature = store.feature(slug), ["exploring", "draft", "idea"].contains(feature.status) {
            store.moveFeature(slug, to: "review", by: .system("Review"))
        }
        if focus == nil { firePassedReviewIfClear(slug, newFindings: created) }
    }

    private static func reviewTask(_ scope: String) -> String {
        """

        Task: \(scope) Judge whether it is complete, consistent, understandable and implementation-ready. \
        Look through these perspectives internally — Product, UX, Architecture, Backend, Frontend, Security, \
        QA, Reliability, Operations, Data, Privacy, Business — but report unified findings. For each: a short \
        title, category, severity (blocker = cannot implement without resolving; high; medium; low), the \
        perspectives, the exact quote it is about and the object id or document path it is in, what is wrong, \
        and for ambiguities the possible interpretations. Check the project's other documentation for \
        contradictions and related material. Only real problems; no style remarks.

        Already settled — never report again, not even reworded or from another perspective: anything a \
        closed finding covers (resolved, risk accepted or dismissed; its settlement is given above), an \
        answered question, or a decision. Proposed decisions count as made: the team confirms them. The \
        status of requirements and decisions (draft, approved, proposed), sign-offs, and how records link \
        to each other (ids, `decisions` lists) are bookkeeping the app keeps — never a finding. Report only what blocks implementation or what the \
        product owner would decide differently from a competent implementer: details the implementer settles \
        while building — exact numbers, tolerances, limits, timeouts, test fixtures, wording, finer \
        permission or edge cases that follow from the stated rules — are not findings. Each decision adds \
        detail; do not answer it with requests for still more detail. A settled point is a problem again \
        only when the current text contradicts its settlement. Report only problems that are new. When the \
        specification is implementation-ready, return an empty list — that is the expected outcome of a \
        later review.
        """
    }

    /// Writes the findings that are new as F files and returns how many there were.
    private func recordFindings(_ findings: [[String: Any]], in slug: String) -> Int {
        // Settled findings too: a problem closed once is not opened again under the same title.
        var known = Set(store.feature(slug)?.list(.finding).map { $0.title.lowercased() } ?? [])
        var created = 0
        for f in findings {
            let title = f["title"] as? String ?? "Finding"
            guard known.insert(title.lowercased()).inserted else { continue }
            createFinding(f, title: title, in: slug)
            created += 1
        }
        return created
    }

    private func createFinding(_ f: [String: Any], title: String, in slug: String) {
        let interpretations = f["interpretations"] as? [String] ?? []
        var body = "## Finding\n\n\(f["detail"] as? String ?? "")\n"
        if let quote = f["quote"] as? String, !quote.isEmpty { body += "\n> \(quote)\n" }
        if !interpretations.isEmpty { body += "\n## Possible interpretations\n\n" + interpretations.map { "- \($0)" }.joined(separator: "\n") + "\n" }
        let target = f["target"] as? String ?? ""
        store.create(.finding, in: slug, FeatureObjectDraft(
            title: title,
            fields: [("category", .string(f["category"] as? String ?? "completeness")),
                     ("severity", .string(f["severity"] as? String ?? "medium")),
                     ("perspectives", .list((f["perspectives"] as? [String] ?? []).map { .string($0) })),
                     ("refs", .list(target.isEmpty ? [] : [.string(target)])),
                     ("quote", .string(f["quote"] as? String ?? "")),
                     ("interpretations", .list(interpretations.map { .string($0) }))],
            body: body, provenance: "Generated by AI (review)"))
    }

    private func announceReview(created: Int, slug: String) {
        results.insert(FeatureResult(title: created == 0 ? "Review: nothing new" : "Review: \(created) new finding" + (created == 1 ? "" : "s"),
                                     text: created == 0 ? "No new problems. Confirm the AI's decisions under Before Build, then go to Build."
                                         : "Resolve them below; resolutions are written into the requirements, and the next review does not raise them again.",
                                     pending: false, feature: slug), at: 0)
    }

    private func firePassedReviewIfClear(_ slug: String, newFindings: Int) {
        guard let feature = store.feature(slug),
              FeatureReviewGate.passed(newFindings: newFindings,
                                       openBlockingQuestions: feature.list(.question).filter { $0.isBlocking && !$0.isClosed }.count,
                                       openSeriousFindings: feature.list(.finding).filter { ["blocker", "high"].contains($0.front.string("severity")) && !$0.isClosed }.count,
                                       proposedDecisions: feature.list(.decision).filter { $0.status == "proposed" }.count) else { return }
        // A workflow that takes a passed review to Ready is refused for a UI feature without a working preview; say why.
        if case .rejected(let rejection)? = store.lifecycle.fire(.reviewPassed, .feature, slug, cause: UUID().uuidString),
           rejection.missing.contains(.htmlPreview) {
            store.lastError = ([rejection.message] + rejection.hints).joined(separator: " ")
        }
    }

    /// Acceptance criteria for a requirement that has none (or more of them).
    func acceptanceCriteria(_ slug: String, requirement id: String) async {
        preparing.insert("criteria:" + id)
        defer { preparing.remove("criteria:" + id) }
        guard let feature = store.feature(slug), let requirement = feature.object(id) else { return }
        let prompt = await context(feature, focus: [id]) + """

        Task: write testable acceptance criteria for \(id) (\(requirement.title)). Keep the ones it has; \
        add what is missing. Each criterion one line, observable, unambiguous.
        """
        let schema = Self.object(["criteria": Self.strings])
        guard let result = await run("criteria:" + id, as: .criteria, for: .feature(slug), prompt: prompt, schema: schema),
              let criteria = (result.structured as? [String: Any])?["criteria"] as? [String] else { return }
        let existing = Set(requirement.acceptanceCriteria.map { $0.text.lowercased() })
        let added = criteria.filter { !existing.contains($0.lowercased()) }
        guard !added.isEmpty else { return }
        store.update(id, in: slug) { _, body in
            let lines = added.map { "- [ ] \($0)" }.joined(separator: "\n")
            if body.lowercased().contains("## acceptance criteria") {
                body = body.trimmingCharacters(in: .newlines) + "\n" + lines + "\n"
            } else {
                body += "\n## Acceptance Criteria\n\n\(lines)\n"
            }
        }
    }
}
