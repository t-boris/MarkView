import Foundation
import MarkViewCore

// The assistant proposes a whole plan. Controls always come from the person, not from its response.
enum CockpitPlanning {
    enum ParseError: LocalizedError {
        case malformed, invalid([String])
        var errorDescription: String? {
            switch self {
            case .malformed: return "The assistant returned an incomplete plan. Try again."
            case .invalid(let problems): return problems.joined(separator: " ")
            }
        }
    }

    static let systemPrompt = """
    Turn the person's goal into a sequential plan. Inspect the project and use only the available capabilities and agent names supplied.
    Keep the plan minimal and proportional to the user's goal: do not invent ceremony (feature branches, full-repo builds/test suites, pull requests, or end-to-end QA scenario runs) unless the goal actually requires code changes or live verification.
    For issue triage or closing goals (for example closing open issues, marking unfixable ones won't fix), keep the flow focused: inspect and triage issues, fix genuinely fixable code bugs only if any exist (skipping feature branches, full builds, and PRs completely when zero source files need to change), close issues with clear evidence/reasons, and run final verification.
    Each step needs a specific assignment, an agent, and a verifiable completion condition. Include explicit success criteria.
    A step may also name a model for its agent, chosen only from the models listed for that agent; use an empty string for the agent's own default.
    Prefer a lighter, faster model only for simple read-only listings; use a capable model for implementation, diagnosis, triage, and the final verification step;
    when unsure leave it empty. The person can change any agent or model before approving.
    State outcomes you know cannot be achieved and offer alternatives; do not present them as achievable. If a prerequisite is uncertain,
    a first step may check it. Use a prerequisite step only for a check whose failure must pause later steps.
    Every other step never pauses the run: when it fails, Cockpit records the failure and starts the next step, which sees the failure
    and the bugs it filed in priorResults. So mark as a prerequisite each step whose failure makes later steps pointless or unsafe (the
    build, CI, a precondition of a deployment or of a cleanup), and leave a step that discovers problems for later steps to fix (a QA
    run, an audit) as a regular step.
    When a prerequisite check may fail for a recoverable reason that stays within the goal and controls (for example starting a local
    service, signing in with available credentials, or preparing a test precondition), you may include an optional recovery object
    (assignment and maxAttempts 1–3) on that prerequisite step so Cockpit can attempt a bounded recovery and rerun the prerequisite
    before pausing for the person. Never put an action forbidden by the controls in recovery.
    A prerequisite that verifies the pull request's CI should carry a recovery (maxAttempts 2) that diagnoses the failing or missing
    checks and repairs them on the feature branch; MarkView adds a default one when the controls allow fixing and you leave it out.
    If the controls forbid fixing, list repairing a failing CI under unavailableOutcomes.
    Return a complete plan, not a patch, including after a refinement. Do not execute the plan or modify project files during planning.
    Give the flow a title: a short name of 3 to 8 words, with no quotes and no final period, that says in your own words what this flow
    does, written in the language of the goal. Do not copy the goal's text. After a refinement keep the current title unless the changes
    alter what the flow is.
    Include an existing QA scenario (its supplied id in scenarios and in qaScenarioID on a step) ONLY when the user's goal explicitly asks to run QA, test a user flow, or verify live UI/API behavior that the scenario covers; leave scenarios empty ([]) and qaScenarioID empty ("") for issue triage, closing issues, documentation, or code-only goals — never attach a QA scenario merely because one exists in the project.
    When a step sets qaScenarioID, write its assignment to prepare or verify preconditions only (do not instruct the agent to manually run the scenario steps, because MarkView runs that reviewed QA scenario automatically after the step reports).
    After all QA steps, include a final non-QA verification step that evaluates every success criterion using the prior results.
    Write realistic, evidence-based success criteria that do not fail on technicalities:
    - When the goal involves fixing or closing existing issues, allow issues already fixed on the default branch to be closed by citing the existing commit, PR, or release instead of requiring a redundant new feature-branch commit.
    - Make branch, pull request, and CI criteria conditional on code changes actually being needed (do not force a dummy docs-only PR if zero code changes are required).
    - Scope "no deployment / production unchanged" criteria to actions performed during this run (at or after the run's start time), not pre-existing runs from earlier.
    Do not claim that an unknown or not-yet-created QA scenario can run without a later review of its exact plan.
    The controls are enforced by MarkView while the plan runs: its tools refuse what a control forbids (filing bugs, moving a bug into fixing,
    deploying anywhere but the named environment, starting other agents), the project is compared before and after each agent step for source
    changes and new scenarios the controls forbid, and a time limit (minutes of agent work in total) or fix cycle limit stops the run.
    Never plan a step that needs a forbidden capability (for example, do not require filing MarkView bug records when fileBugs is false; propose a permitted alternative such as recording findings in the step report, or list the outcome in unavailableOutcomes with an alternative). Size the steps to fit a limit.
    Before proposing any late mandatory step, identify whether it needs an approval, account, environment, tool, or evidence source. In that step's optional prerequisites array (kind, name, status, reason): set status to "unavailable" ONLY when you confirmed before launch that the prerequisite is definitely missing or blocked; set status to "unverified" when it is conditional or will be checked during an earlier step (never mark an unverified/conditional check as "unavailable").
    When an earlier non-prerequisite step may fail and a later step resolves it, instruct the final verification step to verify resolution and list resolved step titles or bug IDs in resolvedFailures alongside criteriaResults.
    Build and Checks are instructions only. Starting other agents is never available to a step.
    While a step runs its agent may ask the supervisor (this Copilot) questions through markview_cockpit_ask when the supervisor control is on; the supervisor
    answers at once by its own judgment and never waits for the person. Never plan a step that needs the person's answer midway: ask for nothing the person
    must give while the run is going, and list a needed person's decision as an unavailable outcome with an alternative instead.
    """

    /// What the planner is told on top of `systemPrompt` when it plans the implementation of a feature (a managed run, DEC-030).
    static func managedPrompt(feature: CockpitFeatureContext) -> String {
        """
        This plan implements the feature specified in \(feature.folder) (\(feature.title)). Read the whole folder first: the overview, every
        requirement and its acceptance criteria, the implementation plan, and the records that bind the work. \(HandoffPrompt.featureRecords)
        Nothing waits for the person while the run goes: a question the specification leaves open is a blocker of the step that meets it.
        Write only the implementation steps, in dependency order, each one sized to be checked on its own (one per issue of the
        implementation plan when it has issues). MarkView adds the rest itself from the Definition of Done the person reviewed: the branch
        \(feature.branch), the tests, an independent review, fixes and their re-verification, the version, the pull request, CI, merge,
        release and the final verification. Do not plan those steps. Use successCriteria for the feature's acceptance criteria.
        """
    }

    /// What the planner is told about the category it names for each step: the person's choices of agent and model are counted by it.
    static let categoryRule = "Give every step its category, by what the step mainly does: planning (requirements, a specification or "
        + "a plan), design (architecture, the design of a screen or an interface), analysis (reading and analysing code that exists), "
        + "research (finding things out outside the code: the web, documentation, alternatives), coding (writing or changing the "
        + "product), testing (running tests, QA, checking a result), review (an independent reading of work already done), fixing "
        + "(repairing a found defect or failure), documents (writing documentation or other text for people), delivery (versions, "
        + "pull requests, CI, merging, deploying, releasing, reporting the outcome)."

    /// What the planner is told about the choices the person made in the plans they approved before (`CockpitModelChoices`).
    static func usualChoicesNote(_ usual: [CockpitModelChoices.Usual]) -> String? {
        guard !usual.isEmpty else { return nil }
        let lines = usual.map { entry in
            entry.category.rawValue + ": " + entry.choices.map { choice in
                "\(choice.assignment.agent) with \(choice.assignment.usesDefaultModel ? "its default model" : choice.assignment.model) (\(choice.steps) steps)"
            }.joined(separator: ", ")
        }
        return "In the plans this person approved lately they put these agents and models on steps, by category: "
            + lines.joined(separator: "; ") + ". Propose the same for a step of that category unless the step plainly needs another."
    }

    /// What the planner is told about delegation in every plan whose controls allow it (DEC-033).
    static let delegationRule = "Set delegate to true on a step only when its agent is listed with a delegation mechanism and the step has "
        + "independent parts that its own subagents can do within the same assignment; otherwise false."

    /// What the planner of a plain plan is told about steps that run at the same time when "Parallel steps" is on (REQ-001, REQ-007).
    static let groupRule = "Steps that only inspect and do not need each other's results (reviews, analyses, reading checks) may run at the "
        + "same time: give 2 to \(CockpitPlan.groupLimit) adjacent such steps the same group label. A step in a group changes no files, builds "
        + "nothing, runs no tests and no QA scenario, has no recovery, is not a prerequisite and is never the plan's last step; MarkView fails "
        + "every step of a group when the project changed. Leave group empty on every other step."

    static var schema: [String: Any] {
        let string: [String: Any] = ["type": "string"]
        let strings: [String: Any] = ["type": "array", "items": string]
        let recovery: [String: Any] = ["type": "object", "properties": [
            "assignment": string, "maxAttempts": ["type": "integer"], "alternateAssignments": strings
        ]]
        let prerequisite: [String: Any] = ["type": "object", "required": ["kind", "name"], "properties": [
            "kind": ["type": "string", "enum": ["approval", "account", "environment", "evidence", "tool"]],
            "name": string,
            "status": ["type": "string", "enum": ["available", "unverified", "unavailable"]],
            "available": ["type": "boolean"],
            "reason": string
        ]]
        let category: [String: Any] = ["type": "string", "enum": UsageWork.planned.map(\.rawValue)]
        let step: [String: Any] = ["type": "object", "required": ["title", "agent", "model", "category", "assignment", "completionCondition", "isPrerequisite", "qaScenarioID"], "properties": [
            "title": string, "agent": string, "model": string, "category": category, "assignment": string, "completionCondition": string,
            "isPrerequisite": ["type": "boolean"], "qaScenarioID": string, "delegate": ["type": "boolean"], "recovery": recovery,
            "group": string, "prerequisites": ["type": "array", "items": prerequisite]
        ]]
        return ["type": "object", "required": ["title", "scenarios", "steps", "successCriteria", "unavailableOutcomes", "alternatives"], "properties": [
            "title": string, "scenarios": strings, "steps": ["type": "array", "items": step], "successCriteria": strings,
            "unavailableOutcomes": strings, "alternatives": strings
        ]]
    }

    /// The assistant's name for the flow as it is shown: whitespace and line breaks collapsed to single spaces, wrapping quotes removed,
    /// at most `maxTitleLength` characters. nil when nothing usable is left; a title is a suggestion and never costs the plan.
    static func cleanTitle(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        var text = raw.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        let quotes = CharacterSet(charactersIn: "\"'`\u{201C}\u{201D}\u{2018}\u{2019}\u{00AB}\u{00BB}")
        text = text.trimmingCharacters(in: quotes).trimmingCharacters(in: .whitespaces)
        if text.count > maxTitleLength { text = String(text.prefix(maxTitleLength)).trimmingCharacters(in: .whitespaces) }
        return text.isEmpty ? nil : text
    }

    static let maxTitleLength = 80

    /// `models` holds, for each available agent, the model ids it offers. A model the assistant proposes that is not among them is read as
    /// "the agent's default": a suggestion that cannot be used must not cost the whole plan.
    static func parse(_ value: Any?, goal: String, controls: CockpitControls, availableAgents: Set<String>,
                      models: [String: Set<String>] = [:]) throws -> CockpitPlan {
        guard let object = value as? [String: Any], let scenarios = object["scenarios"] as? [String],
              let rawSteps = object["steps"] as? [[String: Any]], rawSteps.count <= 100,
              let criteria = object["successCriteria"] as? [String], let unavailable = object["unavailableOutcomes"] as? [String],
              let alternatives = object["alternatives"] as? [String] else { throw ParseError.malformed }
        let context = StepContext(controls: controls, availableAgents: availableAgents, models: models)
        let steps = try rawSteps.map { try step(from: $0, context: context) }
        guard Set(steps.compactMap(\.qaScenarioID)) == Set(scenarios), Set(scenarios).count == scenarios.count else {
            throw ParseError.invalid(["Each selected QA scenario must be assigned to a step."])
        }
        guard scenarios.isEmpty || steps.last?.qaScenarioID == nil else {
            throw ParseError.invalid(["QA must be followed by a final verification step."])
        }
        var plan = CockpitPlan(goal: goal, title: cleanTitle(object["title"]), controls: controls, scenarios: scenarios, steps: steps, successCriteria: criteria,
                               unavailableOutcomes: unavailable, alternatives: alternatives, productionQA: nil)
        plan.normalizeGroups()
        // An infeasible goal still needs an honest explanation and alternatives. It is not an
        // approvable execution plan: CockpitApproval continues to reject its missing steps.
        let problems = plan.problems
        let explanationOnly = steps.isEmpty && !unavailable.isEmpty && problems.allSatisfy {
            $0 == "At least one step is required." || $0 == "Explicit success criteria are required."
        }
        if !problems.isEmpty && !explanationOnly {
            throw ParseError.invalid(problems)
        }
        return plan
    }

    /// What one proposed step is read against.
    private struct StepContext {
        var controls: CockpitControls
        var availableAgents: Set<String>
        var models: [String: Set<String>]
    }

    private static func step(from raw: [String: Any], context: StepContext) throws -> CockpitStep {
        guard let title = raw["title"] as? String, let agent = raw["agent"] as? String,
              let assignment = raw["assignment"] as? String, let condition = raw["completionCondition"] as? String,
              let prerequisite = raw["isPrerequisite"] as? Bool, let qaID = raw["qaScenarioID"] as? String else { throw ParseError.malformed }
        guard context.availableAgents.contains(agent) else { throw ParseError.invalid(["Unknown agent: \(agent)"]) }
        var step = CockpitStep(title: title, agent: agent, assignment: assignment, completionCondition: condition, isPrerequisite: prerequisite,
                               qaScenarioID: qaID.isEmpty ? nil : qaID, model: model(from: raw, offered: context.models[agent]),
                               category: (raw["category"] as? String).flatMap(UsageWork.init(rawValue:)).flatMap { UsageWork.planned.contains($0) ? $0 : nil },
                               delegate: (raw["delegate"] as? Bool) == true ? true : nil,
                               recovery: prerequisite ? recovery(from: raw["recovery"]) : nil,
                               prerequisites: prerequisites(from: raw["prerequisites"]))
        // A CI prerequisite is repaired and checked again whatever the planner wrote (BUG-129); with fixing off a repair would be
        // refused, so none is promised and the plan screen says so instead.
        if step.recovery == nil, context.controls.fixBugs, step.verifiesCI { step.recovery = .ciRepair(branch: nil) }
        // A group label counts only while the switch is on; groups that may not run together are dropped below.
        if context.controls.parallelSteps { step.parallelGroup = raw["group"] as? String }
        return step
    }

    private static func model(from raw: [String: Any], offered: Set<String>?) -> String? {
        let proposed = (raw["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !proposed.isEmpty && offered?.contains(proposed) == true ? proposed : nil
    }

    /// `value` trimmed, when it is a text with something in it.
    private static func text(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private static func recovery(from value: Any?) -> CockpitStepRecovery? {
        guard let raw = value as? [String: Any], let assignment = text(raw["assignment"]) else { return nil }
        let bounded = min(max(1, (raw["maxAttempts"] as? Int) ?? 1), CockpitStepRecovery.maxAllowedAttempts)
        let alternates = (raw["alternateAssignments"] as? [String])?
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return CockpitStepRecovery(assignment: assignment, maxAttempts: bounded,
                                   alternateAssignments: (alternates?.isEmpty == false) ? alternates : nil)
    }

    private static func prerequisites(from value: Any?) -> [CockpitStepPrerequisite]? {
        let items = ((value as? [[String: Any]]) ?? []).compactMap(prerequisite(from:))
        return items.isEmpty ? nil : items
    }

    private static func prerequisite(from item: [String: Any]) -> CockpitStepPrerequisite? {
        guard let kindRaw = item["kind"] as? String,
              let kind = CockpitStepPrerequisite.Kind(rawValue: kindRaw),
              let name = text(item["name"]) else { return nil }
        return CockpitStepPrerequisite(kind: kind, name: name, available: availability(of: item), reason: text(item["reason"]))
    }

    /// The stated status, or the flag when no status is given; nil while unverified.
    private static func availability(of item: [String: Any]) -> Bool? {
        guard let status = (item["status"] as? String)?.lowercased() else { return item["available"] as? Bool }
        switch status {
        case "available": return true
        case "unavailable": return false
        default: return nil
        }
    }
}
