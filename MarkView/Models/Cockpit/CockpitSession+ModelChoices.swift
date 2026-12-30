import Foundation

// MARK: - The person's choices of agent and model

extension CockpitSession {
    /// What the planner proposed for the plan on screen; nil for a plan that came from elsewhere (a run, a draft saved before).
    var proposalOnScreen: CockpitProposal? {
        guard let proposal, proposal.planID == plan?.id else { return nil }
        return proposal
    }

    /// What can be chosen now, for the table of choices; nil until the agents were looked for.
    var offer: CockpitOffer? { agents.isEmpty ? nil : CockpitPlanRequest.offer(of: agents) }

    /// The person approved `plan`: what they chose for each step joins their choices, with what they changed in the proposal.
    func noteApproved(_ plan: CockpitPlan) {
        let proposal = proposal.flatMap { $0.planID == plan.id ? $0 : nil }
        modelChoices.change { $0.record(plan, proposal: proposal) }
    }

    /// How the steps of the project's runs went joins the choices they were run with.
    func noteResults(of runs: [CockpitRun]) {
        guard !runs.isEmpty else { return }
        modelChoices.change { $0.noteResults(of: runs) }
    }

    /// The steps of a refined plan that came back as the person left them, with who the planner had proposed for them at first:
    /// the refinement was given the person's plan, so what it returns unchanged is the person's choice, not a new proposal.
    func origins(of refined: CockpitPlan, refining previous: CockpitPlan?) -> [UUID: CockpitAssignment] {
        guard let previous, let earlier = proposal, earlier.planID == previous.id else { return [:] }
        var origins: [UUID: CockpitAssignment] = [:]
        for step in refined.steps {
            guard let before = previous.steps.first(where: {
                $0.title == step.title && $0.assignment == step.assignment && $0.completionCondition == step.completionCondition
                    && CockpitAssignment($0) == CockpitAssignment(step)
            }), let planner = earlier.planner(for: before.id) else { continue }
            origins[step.id] = planner
        }
        return origins
    }
}
