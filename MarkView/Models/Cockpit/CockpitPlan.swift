import Foundation
#if canImport(MarkViewCore)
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
    /// What kind of work the step is, in the planner's own word for a step it wrote. nil for a step nobody stated it for: one added
    /// by hand, or of a plan saved before the planner named it (the saved JSON keeps no key).
    var category: CockpitWorkCategory? = nil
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

// The reviewed plan is a value: approval is tied to its complete contents, including a production QA plan.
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
