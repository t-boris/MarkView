import Foundation

/// The person's conversation with the supervisor of a run (talk-to-the-supervisor-of-a-paused-cockpit), and the decisions the supervisor
/// takes in their place when a step stops for them (cockpit-runs-to-the-end-the-supervisor-decides, `CockpitAutopilot`).
///
/// The person writes, on a paused run or while it runs; the run's supervisor (the agent and model its controls name, read-only) answers
/// from the run: what the stopped step needs, the decisions, and, when the remaining plan should change, a proposal over the steps not
/// passed that the person accepts or rejects. A decision the supervisor takes in the person's place is a message of the same thread,
/// carried out at once. What the supervisor may not decide (real personal data, money, an outside login) waits for the person in
/// `waiting`. The decisions go to the next attempt as the person's direct response. All of it is kept in the run record
/// (`CockpitRun.conversation`), so it survives a restart; runs saved before it existed have none.
struct CockpitConversation: Codable, Equatable, Sendable {
    struct Message: Codable, Equatable, Sendable, Identifiable {
        enum Author: String, Codable, Sendable { case person, supervisor }

        var id = UUID()
        var at: Date
        var author: Author
        var text: String
        /// On the person's message: why the supervisor gave no answer to it. It may be sent again.
        var unanswered: String? = nil
        /// On the supervisor's answer: the change to the remaining plan it proposed.
        var proposal: Proposal? = nil
        /// On the supervisor's answer: it decided in the person's place on the step `stepID` stopped at, and MarkView carried it out
        /// (`CockpitAutopilot`). Absent on the answers of a conversation.
        var decidedForOwner: Bool? = nil
        var stepID: UUID? = nil
    }

    /// A change to the steps not passed: the steps from `from` on as they were, and as the proposal leaves them.
    struct Proposal: Codable, Equatable, Sendable {
        enum Outcome: String, Codable, Sendable { case open, accepted, rejected }

        var summary: String
        /// The index of the first step the change covers: the step the run stopped at (the first of its group).
        var from: Int
        var before: [CockpitStep]
        var after: [CockpitStep]
        /// Why it cannot be accepted, in MarkView's words; nil when it can.
        var refusal: String? = nil
        var outcome: Outcome = .open
        var decidedAt: Date? = nil
        /// Accepted while a step ran, then withdrawn because that step failed before the change applied: the failure is decided first.
        var withdrawn: Bool? = nil
    }

    /// What waits for the person: a need the supervisor may not decide (DEC-001). The step it parked is kept, to run it later.
    struct Waiting: Codable, Equatable, Sendable, Identifiable {
        enum Kind: String, Codable, Sendable, CaseIterable {
            case money, realData, outsideLogin, other
            var label: String {
                switch self {
                case .money: return "Spends money"
                case .realData: return "Real personal data"
                case .outsideLogin: return "Outside login"
                case .other: return "Needs you"
                }
            }
        }

        var title: String
        var need: String
        var kind: Kind
        var step: CockpitStep? = nil
        var id: String { title + "\n" + need }
    }

    /// Why the supervisor could not decide the pause `pause` (`CockpitAutopilot.pauseKey`): the run waits for the person then.
    struct Undecided: Codable, Equatable, Sendable {
        var pause: String
        var reason: String
        /// The owner chose to decide the stop themselves ("Decide it myself").
        var byOwner: Bool? = nil
    }

    var messages: [Message] = []
    /// What the person decided, each a short sentence an agent can act on, and what still waits for them. The supervisor returns both
    /// lists whole with every answer.
    var decided: [String] = []
    var open: [String] = []
    /// What waits for the person; the supervisor returns it whole with every answer. Absent in runs saved before it existed.
    var waiting: [Waiting]? = nil
    /// Set when the supervisor could not decide the current pause; absent otherwise.
    var undecided: Undecided? = nil
    /// The decisions as they were last given to an attempt, so a second retry with the same decisions does not repeat them.
    var delivered: [String]? = nil

    /// How long one answer may take: the supervisor may read the project before it answers.
    static let timeoutSeconds: TimeInterval = 180
    /// What is kept of one message, and how many messages a run keeps.
    static let messageLimit = 6_000
    static let capacity = 200
    /// What the prompt carries of the conversation: the latest messages.
    static let promptMessages = 30

    // MARK: Changing the conversation

    mutating func add(_ message: Message) {
        var message = message
        message.text = CockpitSupervisor.clip(message.text, to: Self.messageLimit)
        messages = Array((messages + [message]).suffix(Self.capacity))
    }

    /// The supervisor answered the person's message `messageID` (nil: it decided in their place): its answer follows it, and its lists
    /// replace the decisions and what waits for the person.
    mutating func answer(_ messageID: UUID?, with reply: Message, decided: [String], open: [String], waiting: [Waiting]) {
        if let index = messages.firstIndex(where: { $0.id == messageID }) { messages[index].unanswered = nil }
        add(reply)
        self.decided = decided
        self.open = open
        self.waiting = waiting.isEmpty ? nil : waiting
    }

    /// The supervisor gave no answer to the person's message `messageID`.
    mutating func leaveUnanswered(_ messageID: UUID, reason: String) {
        guard let index = messages.firstIndex(where: { $0.id == messageID }) else { return }
        messages[index].unanswered = CockpitSupervisor.clip(reason, to: 300)
    }

    /// The person accepted or rejected the proposal of the answer `messageID`. A proposal is decided once.
    @discardableResult mutating func decide(_ messageID: UUID, accepted: Bool, at now: Date) -> Bool {
        guard let index = messages.firstIndex(where: { $0.id == messageID }), var proposal = messages[index].proposal,
              proposal.outcome == .open, !accepted || proposal.refusal == nil else { return false }
        proposal.outcome = accepted ? .accepted : .rejected
        proposal.decidedAt = now
        messages[index].proposal = proposal
        return true
    }

    func proposal(of messageID: UUID) -> Proposal? { messages.first { $0.id == messageID }?.proposal }

    /// The person's message the supervisor has not answered yet, if the latest message is one.
    var awaitingAnswer: Message? {
        guard let last = messages.last, last.author == .person else { return nil }
        return last
    }

    // MARK: Giving the decisions to the next attempt

    /// The notes that give the decisions to the next attempt as the person's direct response: one per decision, and one for what is
    /// still open, so the agent does not take an open question as decided. Empty when there is no decision, or none new since the
    /// last attempt got them.
    func decisionNotes(at now: Date) -> [CockpitCuratorNote] {
        guard !decided.isEmpty, decided != delivered else { return [] }
        var notes = decided.map { CockpitCuratorNote(at: now, text: "Decision: " + $0, kind: .stepResponse) }
        if !open.isEmpty {
            notes.append(CockpitCuratorNote(at: now, text: "Not decided yet, do not assume an answer: " + open.joined(separator: "; "),
                                            kind: .stepResponse))
        }
        return notes
    }

    // MARK: When it is offered

    /// The causes of a pause that wait for the person: the conversation is offered on them, and the supervisor decides them in the
    /// person's place (`CockpitAutopilot`). The run's limits, a pause the person asked for, an interruption and a restart are not.
    static let causes: Set<CockpitPauseHandoff.Cause> = [.needsApproval, .needsInput, .prerequisiteFailed, .externalAuthorization,
                                                         .controlBlocked, .planChangeNeeded, .disclosedBlocker]

    /// Whether `run` waits for the person on a step it stopped at (paused on a failed step, for one of `causes`). A run that is going,
    /// finished or ended does not.
    static func isOffered(for run: CockpitRun) -> Bool {
        guard run.status == .paused, run.currentIndex != nil,
              run.currentMembers.contains(where: { run.steps[$0].status == .failed }) else { return false }
        return causes.contains(run.effectivePauseHandoff.cause)
    }

    /// The index of the first step a change may cover: the step a paused run stopped at (the first of its group), or the step after
    /// the running one (its group) while the run runs, so that the running step is never run again.
    static func firstChangeable(_ run: CockpitRun) -> Int {
        run.status == .running ? run.currentMembers.upperBound : run.currentMembers.lowerBound
    }

    // MARK: Secrets

    /// Patterns of secret values: the high-confidence formats QA refuses to write, and a password, key or token given with its value.
    static let secretPatterns: [(label: String, pattern: String)] = QASecretGuard.leakedSecretPatterns + [
        ("Password or token value",
         #"(?i)\b(password|passwd|passphrase|пароль|secret|token|api[ _-]?key)\b\s*(?:is|=|:)\s*(?=\S*[0-9!@#$%^&*_\-])\S{8,}"#)
    ]

    /// What secret `text` looks like it contains, or nil.
    static func secretFinding(in text: String) -> String? {
        secretPatterns.first { text.range(of: $0.pattern, options: .regularExpression) != nil }?.label
    }

    /// Why the person's message was not sent. Nothing of it is kept.
    static func notSent(_ finding: String) -> String {
        "Not sent: this looks like a secret (\(finding)). Tell the supervisor how the operator gets it, for example \u{201C}from the team\u{2019}s "
            + "password manager\u{201D}, never the value."
    }

    /// `text` with every secret-looking value replaced: what the supervisor read in the project never lands in the run record.
    static func redacted(_ text: String) -> String {
        secretPatterns.reduce(text) { $0.replacingOccurrences(of: $1.pattern, with: "[secret removed]", options: .regularExpression) }
    }

    /// What the supervisor proposes for the remaining steps, as it wrote it.
    struct Draft: Equatable, Sendable {
        struct Step: Equatable, Sendable {
            var from: Int
            var title: String
            var assignment: String
            var completionCondition: String
            var isPrerequisite: Bool
        }

        var summary: String
        var steps: [Step]
    }

    struct Answer: Equatable, Sendable {
        /// An item of `waitingForOwner` as the supervisor wrote it: `step` is the step's current number, 0 when it is not in the plan.
        struct WaitingDraft: Equatable, Sendable {
            var step: Int
            var title: String
            var need: String
            var kind: Waiting.Kind
        }

        var text: String
        var decided: [String]
        var open: [String]
        var waiting: [WaitingDraft] = []
        var draft: Draft?
    }

    /// The model's structured answer with every secret-looking value removed, or nil when it is not usable.
    static func parse(_ value: Any?) -> Answer? {
        guard let object = value as? [String: Any],
              let text = (object["answer"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        func list(_ key: String) -> [String] {
            ((object[key] as? [Any]) ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }.prefix(20).map { redacted(CockpitSupervisor.clip($0, to: 400)) }
        }
        func field(_ item: [String: Any], _ key: String) -> String {
            redacted(((item[key] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        }
        var draft: Draft?
        if object["proposesChange"] as? Bool == true {
            let steps = ((object["steps"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }.map { item in
                Draft.Step(from: (item["from"] as? Int) ?? (item["from"] as? Double).map { Int($0) } ?? 0, title: field(item, "title"),
                           assignment: field(item, "assignment"), completionCondition: field(item, "completionCondition"),
                           isPrerequisite: item["isPrerequisite"] as? Bool ?? false)
            }
            let summary = redacted(((object["proposalSummary"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            draft = Draft(summary: CockpitSupervisor.clip(summary, to: 1_000), steps: steps)
        }
        let waiting = ((object["waitingForOwner"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }.prefix(20).compactMap { item -> Answer.WaitingDraft? in
            let need = CockpitSupervisor.clip(field(item, "need"), to: 600)
            guard !need.isEmpty else { return nil }
            return Answer.WaitingDraft(step: (item["step"] as? Int) ?? (item["step"] as? Double).map { Int($0) } ?? 0,
                                       title: CockpitSupervisor.clip(field(item, "title"), to: 200), need: need,
                                       kind: Waiting.Kind(rawValue: (item["kind"] as? String) ?? "") ?? .other)
        }
        return Answer(text: redacted(CockpitSupervisor.clip(text, to: messageLimit)), decided: list("decided"), open: list("open"),
                      waiting: Array(waiting), draft: draft)
    }

    /// What waits for the person after an answer listing `drafts`. Every earlier item stays: an answer that leaves one out does
    /// not lose it. An item of the same title as an earlier one (or else naming its step) replaces it and keeps its
    /// step: a parked step is no longer in the plan, so its old number names another step now. A new item keeps the step it names in
    /// `run`'s plan, so that it can be run later.
    static func waiting(_ drafts: [Answer.WaitingDraft], run: CockpitRun, earlier: [Waiting]) -> [Waiting] {
        var items = earlier
        for draft in drafts {
            let planStep = run.plan.steps.indices.contains(draft.step - 1) ? run.plan.steps[draft.step - 1] : nil
            let title = draft.title.isEmpty ? (planStep?.title ?? "Waits for you") : draft.title
            let same = items.firstIndex { $0.title == title } ?? items.firstIndex { $0.step != nil && $0.step?.id == planStep?.id }
            let step = same.flatMap { items[$0].step } ?? (same == nil || planStep?.title == title ? planStep : nil)
            let item = Waiting(title: title, need: draft.need, kind: draft.kind, step: step)
            if let same { items[same] = item } else { items.append(item) }
        }
        return items
    }
}
