import Foundation

extension CockpitConversation {
    // MARK: The proposal

    /// The proposal `draft` makes over `run`'s steps from the one it stopped at, or nil when it changes nothing. A draft that names a
    /// step that passed or comes before the stopped one, names a step twice or one the plan does not have, or leaves no step to run is
    /// kept with MarkView's refusal, so the person sees what was proposed and why it cannot be accepted.
    static func proposal(_ draft: Draft, for run: CockpitRun) -> Proposal? {
        guard run.currentIndex != nil, !run.plan.steps.isEmpty else { return nil }
        let from = firstChangeable(run)
        let plan = run.plan
        let before = Array(plan.steps.dropFirst(from))
        let agent = plan.steps[min(from, plan.steps.count - 1)].agent
        var after: [CockpitStep] = []
        var refusals: [String] = []
        var used = Set<Int>()
        for item in draft.steps {
            let result = item.from > 0 ? keptStep(item, run: run, from: from, used: &used) : newStep(item, agent: agent)
            switch result {
            case .success(let step): after.append(step)
            case .failure(let refusal): refusals.append(refusal.message)
            }
        }
        if after.isEmpty { refusals.append("It leaves no step to run from step \(from + 1).") }
        guard !refusals.isEmpty || after != before else { return nil }
        return Proposal(summary: draft.summary, from: from, before: before, after: after, refusal: refusals.first)
    }

    /// Why one drafted step cannot be taken.
    private struct Refusal: Error { let message: String }

    private static func newStep(_ item: Draft.Step, agent: String) -> Result<CockpitStep, Refusal> {
        guard !item.title.isEmpty, !item.assignment.isEmpty else {
            return .failure(Refusal(message: "A new step has no title or no assignment."))
        }
        return .success(CockpitStep(title: item.title, agent: agent, assignment: item.assignment,
                                    completionCondition: item.completionCondition, isPrerequisite: item.isPrerequisite))
    }

    /// A step of the plan kept or changed; `used` holds the steps the draft already took.
    private static func keptStep(_ item: Draft.Step, run: CockpitRun, from: Int, used: inout Set<Int>) -> Result<CockpitStep, Refusal> {
        let index = item.from - 1
        if let refusal = refusal(toChange: index, run: run, from: from) { return .failure(refusal) }
        guard used.insert(index).inserted else { return .failure(Refusal(message: "It uses step \(item.from) twice.")) }
        var step = run.plan.steps[index]
        if !item.title.isEmpty { step.title = item.title }
        if !item.assignment.isEmpty { step.assignment = item.assignment }
        if !item.completionCondition.isEmpty { step.completionCondition = item.completionCondition }
        step.isPrerequisite = item.isPrerequisite
        return .success(step)
    }

    private static func refusal(toChange index: Int, run: CockpitRun, from: Int) -> Refusal? {
        let number = index + 1
        guard run.plan.steps.indices.contains(index) else {
            return Refusal(message: "It names step \(number), which the plan does not have.")
        }
        guard run.steps[index].status != .passed else {
            return Refusal(message: "It changes step \(number), which already passed. Steps that passed stay as they are.")
        }
        guard index >= from else {
            let reason = run.status == .running ? "the first step after the running one" : "where the run stopped"
            return Refusal(message: "It changes step \(number), which comes before step \(from + 1), \(reason).")
        }
        return nil
    }

    /// `run`'s plan with `proposal` applied, as it is approved to go on from the proposal's first step: the steps before it as they
    /// are, and the QA reviews the run approved for the scenarios still run. nil when the plan changed since the proposal was made.
    static func revisedPlan(_ proposal: Proposal, run: CockpitRun) -> CockpitPlan? {
        guard Array(run.plan.steps.dropFirst(proposal.from)) == proposal.before else { return nil }
        var plan = run.plan
        plan.steps = Array(plan.steps.prefix(proposal.from)) + proposal.after
        plan.normalizeScenarios()
        plan.normalizeGroups()
        guard var selected = plan.selectingStart(proposal.from) else { return nil }
        let reviews = (run.plan.qaReviews ?? []).filter { selected.scenarios.contains($0.scenarioID) }
        selected.qaReviews = reviews.isEmpty ? nil : reviews
        let production = reviews.filter(\.production)
        selected.productionQA = production.isEmpty ? nil : CockpitProductionQA(exactPlan: production.map(\.exactPlan).joined(separator: "\n\n"),
                                                                                dataChangingActions: production.flatMap(\.dataChangingActions))
        return selected
    }
}

extension CockpitConversation.Proposal {
    /// One line of the proposal's before/after: a step of the revised plan, or one it removes.
    struct Row: Equatable, Identifiable {
        enum Change: String { case unchanged, changed, added, removed }

        var id: String
        /// Its number in the revised plan; nil for a step it removes.
        var number: Int?
        /// Its number before, when it moved or is removed.
        var was: Int?
        var title: String
        var change: Change
        /// What changed in it, or what a new step is told.
        var details: [String]
    }

    var rows: [Row] {
        var rows = after.enumerated().map { offset, step -> Row in
            let number = from + offset + 1
            guard let old = before.firstIndex(where: { $0.id == step.id }) else {
                return Row(id: step.id.uuidString, number: number, was: nil, title: step.title, change: .added,
                           details: [CockpitSupervisor.clip(step.assignment, to: 600)])
            }
            let was = from + old + 1
            let details = Self.differences(before[old], step)
            return Row(id: step.id.uuidString, number: number, was: was == number ? nil : was, title: step.title,
                       change: details.isEmpty ? .unchanged : .changed, details: details)
        }
        for (offset, old) in before.enumerated() where !after.contains(where: { $0.id == old.id }) {
            rows.append(Row(id: old.id.uuidString, number: nil, was: from + offset + 1, title: old.title, change: .removed, details: []))
        }
        return rows
    }

    private static func differences(_ old: CockpitStep, _ new: CockpitStep) -> [String] {
        var lines: [String] = []
        if old.title != new.title { lines.append("Title: \(old.title) \u{2192} \(new.title)") }
        if old.assignment != new.assignment { lines.append("Assignment: " + CockpitSupervisor.clip(new.assignment, to: 600)) }
        if old.completionCondition != new.completionCondition { lines.append("Done when: " + CockpitSupervisor.clip(new.completionCondition, to: 300)) }
        if old.isPrerequisite != new.isPrerequisite { lines.append(new.isPrerequisite ? "Becomes a prerequisite" : "No longer a prerequisite") }
        return lines
    }
}
