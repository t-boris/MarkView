import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// One thing a discussion has settled or still owes: a decision, an open question, or an option that was rejected.
struct DiscussionItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case decision, question, rejected

        var title: String {
            switch self {
            case .decision: return "Decided"
            case .question: return "Open question"
            case .rejected: return "Rejected"
            }
        }
    }

    var id: String
    var kind: Kind
    var text: String
    /// The turn that produced it (nil when typed by hand).
    var turn: Int?
}

/// One expert participant in a discussion panel (e.g. Architect, Business Analyst, Marketer, Project Manager).
struct DiscussionParticipant: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id: String
    var name: String
    var specialty: String
    var focus: String
    /// Palette accent key: "blue", "green", "purple", "orange", "cyan", "yellow", "red".
    var color: String
    /// SF Symbol name shown in the picker and header chips.
    var symbol: String

    static let presets: [DiscussionParticipant] = [
        DiscussionParticipant(
            id: "architect",
            name: "Architect",
            specialty: "System architecture & boundaries",
            focus: "Component boundaries, data flows, scalability, integration trade-offs, and technical debt. Prefer system diagrams (mermaid/svg) and structural comparisons.",
            color: "blue",
            symbol: "building.columns"
        ),
        DiscussionParticipant(
            id: "business-analyst",
            name: "Business Analyst",
            specialty: "Value, workflows & requirements",
            focus: "User needs, business rules, domain workflows, measurable KPIs, ROI, and edge-case requirements. Prefer process flows (mermaid), impact tables, and metric charts.",
            color: "green",
            symbol: "chart.bar.doc.horizontal"
        ),
        DiscussionParticipant(
            id: "marketer",
            name: "Marketer",
            specialty: "Positioning, GTM & growth",
            focus: "Target audience segments, value proposition, differentiation, launch narrative, onboarding conversion, and growth loops. Prefer executive mini-decks (slides), funnel charts, and positioning matrices.",
            color: "purple",
            symbol: "megaphone"
        ),
        DiscussionParticipant(
            id: "project-manager",
            name: "Project Manager",
            specialty: "Roadmap, scope & delivery risk",
            focus: "Milestones, sequencing, dependencies, critical path, scope cuts, staffing bottlenecks, and launch readiness. Prefer roadmap timelines (mermaid/html), risk matrices, and milestone decks (slides).",
            color: "orange",
            symbol: "calendar.badge.clock"
        ),
        DiscussionParticipant(
            id: "product-designer",
            name: "Product Designer",
            specialty: "User journeys & interaction design",
            focus: "User flows, information hierarchy, visual clarity, ergonomics, and state transitions. Prefer wireframe figures (svg/html) and user-journey diagrams (mermaid).",
            color: "cyan",
            symbol: "paintbrush"
        ),
        DiscussionParticipant(
            id: "staff-engineer",
            name: "Staff Engineer",
            specialty: "Implementation & performance",
            focus: "Feasibility in the existing codebase, performance bottlenecks, migration safety, and maintainability. Prefer sequence diagrams (mermaid) and concrete trade-off tables.",
            color: "yellow",
            symbol: "wrench.and.screwdriver"
        ),
        DiscussionParticipant(
            id: "security-lead",
            name: "Security Lead",
            specialty: "Threats, trust boundaries & privacy",
            focus: "Attack surfaces, data handling, permissions, sandboxing, and compliance risks. Prefer trust-boundary diagrams (mermaid/svg) and risk tables.",
            color: "red",
            symbol: "lock.shield"
        ),
        DiscussionParticipant(
            id: "qa-lead",
            name: "QA Lead",
            specialty: "Failure modes & verification",
            focus: "Edge cases, regressions, testability, observability, and release gates. Prefer state/failure-mode diagrams (mermaid) and test-matrix tables.",
            color: "green",
            symbol: "checkmark.shield"
        )
    ]

    static func custom(name: String, specialty: String) -> DiscussionParticipant {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSpec = specialty.trimmingCharacters(in: .whitespacesAndNewlines)
        let slug = Discussion.slug(for: cleanName, existing: [])
        return DiscussionParticipant(
            id: "custom-\(slug)-\(UUID().uuidString.prefix(6).lowercased())",
            name: cleanName,
            specialty: cleanSpec.isEmpty ? "Domain specialist" : cleanSpec,
            focus: cleanSpec.isEmpty ? "Provide a focused perspective as \(cleanName)." : cleanSpec,
            color: "cyan",
            symbol: "person.fill"
        )
    }
}

/// One attributed expert reply inside a discussion turn.
struct DiscussionReply: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var participantID: String?
    var authorName: String
    var authorRole: String?
    var authorColor: String?
    var answer: String
    var createdAt: Date

    init(id: String = UUID().uuidString, participantID: String? = nil, authorName: String,
         authorRole: String? = nil, authorColor: String? = nil, answer: String, createdAt: Date = Date()) {
        self.id = id
        self.participantID = participantID
        self.authorName = authorName
        self.authorRole = authorRole
        self.authorColor = authorColor
        self.answer = answer
        self.createdAt = createdAt
    }
}

/// One question and the answer(s) to it. The answer is a Markdown note in `notes/`, shown as an Insight page.
struct DiscussionTurn: Codable, Identifiable, Equatable {
    /// 1, 2, 3… in the order asked.
    var id: Int
    var question: String
    var answer: String
    /// Individual participant replies when a panel answered this turn; empty for legacy or general single-assistant turns.
    var replies: [DiscussionReply] = []
    /// Questions the answer suggests asking next (each one goes deeper).
    var followUps: [String] = []
    var createdAt: Date

    init(id: Int, question: String, answer: String, replies: [DiscussionReply] = [], followUps: [String] = [], createdAt: Date) {
        self.id = id
        self.question = question
        self.answer = answer
        self.replies = replies
        self.followUps = followUps
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, question, answer, replies, followUps, createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        question = try container.decode(String.self, forKey: .question)
        answer = try container.decode(String.self, forKey: .answer)
        replies = try container.decodeIfPresent([DiscussionReply].self, forKey: .replies) ?? []
        followUps = try container.decodeIfPresent([String].self, forKey: .followUps) ?? []
        createdAt = try container.decode(Date.self, forKey: .createdAt)
    }

    /// Replies to render in the thread: explicit participant replies when present, else one general assistant reply.
    var effectiveReplies: [DiscussionReply] {
        if !replies.isEmpty { return replies }
        return [DiscussionReply(id: "turn-\(id)", authorName: "Assistant", answer: answer, createdAt: createdAt)]
    }
}

/// A conversation held before there is a feature: questions answered as pages, the decisions it reached and
/// what is still open. Stored in `.dde/discussions/<slug>/discussion.json`; the answers are notes beside it.
/// Foundation only, checked by the app-hosted tests.
struct Discussion: Codable, Identifiable, Equatable {
    var slug: String
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var turns: [DiscussionTurn] = []
    var items: [DiscussionItem] = []
    /// What the conversation is about: a path relative to the project folder (or absolute outside it); nil or empty = the whole project.
    var scope: String?
    /// Expert participants selected for this discussion; empty uses the single general assistant.
    var participants: [DiscussionParticipant] = []
    /// Whether participants should lead with diagrams, charts, figures, or mini slide decks before prose.
    var visualFirst: Bool = true

    init(slug: String, title: String, createdAt: Date, updatedAt: Date, turns: [DiscussionTurn] = [],
         items: [DiscussionItem] = [], scope: String? = nil, participants: [DiscussionParticipant] = [], visualFirst: Bool = true) {
        self.slug = slug
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.turns = turns
        self.items = items
        self.scope = scope
        self.participants = participants
        self.visualFirst = visualFirst
    }

    private enum CodingKeys: String, CodingKey {
        case slug, title, createdAt, updatedAt, turns, items, scope, participants, visualFirst
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        slug = try container.decode(String.self, forKey: .slug)
        title = try container.decode(String.self, forKey: .title)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        turns = try container.decodeIfPresent([DiscussionTurn].self, forKey: .turns) ?? []
        items = try container.decodeIfPresent([DiscussionItem].self, forKey: .items) ?? []
        scope = try container.decodeIfPresent(String.self, forKey: .scope)
        participants = try container.decodeIfPresent([DiscussionParticipant].self, forKey: .participants) ?? []
        visualFirst = try container.decodeIfPresent(Bool.self, forKey: .visualFirst) ?? true
    }

    var id: String { slug }

    /// "Whole project", or the last part of the path with its kind of place.
    var scopeLabel: String { (scope ?? "").isEmpty ? "Whole project" : ((scope ?? "") as NSString).lastPathComponent }

    func items(_ kind: DiscussionItem.Kind) -> [DiscussionItem] { items.filter { $0.kind == kind } }

    /// Relative path of the note that holds a turn's answer.
    static func noteName(_ turn: Int) -> String { String(format: "notes/%03d.md", turn) }

    /// The note of one turn: the question as the title, then the answer. This file is what Insight turns into a page.
    func note(for turn: DiscussionTurn) -> String {
        let body: String
        if turn.replies.isEmpty {
            body = turn.answer
        } else {
            body = turn.replies.map { reply in
                let heading = reply.authorRole.map { !$0.isEmpty ? "## \(reply.authorName) — \($0)" : "## \(reply.authorName)" }
                    ?? "## \(reply.authorName)"
                return "\(heading)\n\n\(reply.answer)"
            }.joined(separator: "\n\n---\n\n")
        }
        var out = "# \(turn.question)\n\n*Discussion: \(title)*\n\n\(body)\n"
        if !turn.followUps.isEmpty {
            out += "\n## Questions to ask next\n\n" + turn.followUps.map { "- \($0)" }.joined(separator: "\n") + "\n"
        }
        return out
    }

    /// What the assistant is told about the conversation so far: earlier questions with short answers, then the
    /// decisions, the open questions and the rejected options. The newest turns come last and keep more detail.
    func context(answerBudget: Int = 12_000) -> String {
        var prefix = ""
        if !participants.isEmpty {
            prefix = "## Panel participants\n"
                + participants.map { "- \($0.name) (\($0.specialty))" }.joined(separator: "\n") + "\n\n"
        }
        guard !turns.isEmpty || !items.isEmpty else { return prefix + "(nothing discussed yet)" }
        var out = ""
        var left = answerBudget
        for turn in turns.reversed() {
            let share = min(left, turn.id == turns.last?.id ? 4_000 : 1_500)
            guard share > 0 else { break }
            let rendered: String
            if turn.replies.isEmpty {
                rendered = turn.answer
            } else {
                rendered = turn.replies.map { "**\($0.authorName):**\n\($0.answer)" }.joined(separator: "\n\n")
            }
            let text = String(rendered.prefix(share))
            left -= text.count
            out = "### Q\(turn.id): \(turn.question)\n\(text)\(rendered.count > share ? " […]" : "")\n\n" + out
        }
        out = prefix + "## Earlier questions and answers\n\n" + out
        for kind in DiscussionItem.Kind.allCases {
            let found = items(kind)
            guard !found.isEmpty else { continue }
            out += "## \(kind.title)\n" + found.map { "- \($0.text)" }.joined(separator: "\n") + "\n\n"
        }
        return out
    }

    /// Appends the texts this discussion does not hold yet under `kind` (letter case aside).
    mutating func addNew(_ kind: DiscussionItem.Kind, texts: [String], turn: Int) {
        for text in texts.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !text.isEmpty
            && !items.contains(where: { $0.kind == kind && $0.text.lowercased() == text.lowercased() }) {
            items.append(DiscussionItem(id: UUID().uuidString, kind: kind, text: text, turn: turn))
        }
    }

    /// A file-name friendly slug from a title, unique among `existing`.
    static func slug(for title: String, existing: Set<String>) -> String {
        let base = title.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
            .split(separator: "-").prefix(6).joined(separator: "-")
        let stem = base.isEmpty ? "discussion" : base
        var candidate = stem, n = 2
        while existing.contains(candidate) { candidate = "\(stem)-\(n)"; n += 1 }
        return candidate
    }
}

/// The discussions of the open project. Each lives in its own folder so a note can be opened as a document.
@MainActor
final class DiscussionStore: ObservableObject {
    @Published private(set) var discussions: [Discussion] = []
    @Published var selectedSlug: String?
    /// The question being answered now (the discussion's slug), nil when idle.
    @Published var asking: String?
    /// The answer being written: shown in the thread while it streams.
    @Published var live: Live?

    struct Live: Equatable {
        var question: String
        var text = ""
        var status = "Starting"
        var authorName: String?
        var authorRole: String?
        var authorColor: String?
        var stepIndex: Int = 0
        var stepCount: Int = 1
        var completedReplies: [DiscussionReply] = []
    }
    @Published var lastError: String?

    private(set) var root: URL?
    /// Every folder name in `.dde/discussions`, readable discussion or not.
    private var takenSlugs: Set<String> = []
    private static let fileStore = SchemaVersionedStore<Discussion>()

    var selected: Discussion? { discussions.first { $0.slug == selectedSlug } }

    func setRoot(_ url: URL?) {
        guard url?.standardizedFileURL != root?.standardizedFileURL else { return }
        root = url
        discussions = []
        selectedSlug = nil
        asking = nil
        live = nil
        lastError = nil
        load()
    }

    static func base(root: URL) -> URL { ProjectPaths.discussionsFolder(root) }
    private static func fileURL(base: URL, slug: String) -> URL {
        base.appendingPathComponent(slug, isDirectory: true).appendingPathComponent("discussion.json")
    }
    func folder(_ slug: String) -> URL? { root.map { Self.base(root: $0).appendingPathComponent(slug, isDirectory: true) } }
    func mediaFolder(_ slug: String) -> URL? { folder(slug)?.appendingPathComponent("media", isDirectory: true) }
    func noteURL(_ slug: String, turn: Int) -> URL? { folder(slug)?.appendingPathComponent(Discussion.noteName(turn)) }

    func saveMedia(_ data: Data, as file: String, in slug: String) throws {
        guard let dir = mediaFolder(slug), !file.contains("/"), !file.contains("..") else { return }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try AtomicFile.write(data, to: dir.appendingPathComponent(file))
    }

    func load() {
        guard let root else { return }
        let base = Self.base(root: root)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []).filter { !$0.hasPrefix(".") }
        var problems: [String] = []
        // A discussion that cannot be read stays on disk as it is, and its folder name stays taken so that no new discussion
        // takes its place.
        discussions = names.compactMap { name -> Discussion? in
            let result = Self.fileStore.load(from: Self.fileURL(base: base, slug: name))
            if let problem = result.problem { problems.append("Discussion \"\(name)\": \(problem)") }
            return result.value
        }.sorted { $0.updatedAt > $1.updatedAt }
        takenSlugs = Set(names)
        lastError = problems.isEmpty ? nil : problems.joined(separator: "\n")
        selectedSlug = discussions.first?.slug
    }

    @discardableResult
    func create(title: String, scope: String? = nil, participants: [DiscussionParticipant] = [],
                visualFirst: Bool = true, now: Date = Date()) -> String? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard root != nil, !name.isEmpty else { return nil }
        let slug = Discussion.slug(for: name, existing: takenSlugs.union(discussions.map(\.slug)))
        var discussion = Discussion(slug: slug, title: name, createdAt: now, updatedAt: now,
                                    participants: participants, visualFirst: visualFirst)
        discussion.scope = (scope ?? "").isEmpty ? nil : scope
        discussions.insert(discussion, at: 0)
        takenSlugs.insert(slug)
        selectedSlug = slug
        save(discussion)
        return slug
    }

    func delete(_ slug: String) {
        guard let folder = folder(slug) else { return }
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            // The discussion leaves the list for this session; what stays on disk is listed again at the next load.
            AppLog.workspace.error("Could not delete a discussion's folder: \(error.localizedDescription)")
        }
        discussions.removeAll { $0.slug == slug }
        takenSlugs.remove(slug)
        if selectedSlug == slug { selectedSlug = discussions.first?.slug }
    }

    /// Records a single-assistant answer: the turn, its note, and the decisions and open questions it brought.
    func addTurn(_ slug: String, question: String, reply: DiscussionPrompt.Answer, now: Date = Date()) -> DiscussionTurn? {
        guard let index = discussions.firstIndex(where: { $0.slug == slug }) else { return nil }
        var discussion = discussions[index]
        let turn = DiscussionTurn(id: (discussion.turns.map(\.id).max() ?? 0) + 1, question: question, answer: reply.answer,
                                  followUps: reply.followUps, createdAt: now)
        discussion.turns.append(turn)
        discussion.addNew(.decision, texts: reply.decisions, turn: turn.id)
        discussion.addNew(.question, texts: reply.openQuestions, turn: turn.id)
        discussion.updatedAt = now
        discussions[index] = discussion
        save(discussion)
        writeNote(of: turn, in: discussion)
        return turn
    }

    /// Records a panel turn with one or more attributed expert replies.
    func addTurn(_ slug: String, question: String, replies: [DiscussionReply], decisions: [String],
                 openQuestions: [String], followUps: [String] = [], now: Date = Date()) -> DiscussionTurn? {
        guard !replies.isEmpty, let index = discussions.firstIndex(where: { $0.slug == slug }) else { return nil }
        var discussion = discussions[index]
        let combined = replies.map { "### \($0.authorName)\n\n\($0.answer)" }.joined(separator: "\n\n")
        let turn = DiscussionTurn(id: (discussion.turns.map(\.id).max() ?? 0) + 1, question: question,
                                  answer: combined, replies: replies, followUps: followUps, createdAt: now)
        discussion.turns.append(turn)
        discussion.addNew(.decision, texts: decisions, turn: turn.id)
        discussion.addNew(.question, texts: openQuestions, turn: turn.id)
        discussion.updatedAt = now
        discussions[index] = discussion
        save(discussion)
        writeNote(of: turn, in: discussion)
        return turn
    }

    /// The answer as a note beside the discussion. The turn itself is already saved, so a failure costs only the page.
    private func writeNote(of turn: DiscussionTurn, in discussion: Discussion) {
        guard let url = noteURL(discussion.slug, turn: turn.id) else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try AtomicFile.write(discussion.note(for: turn), to: url)
        } catch {
            AppLog.workspace.error("Could not write a discussion note: \(error.localizedDescription)")
        }
    }

    func addItem(_ slug: String, kind: DiscussionItem.Kind, text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        change(slug) { $0.items.append(DiscussionItem(id: UUID().uuidString, kind: kind, text: clean, turn: nil)) }
    }

    func move(_ slug: String, item id: String, to kind: DiscussionItem.Kind) {
        change(slug) { d in if let i = d.items.firstIndex(where: { $0.id == id }) { d.items[i].kind = kind } }
    }

    func edit(_ slug: String, item id: String, text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        change(slug) { d in if let i = d.items.firstIndex(where: { $0.id == id }) { d.items[i].text = clean } }
    }

    func remove(_ slug: String, item id: String) {
        change(slug) { $0.items.removeAll { $0.id == id } }
    }

    func setScope(_ slug: String, to scope: String?) {
        change(slug) { $0.scope = (scope ?? "").isEmpty ? nil : scope }
    }

    func setParticipants(_ slug: String, to participants: [DiscussionParticipant]) {
        change(slug) { $0.participants = participants }
    }

    func setVisualFirst(_ slug: String, to visualFirst: Bool) {
        change(slug) { $0.visualFirst = visualFirst }
    }

    func rename(_ slug: String, to title: String) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        change(slug) { $0.title = clean }
    }

    private func change(_ slug: String, _ edit: (inout Discussion) -> Void) {
        guard let index = discussions.firstIndex(where: { $0.slug == slug }) else { return }
        var discussion = discussions[index]
        edit(&discussion)
        discussion.updatedAt = Date()
        discussions[index] = discussion
        save(discussion)
    }

    private func save(_ discussion: Discussion) {
        guard let root else { return }
        do {
            try Self.fileStore.save(discussion, to: Self.fileURL(base: Self.base(root: root), slug: discussion.slug))
        } catch {
            lastError = "Could not save the discussion: \(error.localizedDescription)"
        }
    }
}
