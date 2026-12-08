import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

struct CockpitCriterionResult: Codable, Equatable, Sendable {
    var criterion: String
    var met: Bool
    var evidence: String
}
struct CockpitProgress: Codable, Equatable, Sendable {
    var passNumber: Int
    var activity: String
    var scenarioCoverage: [String]
    var bugs: [String]
    var fixes: [String]
    var latestChange: String
    var blockers: [String]
    var buildLogPath: String?
    var criteriaResults: [CockpitCriterionResult]? = nil
    /// Earlier recorded step failures or bug IDs explicitly verified resolved during verification (REQ-005, DEC-030).
    var resolvedFailures: [String]? = nil
}

enum CockpitOutcome: Equatable {
    case success, blocked, unverified

    static func evaluate(criteria: [String], progress: CockpitProgress?) -> CockpitOutcome {
        guard let progress else { return .unverified }
        if !progress.blockers.isEmpty || progress.criteriaResults?.contains(where: { !$0.met }) == true { return .blocked }
        guard let results = progress.criteriaResults, !criteria.isEmpty, results.count == criteria.count,
              Set(results.map(\.criterion)) == Set(criteria), Set(criteria).count == criteria.count,
              results.allSatisfy({ $0.met && !$0.evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return .unverified }
        return .success
    }
}

// The reviewed plan is a value: approval is tied to its complete contents, including a production QA plan.
struct CockpitControls: Codable, Equatable {
    var createScenarios = false
    var checks = ""
    var fileBugs = true
    var fixBugs = false
    var build = false
    var deployment = "Disabled"
    /// Whether the Copilot answers the questions the step agents ask (`CockpitSupervisor`). Runs saved before it existed get it on.
    var supervisor = true
    /// How long the run's agents may work in total, in minutes; nil means no limit.
    var timeLimitMinutes: Int?
    /// How many fix cycles the run may use; nil means no limit.
    var fixCycleLimit: Int?
    /// Who answers the step agents' questions: an agent's display name (`CLITool.displayName`) and one of its models.
    /// nil means the project's own assistant and model. Runs saved before the choice existed have neither.
    var supervisorAgent: String?
    var supervisorModel: String?
    /// Whether a step's agent may delegate independent work to its own subagents where its launch profile supports it (REQ-002).
    /// A new plan starts with it on (`newPlan`); controls that cannot be read and plans saved before it existed have it off and
    /// encode as before.
    var allowDelegation = false
    /// Whether adjacent independent steps that only inspect may run at the same time, as the planner groups them
    /// (cockpit-runs-independent-plan-steps-side-by-side REQ-007). On in a new plan, off in controls that cannot be read and in plans
    /// saved before it existed, which encode as before.
    var parallelSteps = false

    init() {}

    /// The controls a new plan starts with, a feature draft's or a goal of the person's own: delegation on where the agent supports
    /// it (DEC-033, DEC-038) and independent steps side by side (REQ-007); the person can switch either off before approving.
    static var newPlan: CockpitControls {
        var controls = CockpitControls()
        controls.allowDelegation = true
        controls.parallelSteps = true
        return controls
    }

    /// The controls as a step carries them (JSON text). Controls that cannot be read are replaced by the defaults, which are the
    /// restrictive ones, and the failure is logged.
    init(storedJSON text: String) {
        self = StoredJSON.decode(CockpitControls.self, from: Data(text.utf8), owner: "cockpit controls") ?? CockpitControls()
    }

    /// Runs saved before the limits were enforced hold free text ("2h", "3") and a budget limit that no longer exists.
    /// Text that is not a clear amount is read as "no limit"; unknown keys are ignored.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        createScenarios = try container.decodeIfPresent(Bool.self, forKey: .createScenarios) ?? false
        checks = try container.decodeIfPresent(String.self, forKey: .checks) ?? ""
        fileBugs = try container.decodeIfPresent(Bool.self, forKey: .fileBugs) ?? true
        fixBugs = try container.decodeIfPresent(Bool.self, forKey: .fixBugs) ?? false
        build = try container.decodeIfPresent(Bool.self, forKey: .build) ?? false
        deployment = try container.decodeIfPresent(String.self, forKey: .deployment) ?? "Disabled"
        supervisor = try container.decodeIfPresent(Bool.self, forKey: .supervisor) ?? true
        allowDelegation = try container.decodeIfPresent(Bool.self, forKey: .allowDelegation) ?? false
        parallelSteps = try container.decodeIfPresent(Bool.self, forKey: .parallelSteps) ?? false
        supervisorAgent = Self.chosen(try container.decodeIfPresent(String.self, forKey: .supervisorAgent))
        supervisorModel = Self.chosen(try container.decodeIfPresent(String.self, forKey: .supervisorModel))
        if let minutes = try container.decodeIfPresent(Int.self, forKey: .timeLimitMinutes) {
            timeLimitMinutes = minutes > 0 ? minutes : nil
        } else if let text = try container.decodeIfPresent(String.self, forKey: .timeLimit) {
            timeLimitMinutes = Self.minutes(in: text)
        }
        if let count = try? container.decodeIfPresent(Int.self, forKey: .fixCycleLimit) {
            fixCycleLimit = count > 0 ? count : nil
        } else if let text = try? container.decodeIfPresent(String.self, forKey: .fixCycleLimit) {
            fixCycleLimit = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0 > 0 ? $0 : nil }
        }
    }

    private enum Key: String, CodingKey {
        case createScenarios, checks, fileBugs, fixBugs, build, deployment, supervisor, supervisorAgent, supervisorModel, timeLimitMinutes, fixCycleLimit, allowDelegation
        case parallelSteps
        /// Only read, from runs saved with a free-text time limit.
        case timeLimit
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        try container.encode(createScenarios, forKey: .createScenarios)
        try container.encode(checks, forKey: .checks)
        try container.encode(fileBugs, forKey: .fileBugs)
        try container.encode(fixBugs, forKey: .fixBugs)
        try container.encode(build, forKey: .build)
        try container.encode(deployment, forKey: .deployment)
        try container.encode(supervisor, forKey: .supervisor)
        try container.encodeIfPresent(Self.chosen(supervisorAgent), forKey: .supervisorAgent)
        try container.encodeIfPresent(Self.chosen(supervisorModel), forKey: .supervisorModel)
        try container.encodeIfPresent(timeLimitMinutes, forKey: .timeLimitMinutes)
        try container.encodeIfPresent(fixCycleLimit, forKey: .fixCycleLimit)
        if allowDelegation { try container.encode(true, forKey: .allowDelegation) }
        if parallelSteps { try container.encode(true, forKey: .parallelSteps) }
    }

    /// An empty choice is no choice: the same value everywhere, so a plan that never chose encodes exactly as before.
    private static func chosen(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    /// Whether the steps the planner chose may no longer fit: what the planner was told differs. The limits and the supervisor are applied
    /// by MarkView while the plan runs and change no step.
    func affectsSteps(comparedTo other: CockpitControls) -> Bool {
        createScenarios != other.createScenarios || checks != other.checks || fileBugs != other.fileBugs
            || fixBugs != other.fixBugs || build != other.build || deployment != other.deployment || allowDelegation != other.allowDelegation
            || parallelSteps != other.parallelSteps
    }

    /// "90", "90 min", "2h", "1h30m", "1.5 hours": the minutes they name, or nil when the text is not just an amount of time.
    static func minutes(in text: String) -> Int? {
        let value = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              let pattern = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*(hours?|hrs?|h|minutes?|mins?|m)?"#) else { return nil }
        let whole = NSRange(value.startIndex..., in: value)
        var total = 0.0, covered = 0
        for match in pattern.matches(in: value, range: whole) {
            guard let numberRange = Range(match.range(at: 1), in: value), let number = Double(value[numberRange]) else { return nil }
            let unit = Range(match.range(at: 2), in: value).map { String(value[$0]) } ?? "m"
            total += unit.hasPrefix("h") ? number * 60 : number
            covered += match.range.length
        }
        // Whatever the amounts do not cover must be only separators ("1h and 30m", "1h, 30m").
        let rest = value.replacingOccurrences(of: #"(\d+(?:\.\d+)?)\s*(hours?|hrs?|h|minutes?|mins?|m)?"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "and", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,;+"))
        guard covered > 0, rest.isEmpty else { return nil }
        let minutes = Int(total.rounded())
        return minutes > 0 ? minutes : nil
    }
}

struct CockpitProductionQA: Codable, Equatable {
    var exactPlan: String
    var dataChangingActions: [String]
}

/// A value shown to the person and bound to one exact QA plan and target.
struct CockpitQAReview: Codable, Equatable {
    var scenarioID: String
    var targetID: String
    var fingerprint: String
    var production: Bool
    var exactPlan: String
    var dataChangingActions: [String]
    var productionConfirmationRequired: Bool = false

    /// True when both reviews describe the same approved executable QA plan (scenario, target, executable fingerprint,
    /// production mode, and data-changing confirmations), ignoring non-executable metadata like cached summaries or timestamps.
    func matchesApprovedExecutablePlan(_ other: CockpitQAReview) -> Bool {
        scenarioID == other.scenarioID
            && targetID == other.targetID
            && fingerprint == other.fingerprint
            && production == other.production
            && dataChangingActions == other.dataChangingActions
            && productionConfirmationRequired == other.productionConfirmationRequired
    }
}

/// A bounded recovery step authorized by the approved plan when a prerequisite check fails.
/// Cockpit attempts it at most `boundedAttempts` times, reruns the prerequisite after each passing recovery,
/// and pauses for the person if the blocker persists.
struct CockpitStepRecovery: Codable, Equatable, Sendable {
    static let maxAllowedAttempts = 3

    var assignment: String
    var maxAttempts: Int = 1
    /// Optional distinct alternate recovery strategies when the first remedy fails and new evidence supports another (REQ-002).
    var alternateAssignments: [String]? = nil

    var trimmedAssignment: String { assignment.trimmingCharacters(in: .whitespacesAndNewlines) }
    var boundedAttempts: Int { min(max(1, maxAttempts), Self.maxAllowedAttempts) }
    var isConfigured: Bool { !trimmedAssignment.isEmpty }

    /// The repair of a failed CI prerequisite (BUG-129): diagnose the checks, repair the branch, push, so the prerequisite can be
    /// checked again. `branch` is the managed run's feature branch; a direct plan works on the branch the checkout is on.
    static func ciRepair(branch: String?) -> CockpitStepRecovery {
        let on = branch.map { "the branch \($0)" } ?? "the current feature branch"
        return CockpitStepRecovery(assignment: """
            The pull request's CI did not pass. Read the failure in priorResults, then diagnose the checks with the GitHub CLI \
            (gh pr checks, gh run view --log-failed). If a check failed, find its cause and repair it with a minimal change on \(on), \
            never on the default branch; commit and push, and say which commit now heads the pull request. If a check is only pending, \
            wait for it. If the pull request has no checks at all, confirm that (no workflow files, gh workflow list is empty, a few \
            minutes since the last push) and report it as the blocker; add a minimal workflow that runs the project's own build and tests \
            only when the goal covers providing CI. Do not merge, force-push or change branch protection. If the repair needs something \
            the controls or your access do not allow, change nothing and report in neededInput the exact control or permission.
            """, maxAttempts: 2)
    }
}

extension CockpitStep {
    /// A prerequisite whose pass condition is the pull request's CI (BUG-129): the step Cockpit repairs and checks again instead of
    /// handing the run back at its first failure. A managed run's CI step is known by its kind; any other plan is read from the step's
    /// own words (title and completion condition, in the language of the goal): the CI token and a pass or green outcome decide.
    var verifiesCI: Bool {
        guard isPrerequisite else { return false }
        if kind == .checks { return true }
        let text = (title + " " + completionCondition).lowercased()
        let words = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let subject = words.contains("ci")
            || ["continuous integration", "github actions", "status check", "pull request check", "pipeline"].contains { text.contains($0) }
        return subject && ["green", "pass", "succe", "успеш", "зелен", "зелён", "прош"].contains { text.contains($0) }
    }
}

struct CockpitStep: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var title: String
    var agent: String
    var assignment: String
    var completionCondition: String
    var isPrerequisite: Bool = false
    /// An existing scenario this step will run through MarkView's QA gate, if any.
    var qaScenarioID: String? = nil
    /// The model the step's agent runs with: one of `AIAssistantPreferences.modelOptions(for:)`'s ids. nil or empty means the
    /// project's chosen model for that agent, or the agent's own default. Runs saved before the choice existed have none.
    var model: String? = nil
    /// What the step is for in a managed implementation run (`CockpitManagedRun`); nil in other plans, whose saved JSON keeps no key.
    var kind: CockpitStepKind? = nil
    /// The Definition of Done item the step delivers, in a managed run.
    var doneItem: String? = nil
    /// The item is set to "Ask me": the step waits for the person's approval before it acts.
    var asksFirst: Bool? = nil
    /// The agent may hand independent parts of the step to its own subagents (REQ-002), when the controls allow delegation.
    var delegate: Bool? = nil
    /// Optional bounded recovery authorized for a failed prerequisite; nil when none is configured (omitted from JSON).
    var recovery: CockpitStepRecovery? = nil
    /// The label of the steps this one runs at the same time with: adjacent steps with the same label form one group
    /// (`CockpitPlan.group(containing:)`). nil for a step that runs on its own, and in plans saved before groups existed, whose
    /// JSON keeps no key.
    var parallelGroup: String? = nil
    /// Optional prerequisites this step requires before launch (unavailable approvals, accounts, environments, evidence, tools) (REQ-001).
    var prerequisites: [CockpitStepPrerequisite]? = nil
    /// Optional step IDs this step explicitly depends on (REQ-002).
    var dependsOn: [UUID]? = nil
    /// True when this step was added with explicit owner approval to perform a new write action after final verification (DEC-038).
    /// nil on all normal steps (omitted from JSON so existing plan fingerprints are unchanged).
    var ownerApprovedWrite: Bool? = nil

    /// `parallelGroup` with an empty label read as none.
    var groupLabel: String? {
        guard let value = parallelGroup?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    /// `model` with an empty choice read as no choice.
    var chosenModel: String? {
        guard let value = model?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}

/// Small text helpers shared by the Cockpit's models and views.
enum CockpitText {
    /// The first non-empty line of `text`, trimmed; empty when there is none.
    static func firstLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
    }
}

struct CockpitPlan: Codable, Equatable {
    var id: UUID = UUID()
    var goal: String
    /// The assistant's own name for this flow, chosen when it wrote the plan. nil on plans saved before it existed: the key is then
    /// left out of the saved JSON, which keeps the fingerprint of every such plan as it was.
    var title: String? = nil
    var controls: CockpitControls
    var scenarios: [String]
    var steps: [CockpitStep]
    var successCriteria: [String]
    var unavailableOutcomes: [String]
    var alternatives: [String]
    var productionQA: CockpitProductionQA?
    var qaReviews: [CockpitQAReview]? = nil
    /// The feature a managed implementation run delivers; nil for every other plan.
    var feature: CockpitFeatureContext? = nil

    /// What names this flow on screen and in notifications: the assistant's title, or the first line of the goal when there is none.
    var displayTitle: String {
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { return title }
        return CockpitText.firstLine(goal)
    }

    /// How the agent of step `id` hands independent parts of the step to subagents of its own, in the words it is told: in every plan,
    /// managed or not, when the step is marked for delegation, the person allowed delegation and the agent has a mechanism (DEC-013,
    /// DEC-033); nil otherwise.
    func delegation(forStep id: String) -> String? {
        guard controls.allowDelegation, let step = steps.first(where: { $0.id.uuidString == id }), step.delegate == true else { return nil }
        return CLITool.allCases.first { $0.displayName == step.agent }?.provider.parallelWork?.mechanism
    }

    /// Earlier steps are skipped, so their QA must not appear as production work in this approval.
    func selectingStart(_ index: Int) -> CockpitPlan? {
        guard steps.indices.contains(index) else { return nil }
        var copy = self
        let remaining = Set(steps.dropFirst(index).compactMap(\.qaScenarioID))
        for prior in 0..<index { copy.steps[prior].qaScenarioID = nil }
        copy.scenarios = scenarios.filter { remaining.contains($0) }
        copy.qaReviews = nil
        copy.productionQA = nil
        return copy
    }

    /// Why the plan cannot be approved, and which step each reason belongs to (nil: the plan as a whole).
    struct Blocker: Equatable {
        var stepID: UUID?
        var message: String
    }

    /// What is missing in the plan itself, whatever the QA environments chosen or the person's confirmations.
    var structuralBlockers: [Blocker] {
        var result: [Blocker] = []
        func empty(_ value: String) -> Bool { value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if empty(goal) { result.append(Blocker(stepID: nil, message: "A goal is required.")) }
        if steps.isEmpty { result.append(Blocker(stepID: nil, message: "At least one step is required.")) }
        if Set(steps.map(\.id)).count != steps.count { result.append(Blocker(stepID: nil, message: "Step identifiers must be unique.")) }
        for (index, step) in steps.enumerated() {
            if empty(step.title) || empty(step.agent) || empty(step.assignment) || empty(step.completionCondition) {
                result.append(Blocker(stepID: step.id, message: "Step \(index + 1) needs a title, agent, assignment and completion condition."))
            }
            if let recovery = step.recovery {
                if !step.isPrerequisite {
                    result.append(Blocker(stepID: step.id, message: "Step \(index + 1) can use automatic recovery only when marked as a prerequisite."))
                } else if empty(recovery.assignment) || !(1...CockpitStepRecovery.maxAllowedAttempts).contains(recovery.maxAttempts) {
                    result.append(Blocker(stepID: step.id, message: "Step \(index + 1) recovery needs an assignment and 1 to \(CockpitStepRecovery.maxAllowedAttempts) attempts."))
                }
            }
        }
        if successCriteria.isEmpty || successCriteria.contains(where: empty) { result.append(Blocker(stepID: nil, message: "Explicit success criteria are required.")) }
        if let qa = productionQA, empty(qa.exactPlan) || qa.dataChangingActions.contains(where: empty) {
            result.append(Blocker(stepID: nil, message: "Production QA needs the exact plan and data-changing actions."))
        }
        return result
    }

    var problems: [String] { structuralBlockers.map(\.message) }

    /// Whether Cockpit may change source to repair a failing step: the controls (as the person's levers leave them) allow fixing, or
    /// the plan is a managed run, whose CI repair writes by decision (agent-aware-implementation-runs DEC-037).
    func allowsRepair(by cuts: CockpitLiveSwitches = CockpitLiveSwitches()) -> Bool { feature != nil || controls.narrowed(by: cuts).fixBugs }

    /// What the person should know before approving, without it blocking approval: a CI step Cockpit cannot repair, or would not retry.
    var advisories: [String] {
        steps.enumerated().compactMap { index, step in
            guard step.verifiesCI else { return nil }
            if !allowsRepair() {
                return "Step \(index + 1) verifies CI, but Fix bugs is off: Cockpit cannot repair a failing check and will stop at this step. "
                    + "Turn on Fix bugs to allow repairs on the branch."
            }
            if step.recovery?.isConfigured != true {
                return "Step \(index + 1) verifies CI without recovery: the run stops at its first failure. Turn on bounded recovery for this step."
            }
            return nil
        }
    }

    /// Everything that keeps `CockpitApproval` from existing for this plan, in the order the checks run. `CockpitApproval`
    /// is created only when this is empty, so the screen can say why instead of leaving a button grey.
    func approvalBlockers(productionConfirmed: Bool) -> [Blocker] {
        let structural = structuralBlockers
        guard structural.isEmpty else { return structural }
        if let feature, !feature.conflicts.isEmpty, !feature.conflictsAcknowledged {
            return feature.conflicts.map {
                Blocker(stepID: nil, message: $0.message + " Change the checklist in Build, or acknowledge that this run delivers only what the checklist asks.")
            }
        }
        guard Set(steps.compactMap(\.qaScenarioID)) == Set(scenarios) else {
            return [Blocker(stepID: nil, message: "Each selected QA scenario must be assigned to a step.")]
        }
        guard scenarios.isEmpty || steps.last?.qaScenarioID == nil else {
            return [Blocker(stepID: steps.last?.id, message: "QA must be followed by a final verification step.")]
        }
        if scenarios.isEmpty, qaReviews?.isEmpty == false {
            return [Blocker(stepID: nil, message: "The plan carries a QA review for a scenario it does not run.")]
        }
        if !scenarios.isEmpty {
            guard let reviews = qaReviews, reviews.count == scenarios.count,
                  Set(reviews.map(\.scenarioID)) == Set(scenarios), Set(scenarios).count == scenarios.count,
                  reviews.allSatisfy({ !$0.fingerprint.isEmpty && !$0.exactPlan.isEmpty && !$0.targetID.isEmpty }) else {
                return [Blocker(stepID: nil, message: "Choose an environment for each QA scenario and review its exact plan.")]
            }
            let production = reviews.filter(\.production)
            if production.contains(where: \.productionConfirmationRequired) && !productionConfirmed {
                return [Blocker(stepID: nil, message: "Production QA needs your confirmation of the data-changing actions.")]
            }
            if !production.isEmpty,
               productionQA != CockpitProductionQA(exactPlan: production.map(\.exactPlan).joined(separator: "\n\n"),
                                                   dataChangingActions: production.flatMap(\.dataChangingActions)) {
                return [Blocker(stepID: nil, message: "The production QA plan does not match the reviewed scenarios.")]
            }
        }
        if let qa = productionQA, !qa.dataChangingActions.isEmpty, !productionConfirmed {
            return [Blocker(stepID: nil, message: "Production QA needs your confirmation of the data-changing actions.")]
        }
        return []
    }

    // MARK: Editing
    //
    // The person edits the plan step by step. Every helper keeps the plan's own rules: the QA scenarios the plan lists are exactly
    // the ones its steps name, once each, in step order; the values derived from a review (`qaReviews`, `productionQA`) are dropped,
    // and `CockpitSession.preparedPlan` builds them again.

    /// Makes `scenarios` equal to the QA scenarios the steps name.
    mutating func normalizeScenarios() {
        var seen = Set<String>()
        scenarios = steps.compactMap(\.qaScenarioID).filter { seen.insert($0).inserted }
        qaReviews = nil
        productionQA = nil
    }

    /// Moves a step by `offset` places; false when it would leave the plan.
    @discardableResult mutating func moveStep(at index: Int, by offset: Int) -> Bool {
        let target = index + offset
        guard steps.indices.contains(index), steps.indices.contains(target), offset != 0 else { return false }
        steps.swapAt(index, target)
        normalizeScenarios()
        normalizeGroups()
        return true
    }

    /// Puts `step` at `index` (the end when it is past it).
    mutating func insertStep(_ step: CockpitStep, at index: Int) {
        steps.insert(step, at: min(max(0, index), steps.count))
        normalizeScenarios()
        normalizeGroups()
    }

    /// A copy of the step just after it, or just after its group, with its own identifier. The copy runs no QA scenario (a scenario is
    /// run by one step) and runs on its own, so the group it came from stays as it was.
    @discardableResult mutating func duplicateStep(at index: Int) -> UUID? {
        guard steps.indices.contains(index) else { return nil }
        var copy = steps[index]
        copy.id = UUID()
        copy.qaScenarioID = nil
        copy.isPrerequisite = false
        copy.recovery = nil
        copy.parallelGroup = nil
        copy.ownerApprovedWrite = nil
        steps.insert(copy, at: group(containing: index).upperBound)
        normalizeScenarios()
        normalizeGroups()
        return copy.id
    }

    @discardableResult mutating func removeStep(at index: Int) -> Bool {
        guard steps.indices.contains(index) else { return false }
        steps.remove(at: index)
        normalizeScenarios()
        normalizeGroups()
        return true
    }

    /// The person takes a step out of its group (REQ-002): it runs on its own, just after the members it ran with, so they stay
    /// adjacent; a group left with one member is no longer a group.
    mutating func ungroupStep(_ id: UUID) {
        guard let index = steps.firstIndex(where: { $0.id == id }), steps[index].groupLabel != nil else { return }
        let end = group(containing: index).upperBound
        var step = steps.remove(at: index)
        step.parallelGroup = nil
        steps.insert(step, at: end - 1)
        normalizeScenarios()
        normalizeGroups()
    }

    /// Sets a step's agent. The model belongs to an agent, so it is cleared when the agent changes.
    mutating func setAgent(_ agent: String, forStep id: UUID) {
        guard let index = steps.firstIndex(where: { $0.id == id }), steps[index].agent != agent else { return }
        steps[index].agent = agent
        steps[index].model = nil
    }

    /// Sets a step's model; an empty one means the default.
    mutating func setModel(_ model: String?, forStep id: UUID) {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        let value = model?.trimmingCharacters(in: .whitespacesAndNewlines)
        steps[index].model = (value?.isEmpty ?? true) ? nil : value
    }
}

// MARK: Steps that run at the same time

extension CockpitPlan {
    /// The most steps one group runs at the same time, as many as the side-by-side one-shot runs (`CLICompletion.sideBySide`).
    static let groupLimit = CLICompletion.sideBySide

    /// The steps that run at the same time as step `index`, its own group (DEC-001): the adjacent steps with its label when they may run
    /// together, or `index` alone. Out of range gives an empty range.
    func group(containing index: Int) -> Range<Int> {
        guard steps.indices.contains(index) else { return index..<index }
        guard controls.parallelSteps, let label = steps[index].groupLabel else { return index..<(index + 1) }
        var start = index, end = index + 1
        while start > 0, steps[start - 1].groupLabel == label { start -= 1 }
        while end < steps.count, steps[end].groupLabel == label { end += 1 }
        return mayRunTogether(start..<end) ? start..<end : index..<(index + 1)
    }

    /// Every group of the plan, in plan order: what the approval covers of the steps that run together.
    var parallelGroups: [Range<Int>] {
        var groups: [Range<Int>] = []
        var index = 0
        while index < steps.count {
            let whole = group(containing: index)
            if whole.count > 1 { groups.append(whole) }
            index = max(whole.upperBound, index + 1)
        }
        return groups
    }

    /// The steps that start together when the run reaches step `index`: from `index` to the end of its group. A run that starts or
    /// continues inside a group runs the members from there on; the workflow starts the same ones.
    func members(from index: Int) -> Range<Int> {
        let whole = group(containing: index)
        return whole.isEmpty ? whole : index..<whole.upperBound
    }

    /// Whether the steps in `range` may run at the same time (DEC-002): 2 to `groupLimit` adjacent steps that only inspect and are not
    /// the plan's last step. In a plain plan they are no prerequisites; in a managed run only its reviews run together (REQ-008).
    /// None has a recovery or runs a QA scenario: one window has one QA model and one browser.
    func mayRunTogether(_ range: Range<Int>) -> Bool {
        guard (2...Self.groupLimit).contains(range.count), range.lowerBound >= 0, range.upperBound < steps.count else { return false }
        return range.allSatisfy { index in
            let step = steps[index]
            guard step.recovery == nil, step.qaScenarioID == nil else { return false }
            return feature == nil ? !step.isPrerequisite && step.kind == nil : step.kind == .review
        }
    }

    /// Keeps only the groups that may run together and removes every label when the switch is off (REQ-001, REQ-007): a plan never
    /// carries a group that would not run as one. Called after planning and after every edit.
    mutating func normalizeGroups() {
        var index = 0
        while index < steps.count {
            guard controls.parallelSteps, let label = steps[index].groupLabel else {
                steps[index].parallelGroup = nil
                index += 1
                continue
            }
            var end = index + 1
            while end < steps.count, steps[end].groupLabel == label { end += 1 }
            let keep = mayRunTogether(index..<end)
            for member in index..<end { steps[member].parallelGroup = keep ? label : nil }
            index = end
        }
    }
}

struct CockpitApproval: Codable, Equatable {
    private let plan: CockpitPlan
    let productionConfirmed: Bool
    /// Explicit advance delegation allowing Cockpit to substitute equivalent remaining steps within approved limits (DEC-027).
    let delegatedSubstitutions: Bool
    /// Maximum number of delegated substitutions permitted in this run.
    let substitutionLimit: Int
    /// Step index approved to start from (0 = beginning of plan, >0 = selected step).
    let startingStep: Int
    /// True when the owner explicitly confirmed proceeding from a selected step despite disclosed blockers (DEC-031).
    let blockersConfirmed: Bool
    /// Mandatory blockers disclosed before launch (preserved so the run can pause if reached while still unresolved).
    let disclosedBlockers: [CockpitFeasibilityIssue]

    init?(plan: CockpitPlan, productionConfirmed: Bool,
          delegatedSubstitutions: Bool = false,
          substitutionLimit: Int = CockpitSubstitutionDelegation.defaultLimit,
          feasibility: CockpitFeasibilityReport? = nil,
          startingStep: Int = 0,
          blockersConfirmed: Bool = false,
          disclosedBlockers: [CockpitFeasibilityIssue] = []) {
        guard plan.approvalBlockers(productionConfirmed: productionConfirmed).isEmpty else { return nil }
        if let feasibility, feasibility.isBlocked(startingAt: startingStep, blockersConfirmed: blockersConfirmed) {
            return nil
        }
        self.plan = plan
        self.productionConfirmed = productionConfirmed
        self.delegatedSubstitutions = delegatedSubstitutions
        self.substitutionLimit = min(max(1, substitutionLimit), CockpitSubstitutionDelegation.maxAllowedLimit)
        self.startingStep = max(0, startingStep)
        self.blockersConfirmed = blockersConfirmed
        self.disclosedBlockers = feasibility?.mandatoryBlockers ?? disclosedBlockers
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        plan = try container.decode(CockpitPlan.self, forKey: .plan)
        productionConfirmed = try container.decode(Bool.self, forKey: .productionConfirmed)
        delegatedSubstitutions = try container.decodeIfPresent(Bool.self, forKey: .delegatedSubstitutions) ?? false
        substitutionLimit = try container.decodeIfPresent(Int.self, forKey: .substitutionLimit) ?? CockpitSubstitutionDelegation.defaultLimit
        startingStep = try container.decodeIfPresent(Int.self, forKey: .startingStep) ?? 0
        blockersConfirmed = try container.decodeIfPresent(Bool.self, forKey: .blockersConfirmed) ?? false
        disclosedBlockers = try container.decodeIfPresent([CockpitFeasibilityIssue].self, forKey: .disclosedBlockers) ?? []
    }

    func permits(_ candidate: CockpitPlan) -> Bool { candidate == plan && candidate.problems.isEmpty }
}

// MARK: What the person switches off while a run is going (DEC-028)

/// What the person turned OFF on the run screen. It can only say "off": applying it to the approved controls never gives a step more than
/// the person approved, and putting a lever back up returns to exactly what the plan allows. Limits and the instruction-only controls
/// (create scenarios, build, checks) are not here: they change only through a revised plan.
struct CockpitLiveSwitches: Codable, Equatable, Sendable {
    var fileBugsCut = false
    var fixBugsCut = false
    var deploymentCut = false
    var supervisorCut = false

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        fileBugsCut = try container.decodeIfPresent(Bool.self, forKey: .fileBugsCut) ?? false
        fixBugsCut = try container.decodeIfPresent(Bool.self, forKey: .fixBugsCut) ?? false
        deploymentCut = try container.decodeIfPresent(Bool.self, forKey: .deploymentCut) ?? false
        supervisorCut = try container.decodeIfPresent(Bool.self, forKey: .supervisorCut) ?? false
    }

    private enum Key: String, CodingKey { case fileBugsCut, fixBugsCut, deploymentCut, supervisorCut }

    var isEmpty: Bool { !fileBugsCut && !fixBugsCut && !deploymentCut && !supervisorCut }

    /// The names of the levers that differ between two states, for the timeline: ("File bugs", now off).
    static func changes(from old: CockpitLiveSwitches, to new: CockpitLiveSwitches) -> [(name: String, off: Bool)] {
        var found: [(String, Bool)] = []
        if old.fileBugsCut != new.fileBugsCut { found.append(("Filing bugs", new.fileBugsCut)) }
        if old.fixBugsCut != new.fixBugsCut { found.append(("Fixing bugs", new.fixBugsCut)) }
        if old.deploymentCut != new.deploymentCut { found.append(("Deployment", new.deploymentCut)) }
        if old.supervisorCut != new.supervisorCut { found.append(("The supervisor", new.supervisorCut)) }
        return found
    }
}

extension CockpitControls {
    /// The controls the run is under now: what the plan approved, minus what the person has switched off.
    func narrowed(by cuts: CockpitLiveSwitches) -> CockpitControls {
        var narrowed = self
        if cuts.fileBugsCut { narrowed.fileBugs = false }
        if cuts.fixBugsCut { narrowed.fixBugs = false }
        if cuts.deploymentCut { narrowed.deployment = "Disabled" }
        if cuts.supervisorCut { narrowed.supervisor = false }
        return narrowed
    }
}
