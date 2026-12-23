import Foundation

/// A feature: its folder, overview and objects.
struct Feature: Identifiable, Sendable {
    var id: String { slug }
    let slug: String
    let folder: URL
    var front: FrontMatter
    var overviewBody: String
    var objects: [FeatureObjectKind: [FeatureObject]] = [:]
    var planFront = FrontMatter()
    var planBody = ""
    /// The feature has an overview.md (made by the app). Features written by hand before — a
    /// folder of requirements.md, design.md, … — are listed and read as they are.
    var isStructured = true
    /// Markdown documents in the feature folder itself (besides overview, plan and discussion).
    var documents: [URL] = []
    /// Title found in the documents (first heading) when the overview has none.
    var documentTitle: String?
    /// GitHub issues the feature refers to (front matter `issue`, links and "issue #n" in its documents, and the issues and epic of its plan).
    var issueNumbers: [Int] = []
    /// Latest modification time of the overview and the documents (the Issues list's date fallback).
    var modified: Date?

    var overviewURL: URL { folder.appendingPathComponent("overview.md") }
    var planURL: URL { folder.appendingPathComponent("implementation/plan.md") }
    var discussionURL: URL { folder.appendingPathComponent("discussion.md") }

    var title: String {
        if !front.string("title").isEmpty { return front.string("title") }
        if let documentTitle { return documentTitle }
        return slug.replacingOccurrences(of: "-", with: " ").capitalized
    }
    var status: String { front.string("status").isEmpty ? (isStructured ? "idea" : "draft") : front.string("status") }

    func list(_ kind: FeatureObjectKind) -> [FeatureObject] { objects[kind] ?? [] }

    var allObjects: [FeatureObject] { FeatureObjectKind.allCases.flatMap { list($0) } }

    func object(_ id: String) -> FeatureObject? { allObjects.first { $0.id == id } }

    /// Understanding dimension → known | partial | unknown | n/a.
    /// Every requirement of the feature is approved (or further) and there is at least one: for a workflow without the specification
    /// stages this is what tells that Explore is over (`IssueLifecycleDefinition.isPastExplore`, which the store asks).
    var requirementsApproved: Bool {
        let active = activeRequirements
        return !active.isEmpty && active.allSatisfy { $0.status != "draft" }
    }
    /// Discovery is over, or the questions asked are all answered or deferred.
    var discoveryDone: Bool {
        isUnderstood || (!list(.question).isEmpty && openQuestions.isEmpty)
    }

    /// Questions waiting for an answer: what blocks the specification first, then in order.
    var openQuestions: [FeatureObject] {
        let open = list(.question).filter { $0.status == "open" }
        return open.filter(\.isBlocking) + open.filter { !$0.isBlocking }
    }

    var understanding: [(dimension: String, state: String)] {
        let stored = front["understanding"]?.entries ?? []
        return FeatureVocabulary.understanding.map { dimension in
            (dimension, stored.first { $0.key == dimension }?.value.string ?? "unknown")
        }
    }

    /// What is known, or still missing, about a dimension (the AI's note).
    func understandingNote(_ dimension: String) -> String {
        front["understanding_notes"]?[dimension]?.string ?? ""
    }

    /// The AI's estimate of questions still needed before a first ready specification.
    var questionsLeft: Int? { Int(front.string("questions_left")) }

    /// Requirements replaced in a consolidation or rejected: history that can be deleted.
    var outdatedRequirements: [FeatureObject] {
        list(.requirement).filter { $0.status == "rejected" || $0.status == "superseded" }
    }

    /// Objects that no longer carry information of their own, by cleanup category.
    func cleanupCandidates(_ category: FeatureCleanup) -> [FeatureObject] {
        switch category {
        case .requirements:
            return outdatedRequirements
        case .questions:
            return list(.question).filter(answerLivesInDecision)
        case .findings:
            let outdated = Set(outdatedRequirements.map(\.id))
            return list(.finding).filter { isSettled($0, outdated: outdated) }
        case .decisions:
            return list(.decision).filter { $0.status == "rejected" || $0.status == "superseded" }
        }
    }

    /// The answer lives on in the decision that resolved the question.
    private func answerLivesInDecision(_ question: FeatureObject) -> Bool {
        guard question.status == "answered", let decision = object(question.front.string("resolved_by")) else { return false }
        return decision.status == "accepted" || decision.status == "proposed"
    }

    /// A finding that is closed, or open about requirements that are all gone or replaced.
    private func isSettled(_ finding: FeatureObject, outdated: Set<String>) -> Bool {
        if finding.status == "resolved" || finding.status == "dismissed" { return true }
        guard finding.status == "open" || finding.status == "discussing" else { return false }
        let refs = finding.front.strings("refs").filter { FeatureObjectKind.of(id: $0) == .requirement }
        return !refs.isEmpty && refs.allSatisfy { object($0) == nil || outdated.contains($0) }
    }

    /// Requirements that count: not rejected, not merged into another (superseded).
    var activeRequirements: [FeatureObject] {
        list(.requirement).filter { $0.status != "rejected" && $0.status != "superseded" }
    }

    /// What was settled but not yet written into the requirements (BUG-023): decisions in force
    /// (accepted, or proposed by the AI), and findings resolved by their resolution text alone (no
    /// decision). A settlement that leaves the requirement text as it was makes every later review
    /// report the requirement contradicting it.
    var settlementsToApply: [FeatureObject] {
        let decisions = list(.decision).filter { ["accepted", "proposed"].contains($0.status) }
        let findings = list(.finding).filter {
            $0.status == "resolved" && $0.front.string("resolved_by").isEmpty && !$0.section("Resolution").isEmpty
        }
        return (decisions + findings).filter { $0.front.string("applied").isEmpty }
    }

    /// Discovery questions already answered or skipped.
    var discoveryAnswered: Int {
        list(.question).filter { $0.front.string("origin") == "explore" && ($0.status == "answered" || $0.status == "deferred") }.count
    }

    /// Dimensions the AI still rates unknown or partial: an assessment shown to the user, never
    /// by itself a reason to ask (the questions come from the feature's own open decisions).
    var openDimensions: [String] {
        understanding.filter { $0.state == "unknown" || $0.state == "partial" }.map(\.dimension)
    }

    /// Discovery is done: nothing is waiting for an answer and the AI expects no further question
    /// (`questions_left` 0). A feature assessed known in every dimension before this rule counts too.
    var isUnderstood: Bool {
        openQuestions.isEmpty && (questionsLeft == 0 || openDimensions.isEmpty)
    }

    var epic: Int? { planFront.string("epic").isEmpty ? nil : Int(planFront.string("epic")) }
    var planIssues: [PlannedIssue] { (planFront["issues"]?.list ?? []).map(PlannedIssue.init) }

    /// Next free id for a kind: REQ-001, REQ-002… — above every id in front matter and every
    /// file name in the folder (a copied file keeps its old id inside).
    func nextID(_ kind: FeatureObjectKind) -> String {
        var numbers = list(kind).compactMap { Int($0.id.split(separator: "-").last ?? "") }
        // A number still referenced anywhere — a link or a mention left behind by a deleted object —
        // is never given to a new one: the reference would silently mean something else (BUG-024).
        numbers += referencedNumbers(kind)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(kind.folder).path)) ?? []
        numbers += names.compactMap { name in
            guard name.hasPrefix(kind.prefix + "-") else { return nil }
            return Int(name.dropFirst(kind.prefix.count + 1).prefix { $0.isNumber })
        }
        return String(format: "%@-%03d", kind.prefix, (numbers.max() ?? 0) + 1)
    }

    /// Numbers of `kind` ids mentioned in the overview and in every object (front matter and text).
    func referencedNumbers(_ kind: FeatureObjectKind) -> [Int] {
        guard let pattern = try? NSRegularExpression(pattern: "\\b\(kind.prefix)-([0-9]+)\\b") else { return [] }
        let texts = [front.join(body: overviewBody)] + allObjects.map { $0.text() }
        return texts.flatMap { text in
            pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
                Range(match.range(at: 1), in: text).flatMap { Int(text[$0]) }
            }
        }
    }

    // MARK: Graph (spec §21–22)

    /// Objects that link to `id`, with the relation.
    func incoming(_ id: String) -> [(from: FeatureObject, relation: String)] {
        allObjects.flatMap { object in
            object.links.filter { $0.target == id }.map { (object, $0.relation) }
        }
    }

    /// What `id` links to (existing objects only), with the relation.
    func outgoing(_ id: String) -> [(to: FeatureObject, relation: String)] {
        guard let object = object(id) else { return [] }
        return object.links.compactMap { link in self.object(link.target).map { ($0, link.relation) } }
    }

    /// Planned issues that include a requirement.
    func issues(for requirement: String) -> [PlannedIssue] {
        planIssues.filter { $0.requirements.contains(requirement) }
    }

    /// Everything a change to `id` may affect (spec §27): requirements that cite it or were
    /// produced by it, then requirements depending on those, and their issues.
    func impact(of id: String) -> (requirements: [FeatureObject], issues: [PlannedIssue]) {
        var affected: [String] = []
        var queue = [id]
        while let current = queue.first {
            queue.removeFirst()
            var next: [String] = []
            for object in list(.requirement) where !affected.contains(object.id) && object.id != id {
                if object.links.contains(where: { $0.target == current }) { next.append(object.id) }
            }
            // A decision's own "produces" list.
            if let source = self.object(current) {
                next += source.front.strings("produces").filter { !affected.contains($0) && $0 != id }
            }
            let fresh = next.filter { !affected.contains($0) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            affected += fresh
            queue += fresh
        }
        let requirements = affected.compactMap { object($0) }.filter { $0.kind == .requirement }
        let issues = planIssues.filter { issue in issue.requirements.contains(where: affected.contains) || issue.decisions.contains(id) }
        return (requirements, issues)
    }

    // MARK: Readiness (spec §18) — explicit, measurable conditions only

    struct ReadinessCondition: Identifiable {
        var id: String { name }
        let name: String
        let done: Int
        let total: Int
        var ratio: Double { total == 0 ? 1 : Double(done) / Double(total) }
        var met: Bool { done == total }
    }

    var readinessConditions: [ReadinessCondition] {
        let requirements = activeRequirements
        let approved = requirements.filter { ["approved", "implemented"].contains($0.status) }
        let blocking = list(.question).filter(\.isBlocking)
        let seriousFindings = list(.finding).filter { ["blocker", "high"].contains($0.front.string("severity")) }
        let contradictions = list(.finding).filter { $0.front.string("category") == "contradiction" }
        let decisions = list(.decision).filter { $0.status != "rejected" && $0.status != "superseded" }
        let asked = list(.question)
        let covered = Set(planIssues.flatMap(\.requirements))
        var conditions = [
            // Discovery: every question asked is settled and the AI expects no further one.
            ReadinessCondition(name: "Feature understood", done: asked.filter(\.isClosed).count + (isUnderstood ? 1 : 0),
                               total: asked.count + 1),
            ReadinessCondition(name: "Requirements approved", done: approved.count, total: max(requirements.count, 1)),
            ReadinessCondition(name: "Acceptance criteria defined",
                               done: requirements.filter { !$0.acceptanceCriteria.isEmpty }.count, total: max(requirements.count, 1)),
            ReadinessCondition(name: "Blocking questions resolved", done: blocking.filter(\.isClosed).count, total: blocking.count),
            ReadinessCondition(name: "Blocker/high findings closed", done: seriousFindings.filter(\.isClosed).count, total: seriousFindings.count),
            ReadinessCondition(name: "Contradictions resolved", done: contradictions.filter(\.isClosed).count, total: contradictions.count),
            ReadinessCondition(name: "Decisions accepted", done: decisions.filter { $0.status == "accepted" }.count, total: decisions.count),
        ]
        if !planIssues.isEmpty {
            conditions.append(ReadinessCondition(name: "Implementation coverage",
                                                 done: approved.filter { covered.contains($0.id) }.count, total: approved.count))
        }
        return conditions
    }

    /// Average of the ratios of the conditions that have something to measure, 0…100. A
    /// condition with nothing to check yet (no findings, no blocking questions) is shown but not
    /// counted, so an empty feature is not "ready"; requirements always count.
    var readiness: Int {
        let conditions = readinessConditions.filter { $0.total > 0 }
        guard !conditions.isEmpty else { return 0 }
        return Int((conditions.map(\.ratio).reduce(0, +) / Double(conditions.count) * 100).rounded())
    }

    /// "Readiness 93%" and, one per line, the conditions that make it up: the tooltip of the percentage in the Issues list
    /// (readiness-in-the-issues-list REQ-001). A condition with nothing to check is left out, as the percentage leaves it out.
    var readinessSummary: String {
        (["Readiness \(readiness)%"] + readinessConditions.filter { $0.total > 0 }.map { "\($0.name) \($0.done)/\($0.total)" })
            .joined(separator: "\n")
    }

    // MARK: Loading

    static func load(folder: URL) -> Feature? {
        let overview = folder.appendingPathComponent("overview.md")
        let text = try? String(contentsOf: overview, encoding: .utf8)
        let (front, body) = text.map(FrontMatter.split) ?? (FrontMatter(), "")
        var feature = Feature(slug: folder.lastPathComponent, folder: folder, front: front, overviewBody: body)
        feature.isStructured = text != nil
        feature.documents = documents(in: folder)
        // A folder with nothing to read (assets, images) is not a feature.
        guard feature.isStructured || !feature.documents.isEmpty else { return nil }
        let texts = [body] + feature.readDocuments()
        feature.modified = ([overview] + feature.documents).compactMap(fileModificationDate).max()
        for kind in FeatureObjectKind.allCases { feature.objects[kind] = objects(of: kind, in: folder) }
        if let plan = try? String(contentsOf: feature.planURL, encoding: .utf8) {
            (feature.planFront, feature.planBody) = FrontMatter.split(plan)
        }
        // The issues and epic the plan created count as the feature's own issues.
        feature.issueNumbers = Set(Self.issueReferences(in: texts, front: front)
                                   + feature.planIssues.compactMap(\.github) + [feature.epic].compactMap { $0 }).sorted()
        return feature
    }

    /// The Markdown documents of the feature folder besides the overview and the discussion, in reading order.
    private static func documents(in folder: URL) -> [URL] {
        let own: Set<String> = ["overview.md", "discussion.md"]
        return ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "md" && !own.contains($0.lastPathComponent) }
            .sorted { documentOrder($0.lastPathComponent) < documentOrder($1.lastPathComponent) }
    }

    /// The text of the first documents; the first heading found becomes the document title.
    private mutating func readDocuments() -> [String] {
        var texts: [String] = []
        for document in documents.prefix(12) {
            guard let content = try? String(contentsOf: document, encoding: .utf8) else { continue }
            texts.append(String(content.prefix(200_000)))
            if documentTitle == nil { documentTitle = Self.headingTitle(of: content) }
        }
        return texts
    }

    /// The first "# " heading as a title: "Requirements: Dock Panel Collapse" → "Dock Panel Collapse".
    private static func headingTitle(of content: String) -> String? {
        guard let heading = content.components(separatedBy: "\n")
            .first(where: { $0.hasPrefix("# ") })?.dropFirst(2).trimmingCharacters(in: .whitespaces), !heading.isEmpty else { return nil }
        let parts = heading.split(separator: ":", maxSplits: 1)
        return parts.count == 2 && parts[0].count < 30 ? parts[1].trimmingCharacters(in: .whitespaces) : heading
    }

    private static func objects(of kind: FeatureObjectKind, in folder: URL) -> [FeatureObject] {
        let dir = folder.appendingPathComponent(kind.folder)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let objects = files
            .filter { $0.pathExtension == "md" && $0.lastPathComponent.hasPrefix(kind.prefix + "-") }
            .compactMap { FeatureObject.load(kind: kind, url: $0) }
        // A Markdown file attached to a source is copied in beside it as `SRC-nnn-<name>.md` and named by the source's `file`:
        // it is that source's file, not an object of its own (BUG-131).
        let attached = Set(objects.map { $0.front.string("file") }.filter { !$0.isEmpty })
        return objects
            .filter { !attached.contains($0.url.lastPathComponent) }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }
}

extension Feature {
    /// README first, then requirements, design, decisions, plans, tests, the rest by name.
    static func documentOrder(_ name: String) -> String {
        let order = ["readme", "requirements", "design", "decisions", "implementation", "test"]
        let lower = name.lowercased()
        let rank = order.firstIndex { lower.hasPrefix($0) } ?? order.count
        return "\(rank)-\(lower)"
    }

    /// The numbers the first group of `pattern` captures in `text`.
    private static func capturedNumbers(_ pattern: String, in text: String) -> [Int] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range(at: 1), in: text).flatMap { Int(text[$0]) }
        }
    }

    /// GitHub issue numbers mentioned: front matter `issue`/`issues`, issue links and "issue #n".
    static func issueReferences(in texts: [String], front: FrontMatter) -> [Int] {
        var numbers = Set<Int>()
        for value in front.strings("issue") + front.strings("issues") {
            if let n = Int(value.filter(\.isNumber)) { numbers.insert(n) }
        }
        // Issue links, and "issue #n", "epic #n", "PR #n" (GitHub opens a PR at its issue number too).
        let patterns = [#"github\.com/[^/\s]+/[^/\s]+/(?:issues|pull)/(\d+)"#,
                        #"(?i)\b(?:issue|issues|gh|epic|pr|pull request)\s*:?\s*#(\d+)"#]
        for text in texts {
            for pattern in patterns { numbers.formUnion(capturedNumbers(pattern, in: text)) }
        }
        return numbers.sorted()
    }
}

// What the Issues list filters and sorts by (Models/IssueListing.swift).
extension Feature {
    var issueFacts: IssueFacts {
        IssueFacts(kind: .feature, id: slug, title: title, status: front.string("status"), priority: front.string(FeatureVocabulary.priorityKey),
                   updated: front.string("updated"), created: front.string("created"), modified: modified)
    }

    /// The facts with the role the project's workflow gives the status.
    func issueFacts(in workflow: ProjectWorkflow) -> IssueFacts {
        var facts = issueFacts
        facts.role = workflow.role(.feature, IssueStatus.normalize(status))
        return facts
    }
}
