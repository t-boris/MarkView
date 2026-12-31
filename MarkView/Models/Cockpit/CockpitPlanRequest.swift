import Foundation

/// One request to the planner: what the person asked for when they pressed the button, and the turn from it into a plan.
@MainActor
struct CockpitPlanRequest {
    var root: URL
    var goal: String
    var controls: CockpitControls
    /// The feature of a managed plan; nil for a goal of the person's own.
    var feature: CockpitFeatureContext?
    /// The plan to refine; nil when a new one is asked for.
    var previous: CockpitPlan?
    var refinement: String
    var plannerTool: CLITool?
    var plannerModel: String?
    /// The person's choices in the plans they approved before, which the planner is told (`CockpitModelChoices`).
    var earlierChoices = CockpitModelChoices()

    /// Asks the planner for a plan over the agents and QA scenarios of the project. `call` is the key the usage ledger has the
    /// planner's call under; nil when the call was not written.
    func propose(choices: [CockpitAgentChoice], scenarios: [QAScenario]) async throws -> (plan: CockpitPlan, call: String?) {
        let agents = Set(choices.map(\.name))
        let models = Self.offer(of: choices)
        let goal = goal, controls = controls
        let planning = AIOperation<CLICompletion.Request, CockpitPlan>(
            .cockpitPlan,
            parse: { result in
                try CockpitPlanning.parse(result.structured, goal: goal, controls: controls, availableAgents: agents, models: models)
            })
        var (plan, result) = try await planning.execute(CLICompletion.Request(project: root, prompt: try prompt(choices: choices, scenarios: scenarios),
            systemPrompt: CockpitPlanning.systemPrompt, jsonSchema: CockpitPlanning.schema,
            readableFolder: root).with {
                $0.timeout = nil
                $0.toolOverride = plannerTool
                $0.model = plannerModel
                // A plan made for a feature is a call made for it; the run it plans does not exist yet.
                $0.task = feature.map { .feature($0.slug) }
            })
        if let feature { try Self.compose(&plan, feature: feature, choices: choices, controls: controls) }
        guard Set(plan.scenarios).isSubset(of: Set(scenarios.map(\.id))) else {
            throw CockpitPlanning.ParseError.invalid(["The proposed QA scenario is not available in this project."])
        }
        return (plan, result.usageKey)
    }

    private func prompt(choices: [CockpitAgentChoice], scenarios: [QAScenario]) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let listed = scenarios.map { scenario in
            ["id": scenario.id, "title": scenario.title, "targets": scenario.targets.map { ["id": $0.id, "name": $0.name, "kind": $0.kind.rawValue] }] as [String: Any]
        }
        let scenarioData = try JSONSerialization.data(withJSONObject: listed, options: [.sortedKeys])
        let settings = String(decoding: try encoder.encode(controls), as: UTF8.self)
        let offered = choices.map { offer($0) }
        var prompt = feature.map { CockpitPlanning.managedPrompt(feature: $0) + "\n" } ?? ""
        prompt += "Goal: \(goal)\nAvailable agents and their models: \(offered.joined(separator: "; "))\nControls (MarkView enforces them while the plan runs): \(settings)\n"
        prompt += CockpitPlanning.categoryRule + "\n"
        if let usual = CockpitPlanning.usualChoicesNote(earlierChoices.usualChoices(offer: Self.offer(of: choices))) { prompt += usual + "\n" }
        if controls.allowDelegation { prompt += CockpitPlanning.delegationRule + "\n" }
        // A managed run's implementation steps write, so only a plain plan is told about groups (DEC-002).
        if controls.parallelSteps, feature == nil { prompt += CockpitPlanning.groupRule + "\n" }
        prompt += "Optional existing QA scenarios and targets (JSON; include ONLY if the goal needs live QA verification): \(String(decoding: scenarioData, as: UTF8.self))\n"
        prompt += "Available project actions include the MarkView MCP project, browser and control tools and the user's agent terminal. Check project capabilities before asserting an action is available.\n"
        if let previous { prompt += try refinementRequest(of: previous, encoder: encoder) }
        return prompt
    }

    /// What can be chosen now: each agent's name with the ids of its models.
    static func offer(of choices: [CockpitAgentChoice]) -> CockpitOffer {
        Dictionary(choices.map { ($0.name, Set($0.models.map(\.id).filter { !$0.isEmpty })) }, uniquingKeysWith: { first, _ in first })
    }

    /// How one agent is offered to the planner: its name, its models and, when delegation is allowed, how it delegates.
    private func offer(_ choice: CockpitAgentChoice) -> String {
        let ids = choice.models.map(\.id).filter { !$0.isEmpty }
        var parts: [String] = []
        if !ids.isEmpty { parts.append("models: " + ids.joined(separator: ", ")) }
        if controls.allowDelegation { parts.append(choice.delegation.map { "delegation: " + $0 } ?? "delegation: none") }
        return parts.isEmpty ? choice.name : "\(choice.name) (\(parts.joined(separator: "; ")))"
    }

    private func refinementRequest(of previous: CockpitPlan, encoder: JSONEncoder) throws -> String {
        var previous = previous
        var request = ""
        // A managed plan's delivery steps are MarkView's: the planner revises only the implementation steps and gets those
        // back alone, so a step it returns is never taken for one of its own and added twice (DEC-030).
        if feature != nil {
            previous.steps = previous.steps.filter { ($0.kind ?? .work) == .work }
            previous.successCriteria = previous.successCriteria.filter { !$0.hasPrefix("Definition of Done — ") }
            request += "The current plan below lists only its implementation steps; MarkView adds the delivery steps again.\n"
        }
        request += "Current plan: \(String(decoding: try encoder.encode(previous), as: UTF8.self))\nRequested changes: \(refinement)\n"
        return request
    }

    /// Adds MarkView's delivery steps around the planner's implementation steps of a managed plan.
    private static func compose(_ plan: inout CockpitPlan, feature: CockpitFeatureContext, choices: [CockpitAgentChoice],
                                controls: CockpitControls) throws {
        // A refinement gets the whole plan back; only its implementation steps are the planner's (DEC-030).
        let work = plan.steps.filter { ($0.kind ?? .work) == .work }
        guard !work.isEmpty else { throw CockpitPlanning.ParseError.invalid(plan.unavailableOutcomes.isEmpty ? ["The planner proposed no implementation steps."] : plan.unavailableOutcomes) }
        let implementer = work.first?.agent ?? choices[0].name
        let reviewer = choices.first { $0.name != implementer }?.name ?? implementer
        // A second agent reviews at the same time when the switch is on and one is left (REQ-008).
        let secondReviewer = controls.parallelSteps ? choices.first { $0.name != implementer && $0.name != reviewer }?.name : nil
        // With the switch off no step is marked: the planner was not told about delegation either.
        let delegation = controls.allowDelegation ? Set(choices.filter { $0.delegation != nil }.map(\.name)) : []
        let composed = CockpitManagedRun.compose(work: work, criteria: plan.successCriteria, feature: feature,
                                                 agents: CockpitManagedAgents(implementer: implementer, reviewer: reviewer,
                                                                              secondReviewer: secondReviewer, delegation: delegation))
        plan.steps = composed.steps
        plan.successCriteria = composed.criteria
        plan.feature = feature
    }
}
