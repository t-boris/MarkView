import Foundation
import MarkViewCore

/// Who runs a step: the agent and the model it starts with. An empty model is the agent's default.
struct CockpitAssignment: Codable, Hashable, Sendable {
    var agent: String
    var model: String

    init(agent: String, model: String?) {
        self.agent = agent
        self.model = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    init(_ step: CockpitStep) { self.init(agent: step.agent, model: step.model) }

    var usesDefaultModel: Bool { model.isEmpty }
}

/// What a step is for, as it was stated: the kind of a step MarkView wrote itself (the delivery steps of a feature's plan), or the
/// category the planner named for a step it wrote. It is never read from the words of a title; a step nobody stated it for (added
/// by hand, or of a plan saved before the planner named categories) has none.
enum CockpitStepNature: Hashable, Sendable {
    case own(CockpitStepKind)
    case planned(UsageWork)

    /// The name shown in the table of choices.
    var label: String {
        switch self {
        case .planned(let category): return category.shortTitle
        case .own(let kind): return Self.labels[kind] ?? kind.rawValue
        }
    }

    /// Whose step it is, for the line under the name.
    var detail: String {
        switch self {
        case .planned: return "a step the planner writes"
        case .own: return "MarkView's own step of a feature's plan"
        }
    }

    private static let labels: [CockpitStepKind: String] = [
        .branch: "Branch", .version: "Version", .tests: "Tests", .review: "Independent review", .fix: "Review fixes",
        .reverify: "Verification again", .pullRequest: "Pull request", .checks: "CI", .merge: "Merge", .release: "Release",
        .checklist: "Checklist", .final: "Final verification"
    ]
}

extension CockpitStepNature: Codable {
    private static let ownPrefix = "step.", plannedPrefix = "work."

    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        if text.hasPrefix(Self.ownPrefix), let kind = CockpitStepKind(rawValue: String(text.dropFirst(Self.ownPrefix.count))) {
            self = .own(kind)
        } else if text.hasPrefix(Self.plannedPrefix),
                  let category = UsageWork(rawValue: String(text.dropFirst(Self.plannedPrefix.count))) {
            self = .planned(category)
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown step nature: \(text)"))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .own(let kind): try container.encode(Self.ownPrefix + kind.rawValue)
        case .planned(let category): try container.encode(Self.plannedPrefix + category.rawValue)
        }
    }
}

extension CockpitStep {
    /// What the step is for, when it was stated (`CockpitStepNature`).
    var nature: CockpitStepNature? {
        if let kind, kind != .work { return .own(kind) }
        return category.map { .planned($0) }
    }
}

/// How a step with a recorded choice went in its run.
enum CockpitChoiceResult: String, Codable, Sendable {
    case atOnce, retried, failed
}

/// One approved plan, as the choices remember it: for each step whose nature was stated, who was proposed and who was approved,
/// and how the step went once it ran.
struct CockpitChoiceRecord: Codable, Equatable, Identifiable, Sendable {
    struct Step: Codable, Equatable, Sendable {
        var id: UUID
        var nature: CockpitStepNature
        /// What the planner (or MarkView, for a step of its own) proposed; nil when no proposal was kept for the plan.
        var proposed: CockpitAssignment?
        var approved: CockpitAssignment
        var result: CockpitChoiceResult?
    }

    /// What the person changed in the plan they were shown, in steps.
    struct Edits: Codable, Equatable, Sendable {
        var proposed = 0
        var models = 0
        var agents = 0
        var rewritten = 0
        var removed = 0
        var added = 0

        var isEmpty: Bool { models + agents + rewritten + removed + added == 0 }
    }

    /// The plan's id.
    var id: UUID
    var date: Date
    var steps: [Step]
    /// nil when there was no proposal to compare the plan with.
    var edits: Edits?
}

/// What the planner proposed for the plan on screen, kept beside it so that the person's changes can be told from the proposal.
struct CockpitProposal: Codable, Equatable, Sendable {
    /// A step that was put on screen with another agent or model than the planner proposed.
    struct Change: Codable, Equatable, Sendable {
        var stepID: UUID
        /// Who the planner itself had proposed.
        var planner: CockpitAssignment
        /// Who the step was shown with.
        var shown: CockpitAssignment
        /// A rule of the person's choices put it there; false when the person's own change came back from a refinement.
        var byRule: Bool
    }

    /// The plan this is the proposal of.
    var planID: UUID
    /// The steps as they were put on screen.
    var steps: [CockpitStep]
    var changes: [Change] = []
    /// The usage ledger's keys of the planner's calls that made the plan: its first proposal and every refinement of it. They
    /// become calls made for the run that takes the plan (`CockpitSession.filePlanning`). Absent in a proposal kept before
    /// they were.
    var calls: [String]? = nil

    /// Who the planner proposed for a step of the proposal; nil for a step it did not propose.
    func planner(for id: UUID) -> CockpitAssignment? {
        if let change = changes.first(where: { $0.stepID == id }) { return change.planner }
        return steps.first { $0.id == id }.map(CockpitAssignment.init)
    }

    /// Who the planner had proposed, while `step` still carries what a rule put there; nil once the person chose otherwise.
    func replacedByRule(_ step: CockpitStep) -> CockpitAssignment? {
        guard let change = changes.first(where: { $0.stepID == step.id }), change.byRule, change.shown == CockpitAssignment(step)
        else { return nil }
        return change.planner
    }
}

/// A rule of the person's choices: for steps of a nature, what was proposed (or anything) becomes an agent and a model, or
/// several taken in turn: one model is not always right for every step of a kind, so the steps a rule decides get its
/// choices one after another, and the next plan goes on where the last one stopped.
struct CockpitModelRule: Identifiable, Equatable, Sendable {
    struct Key: Codable, Hashable, Sendable {
        var nature: CockpitStepNature
        /// The proposal the rule replaces; nil for "whatever is proposed".
        var from: CockpitAssignment?
    }

    enum Origin: Equatable, Sendable {
        /// Counted from the approved plans.
        case learned
        /// Switched on, changed or written by the person.
        case own
    }

    enum State: Equatable, Sendable {
        case applied
        /// Switched off by the person (a rule of their own).
        case off
        /// Seen, but not often enough to apply by itself.
        case seen
        /// The person spreads such steps over these choices: offered as a rule that takes them in turn, never applied by itself.
        case suggested
        /// Its agent or model is not offered now.
        case unavailable
        /// More than half of the finished steps with this choice failed.
        case heldBack
    }

    /// How the steps that ran with the rule's choice went.
    struct Results: Equatable, Sendable {
        var atOnce = 0
        var retried = 0
        var failed = 0

        var finished: Int { atOnce + retried + failed }
        var mostlyFailed: Bool { finished >= CockpitModelChoices.resultsNeeded && failed * 2 > finished }
    }

    var key: Key
    /// Who such a step gets: one choice, or several taken in turn. Never empty.
    var to: [CockpitAssignment]
    var origin: Origin
    var state: State
    /// Steps of the key that got one of these choices, of the steps looked at, in how many plans.
    var held = 0
    var of = 0
    var plans = 0
    var results = Results()

    var id: Key { key }
    var applies: Bool { state == .applied }
    var takesTurns: Bool { to.count > 1 }
}

/// The agents and models offered now: an agent's name to the ids of its models.
typealias CockpitOffer = [String: Set<String>]

/// What the person chose in the plans they approved, and the rules that follow from it. A value: the file is `CockpitModelChoicesStore`'s.
struct CockpitModelChoices: Codable, Equatable, Sendable {
    /// A rule the person switched, changed or wrote. It stands in the place of the learned rule for the same key.
    struct OwnRule: Codable, Equatable, Sendable {
        var key: CockpitModelRule.Key
        var to: [CockpitAssignment]
        var isOn = true
        /// Whose turn it is in a rule with several choices: how many steps the approved plans gave to the rule so far.
        var turn = 0
    }

    /// The approved plans, oldest first, at most `recordLimit`: an older choice falls away by itself.
    private(set) var records: [CockpitChoiceRecord] = []
    private(set) var own: [OwnRule] = []

    static let recordLimit = 30
    /// A rule is counted from the latest plans that have such a step.
    static let window = 5
    /// A choice is stable when it was made in this many of those plans, on two thirds of their steps.
    static let plansNeeded = 2
    /// Finished steps a choice needs before its results can hold it back.
    static let resultsNeeded = 3
    /// The most choices a rule takes in turn.
    static let turnLimit = 4

    // MARK: Recording

    /// The person approved `plan`; `proposal` is what they had been shown, when it was kept. Approving the same plan again
    /// replaces its record and keeps the results already noted, and what was proposed when no proposal is given this time.
    mutating func record(_ plan: CockpitPlan, proposal: CockpitProposal?, at date: Date = Date()) {
        let earlier = records.first { $0.id == plan.id }
        let steps = plan.steps.compactMap { step -> CockpitChoiceRecord.Step? in
            guard let nature = step.nature else { return nil }
            let before = earlier?.steps.first { $0.id == step.id }
            return CockpitChoiceRecord.Step(id: step.id, nature: nature, proposed: proposal?.planner(for: step.id) ?? before?.proposed,
                                            approved: CockpitAssignment(step), result: before?.result)
        }
        let record = CockpitChoiceRecord(id: plan.id, date: earlier?.date ?? date, steps: steps,
                                         edits: proposal.map { Self.edits(of: plan, against: $0) } ?? earlier?.edits)
        if let index = records.firstIndex(where: { $0.id == plan.id }) { records[index] = record } else { records.append(record) }
        if records.count > Self.recordLimit { records.removeFirst(records.count - Self.recordLimit) }
        // A rule that takes its choices in turn goes on, in the next plan, after the steps this plan gave it.
        guard earlier == nil else { return }
        for index in own.indices where own[index].to.count > 1 {
            let key = own[index].key
            let given = steps.filter { $0.nature == key.nature && (key.from == nil || $0.proposed == key.from) }.count
            own[index].turn = (own[index].turn + given) % own[index].to.count
        }
    }

    private static func edits(of plan: CockpitPlan, against proposal: CockpitProposal) -> CockpitChoiceRecord.Edits {
        var edits = CockpitChoiceRecord.Edits(proposed: proposal.steps.count)
        let shown = Dictionary(proposal.steps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for step in plan.steps {
            guard let before = shown[step.id] else { edits.added += 1; continue }
            if before.agent != step.agent { edits.agents += 1 } else if before.chosenModel != step.chosenModel { edits.models += 1 }
            if before.title != step.title || before.assignment != step.assignment
                || before.completionCondition != step.completionCondition { edits.rewritten += 1 }
        }
        let kept = Set(plan.steps.map(\.id))
        edits.removed = proposal.steps.filter { !kept.contains($0.id) }.count
        return edits
    }

    /// Takes how the steps of `runs` went into the records of their plans. True when something changed.
    @discardableResult
    mutating func noteResults(of runs: [CockpitRun]) -> Bool {
        var changed = false
        for run in runs {
            guard let index = records.firstIndex(where: { $0.id == run.plan.id }) else { continue }
            for position in records[index].steps.indices {
                let stepID = records[index].steps[position].id
                guard let result = Self.result(of: stepID, in: run), records[index].steps[position].result != result else { continue }
                records[index].steps[position].result = result
                changed = true
            }
        }
        return changed
    }

    private static func result(of stepID: UUID, in run: CockpitRun) -> CockpitChoiceResult? {
        guard let record = run.steps.first(where: { $0.stepID == stepID }) else { return nil }
        switch record.status {
        case .failed: return .failed
        case .passed: return run.allResults.filter { $0.stepID == stepID }.count > 1 ? .retried : .atOnce
        case .waiting, .running, .interrupted, .skipped: return nil
        }
    }

    // MARK: The person's own rules

    /// Sets the rule for `key` as the person's own: `to` is one choice, or several to take in turn. It applies at once.
    mutating func setRule(_ key: CockpitModelRule.Key, to: [CockpitAssignment], on: Bool = true) {
        var turns: [CockpitAssignment] = []
        for choice in to where !turns.contains(choice) && turns.count < Self.turnLimit { turns.append(choice) }
        guard !turns.isEmpty else { return }
        if let index = own.firstIndex(where: { $0.key == key }) {
            own[index].to = turns
            own[index].isOn = on
            own[index].turn %= turns.count
        } else {
            own.append(OwnRule(key: key, to: turns, isOn: on))
        }
    }

    /// Forgets a rule. The person's own one is removed, and what was learned for its key shows again; a learned one loses the
    /// choices it was counted from.
    mutating func forget(_ rule: CockpitModelRule) {
        if rule.origin == .own {
            own.removeAll { $0.key == rule.key }
            return
        }
        for index in records.indices {
            records[index].steps.removeAll { step in
                step.nature == rule.key.nature && rule.to.contains(step.approved) && (rule.key.from == nil || step.proposed == rule.key.from)
            }
        }
    }

    // MARK: Rules

    /// What was counted for one key over the latest plans that have such a step.
    private struct Count {
        struct Choice {
            var assignment: CockpitAssignment
            var steps: Int
            var plans: Int
        }

        /// The choices made, the most frequent first; of two made equally often, the one of the later plan.
        var choices: [Choice]
        var of: Int

        var top: Choice { choices[0] }
        var isStable: Bool { top.plans >= CockpitModelChoices.plansNeeded && top.steps * 3 >= of * 2 }

        /// The choices the person spreads such steps over, when no single one is stable: each made in enough plans, and
        /// together on two thirds of the steps.
        var spread: [Choice]? {
            guard !isStable else { return nil }
            let repeated = Array(choices.filter { $0.plans >= CockpitModelChoices.plansNeeded }.prefix(CockpitModelChoices.turnLimit))
            guard repeated.count > 1, repeated.reduce(0, { $0 + $1.steps }) * 3 >= of * 2 else { return nil }
            return repeated
        }

        /// The steps and plans that got one of `assignments`.
        func held(_ assignments: [CockpitAssignment]) -> (steps: Int, plans: Int) {
            let matching = choices.filter { assignments.contains($0.assignment) }
            return (matching.reduce(0) { $0 + $1.steps }, matching.map(\.plans).max() ?? 0)
        }
    }

    /// The count for `nature` (and the exact proposal `from`, when given).
    private func count(_ nature: CockpitStepNature, from: CockpitAssignment?) -> Count? {
        var perPlan: [[CockpitAssignment]] = []
        for record in records.reversed() where perPlan.count < Self.window {
            let chosen = record.steps.filter { $0.nature == nature && (from == nil || $0.proposed == from) }.map(\.approved)
            if !chosen.isEmpty { perPlan.append(chosen) }
        }
        // The latest plan comes first, and the sort is stable.
        let all = perPlan.flatMap { $0 }
        var choices: [Count.Choice] = []
        for assignment in all where !choices.contains(where: { $0.assignment == assignment }) {
            choices.append(Count.Choice(assignment: assignment, steps: all.filter { $0 == assignment }.count,
                                        plans: perPlan.filter { $0.contains(assignment) }.count))
        }
        guard !choices.isEmpty else { return nil }
        var ordered: [Count.Choice] = []
        for choice in choices {
            let index = ordered.firstIndex { $0.steps < choice.steps } ?? ordered.count
            ordered.insert(choice, at: index)
        }
        return Count(choices: ordered, of: all.count)
    }

    private func results(of to: [CockpitAssignment], nature: CockpitStepNature) -> CockpitModelRule.Results {
        var results = CockpitModelRule.Results()
        for step in records.flatMap(\.steps) where step.nature == nature && to.contains(step.approved) {
            switch step.result {
            case .atOnce: results.atOnce += 1
            case .retried: results.retried += 1
            case .failed: results.failed += 1
            case nil: break
            }
        }
        return results
    }

    private static func isOffered(_ assignment: CockpitAssignment, in offer: CockpitOffer?) -> Bool {
        guard let offer else { return true }
        guard let models = offer[assignment.agent] else { return false }
        return assignment.usesDefaultModel || models.contains(assignment.model)
    }

    /// The rules, the person's own first, then the learned ones by nature. `offer` is what can be chosen now; nil when it is not
    /// known yet, and then no rule is called unavailable.
    func rules(offer: CockpitOffer? = nil) -> [CockpitModelRule] {
        var rules: [CockpitModelRule] = own.map { entry in
            let counted = count(entry.key.nature, from: entry.key.from)
            let held = counted?.held(entry.to)
            let offered = entry.to.contains { Self.isOffered($0, in: offer) }
            return CockpitModelRule(key: entry.key, to: entry.to, origin: .own, state: !entry.isOn ? .off : offered ? .applied : .unavailable,
                                    held: held?.steps ?? 0, of: counted?.of ?? 0, plans: held?.plans ?? 0,
                                    results: results(of: entry.to, nature: entry.key.nature))
        }
        let ownKeys = Set(own.map(\.key))
        let steps = records.flatMap(\.steps)
        var natures: [CockpitStepNature] = []
        for step in steps where !natures.contains(step.nature) { natures.append(step.nature) }
        for nature in natures {
            // What the person usually puts on a step of this nature, whatever was proposed. A rule of the person's own for the
            // nature covers the same replacement of one proposal, also while it is off: switching it off must not bring that
            // replacement back under another row.
            let generalKey = CockpitModelRule.Key(nature: nature, from: nil)
            var covered = own.first { $0.key == generalKey }?.to ?? []
            if !ownKeys.contains(generalKey), let counted = count(nature, from: nil) {
                if counted.isStable {
                    rules.append(learned(generalKey, counted, offer: offer))
                    covered = [counted.top.assignment]
                } else if let spread = counted.spread {
                    let turns = spread.map(\.assignment)
                    let held = counted.held(turns)
                    rules.append(CockpitModelRule(key: generalKey, to: turns, origin: .learned,
                                                  state: turns.contains { Self.isOffered($0, in: offer) } ? .suggested : .unavailable,
                                                  held: held.steps, of: counted.of, plans: held.plans, results: results(of: turns, nature: nature)))
                }
            }
            // What the person does with one exact proposal: listed when it is a replacement the general rule does not make already.
            var proposals: [CockpitAssignment] = []
            for step in steps where step.nature == nature {
                if let proposed = step.proposed, !proposals.contains(proposed) { proposals.append(proposed) }
            }
            for proposed in proposals {
                let key = CockpitModelRule.Key(nature: nature, from: proposed)
                guard !ownKeys.contains(key), let counted = count(nature, from: proposed), counted.top.assignment != proposed,
                      !covered.contains(counted.top.assignment) else { continue }
                rules.append(learned(key, counted, offer: offer))
            }
        }
        return rules
    }

    private func learned(_ key: CockpitModelRule.Key, _ counted: Count, offer: CockpitOffer?) -> CockpitModelRule {
        let top = counted.top
        let results = results(of: [top.assignment], nature: key.nature)
        let state: CockpitModelRule.State
        if !counted.isStable { state = .seen }
        else if !Self.isOffered(top.assignment, in: offer) { state = .unavailable }
        else if results.mostlyFailed { state = .heldBack }
        else { state = .applied }
        return CockpitModelRule(key: key, to: [top.assignment], origin: .learned, state: state,
                                held: top.steps, of: counted.of, plans: top.plans, results: results)
    }

    // MARK: Applying

    /// The rule that decides a step of `nature` proposed as `proposed`; nil when the proposal stays. The exact proposal is looked
    /// at first: a rule for it wins, and a proposal the person keeps as it is stays, whatever the general rule says.
    private func rule(for nature: CockpitStepNature, proposed: CockpitAssignment, among rules: [CockpitModelRule]) -> CockpitModelRule? {
        let exact = CockpitModelRule.Key(nature: nature, from: proposed)
        if let rule = rules.first(where: { $0.key == exact }) {
            if rule.applies { return rule }
            // A rule of the person's own for this proposal that does not apply: the general rule is not asked in its place.
            if rule.origin == .own { return nil }
        } else if let counted = count(nature, from: proposed), counted.top.assignment == proposed, counted.isStable {
            return nil
        }
        return rules.first { $0.key == CockpitModelRule.Key(nature: nature, from: nil) && $0.applies }
    }

    /// Applies the rules to a plan the planner just proposed and returns what was put on screen. The steps a rule with several
    /// choices decides get them in turn, starting where the last approved plan stopped. A replacement that would make the plan
    /// invalid is left out. `origins` names the steps that came back unchanged from a refinement, with who the planner had
    /// proposed for them at first: they keep what the person put there, and no rule touches them.
    @discardableResult
    func apply(to plan: inout CockpitPlan, offer: CockpitOffer, origins: [UUID: CockpitAssignment] = [:]) -> CockpitProposal {
        let rules = rules(offer: offer)
        var changes: [CockpitProposal.Change] = []
        var given: [CockpitModelRule.Key: Int] = [:]
        for step in plan.steps {
            let proposed = CockpitAssignment(step)
            if let origin = origins[step.id] {
                if origin != proposed { changes.append(.init(stepID: step.id, planner: origin, shown: proposed, byRule: false)) }
                continue
            }
            guard let nature = step.nature, let rule = rule(for: nature, proposed: proposed, among: rules) else { continue }
            let turns = rule.to.filter { Self.isOffered($0, in: offer) }
            guard !turns.isEmpty else { continue }
            let turn = (own.first { $0.key == rule.key }?.turn ?? 0) + given[rule.key, default: 0]
            given[rule.key, default: 0] += 1
            let chosen = turns[turn % turns.count]
            guard chosen != proposed else { continue }
            var changed = plan
            changed.setAgent(chosen.agent, forStep: step.id)
            changed.setModel(chosen.model, forStep: step.id)
            changed.normalizeGroups()
            guard changed.problems.count <= plan.problems.count else { continue }
            plan = changed
            changes.append(.init(stepID: step.id, planner: proposed, shown: chosen, byRule: true))
        }
        return CockpitProposal(planID: plan.id, steps: plan.steps, changes: changes)
    }

    // MARK: What the planner is told, and what the person is shown

    /// A choice with the steps it was made on.
    struct Counted: Equatable, Sendable {
        var assignment: CockpitAssignment
        var steps: Int
    }

    /// What the person usually puts on the steps of one category.
    struct Usual: Equatable, Sendable {
        var category: UsageWork
        var choices: [Counted]
    }

    /// The person's usual choices for the steps the planner writes, by category: at most three for each, the most frequent
    /// first, counted over the latest plans that have such a step and limited to what is offered now.
    func usualChoices(offer: CockpitOffer) -> [Usual] {
        var usual: [Usual] = []
        for category in UsageWork.planned {
            var chosen: [CockpitAssignment] = []
            var plans = 0
            for record in records.reversed() where plans < Self.window {
                let steps = record.steps.filter { $0.nature == .planned(category) }.map(\.approved)
                if !steps.isEmpty { chosen += steps; plans += 1 }
            }
            let offered = chosen.filter { Self.isOffered($0, in: offer) }
            var counted: [Counted] = []
            for choice in offered where !counted.contains(where: { $0.assignment == choice }) {
                counted.append(Counted(assignment: choice, steps: offered.filter { $0 == choice }.count))
            }
            // A stable sort: of two choices made equally often the later one stays first.
            counted.sort { $0.steps > $1.steps }
            if !counted.isEmpty { usual.append(Usual(category: category, choices: Array(counted.prefix(3)))) }
        }
        return usual
    }

    /// What the person changed in their latest plans that had a proposal to compare with.
    struct Habits: Equatable {
        var plans = 0
        var asProposed = 0
        var models = 0
        var agents = 0
        var rewritten = 0
        var removed = 0
        var added = 0
    }

    func habits(latest limit: Int = 10) -> Habits {
        var habits = Habits()
        for edits in records.suffix(limit).compactMap(\.edits) {
            habits.plans += 1
            if edits.isEmpty { habits.asProposed += 1 }
            if edits.models > 0 { habits.models += 1 }
            if edits.agents > 0 { habits.agents += 1 }
            if edits.rewritten > 0 { habits.rewritten += 1 }
            if edits.removed > 0 { habits.removed += 1 }
            if edits.added > 0 { habits.added += 1 }
        }
        return habits
    }
}
