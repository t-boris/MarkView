import Foundation

/// `markview_flow_run`: one step of the flow, each refused until the feature is where the step starts from.
@MainActor
extension ControlToolRunner {
    /// One `markview_flow_run` call: the window, the feature it names and how long the reply waits for an AI step.
    @MainActor
    private struct StepRun {
        let target: Target
        let args: [String: Any]
        let feature: Feature
        let wait: Int

        var slug: String { feature.slug }
        var store: FeatureStore { target.workspace.controlFeatures }

        /// Start `work` as the AI step `key` and wait for it.
        func job(_ key: String, _ work: @escaping @MainActor (Job) async -> String) async throws -> Reply {
            let started = try await ControlToolRunner.start(target, key: key, work)
            return await ControlToolRunner.settle(target, started, seconds: wait, slug: slug)
        }

        /// A reply for a step that is done at once: what happened, and where the feature stands now.
        func done(_ text: String) -> Reply {
            .init(text: text + "\n\n" + ControlToolRunner.describe(target, slug))
        }
    }

    static func flowRun(_ target: Target, _ args: [String: Any]) async throws -> Reply {
        let name = try ProjectAgentTools.text(args, "step", required: true)
        guard let step = ControlAgentTools.FlowStep(rawValue: name) else {
            throw Invalid(message: "`step` must be one of: \(ControlAgentTools.FlowStep.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        let feature = try feature(args, in: target)
        let run = StepRun(target: target, args: args, feature: feature, wait: ControlAgentTools.seconds(args["wait_s"]))
        if step.needsPerson { try requirePerson(args, "“\(step.rawValue)”") }
        return try await runner(of: step)(run)
    }

    private static func runner(of step: ControlAgentTools.FlowStep) -> @MainActor (StepRun) async throws -> Reply {
        switch step {
        case .explore: return explore
        case .decideRest: return decideRest
        case .finishExplore: return finishExplore
        case .review: return review
        case .resolve: return resolve
        case .ready: return markReady
        case .plan: return plan
        case .issues: return fileIssues
        }
    }

    private static func requireInExplore(_ run: StepRun) throws {
        guard !run.store.isPastExplore(run.feature) else { throw Invalid(message: "\(run.slug) is past Explore (\(run.feature.status)).") }
    }

    private static func explore(_ run: StepRun) async throws -> Reply {
        try requireInExplore(run)
        let assistant = run.store.assistant, slug = run.slug
        return try await run.job("explore:" + slug) { _ in
            await assistant.exploreNext(slug) ? "Asked the next round of questions." : "Nothing was asked: a question is still open, or discovery is done."
        }
    }

    private static func decideRest(_ run: StepRun) async throws -> Reply {
        try requireInExplore(run)
        let assistant = run.store.assistant, slug = run.slug
        return try await run.job("decide:" + slug) { _ in
            await assistant.decideRest(slug)
            return "The AI made the remaining decisions (proposed) and ended discovery."
        }
    }

    private static func finishExplore(_ run: StepRun) async throws -> Reply {
        guard run.feature.discoveryDone else {
            throw Invalid(message: "Discovery is not done: \(run.feature.openQuestions.count) question(s) are open. Answer them (markview_flow_answer) or step decide_rest.")
        }
        run.store.finishExplore(run.slug)
        return run.done("Left Explore: the requirements are approved and \(run.slug) is in review.")
    }

    private static func review(_ run: StepRun) async throws -> Reply {
        // Reviewing after discovery approves the draft requirements: that is leaving Explore.
        if run.feature.discoveryDone, !run.store.isPastExplore(run.feature) {
            try requirePerson(run.args, "Reviewing now (it approves the requirements and leaves Explore)")
        }
        let assistant = run.store.assistant, slug = run.slug
        return try await run.job("review:" + slug) { _ in
            await assistant.review(slug)
            return "Reviewed \(slug)."
        }
    }

    private static func resolve(_ run: StepRun) async throws -> Reply {
        guard !openFindings(run.feature).isEmpty else { throw Invalid(message: "\(run.slug) has no open finding.") }
        let assistant = run.store.assistant, slug = run.slug
        return try await run.job("decideall:" + slug) { _ in
            await assistant.decideAllFindings(slug)
            return "The AI resolved the open findings of \(slug) (proposed decisions)."
        }
    }

    private static func markReady(_ run: StepRun) async throws -> Reply {
        let feature = run.feature, slug = run.slug
        guard run.store.isPastExplore(feature), feature.openQuestions.isEmpty, openFindings(feature).isEmpty, !feature.activeRequirements.isEmpty else {
            throw Invalid(message: "\(slug) is not ready: it needs Explore finished, no open question or finding, and requirements.\n\n" + describe(run.target, slug))
        }
        let moved = run.store.moveFeature(slug, to: "ready", by: .ai("AI agent"), surface: false)
        guard moved.reachedStatus else { throw Invalid(message: moved.explanation) }
        return run.done("\(slug) is marked ready.")
    }

    private static func plan(_ run: StepRun) async throws -> Reply {
        let feature = run.feature, slug = run.slug, store = run.store
        guard store.isPastExplore(feature) else { throw Invalid(message: "Finish Explore first (\(feature.status)).") }
        let filed = feature.planIssues.filter { $0.github != nil }.count
        if filed > 0 { throw Invalid(message: "\(slug) has \(filed) issue(s) filed on GitHub; planning again would drop their numbers and file duplicates. Change the plan in MarkView.") }
        if !feature.planIssues.isEmpty, run.args["replan"] as? Bool != true {
            throw Invalid(message: "\(slug) already has a plan of \(feature.planIssues.count) issue(s). Pass replan: true to plan again.")
        }
        let assistant = store.assistant
        return try await run.job("decompose:" + slug) { _ in
            await assistant.decompose(slug)
            return "Planned \(slug): \(store.feature(slug)?.planIssues.count ?? 0) issue(s)."
        }
    }

    private static func fileIssues(_ run: StepRun) async throws -> Reply {
        let feature = run.feature, slug = run.slug, store = run.store
        let issues = feature.planIssues
        guard !issues.isEmpty else { throw Invalid(message: "\(slug) has no plan: step plan first.") }
        let assistant = store.assistant
        guard assistant.gitHubClient() != nil else {
            throw Invalid(message: "GitHub is not on for this project (Settings → GitHub, a folder with a GitHub remote).")
        }
        let covered = Set(issues.flatMap(\.requirements))
        let missing = feature.activeRequirements.filter { $0.status == "approved" && !covered.contains($0.id) }.map(\.id)
        guard missing.isEmpty else { throw Invalid(message: "The plan covers no issue for \(missing.joined(separator: ", ")): plan again (replan: true) or add them in MarkView.") }
        return try await run.job("issues:" + slug) { _ in
            await assistant.createIssues(slug)
            return "Filed the issues of \(slug) on GitHub: \(store.feature(slug)?.planIssues.filter { $0.github != nil }.count ?? 0) of \(issues.count)."
        }
    }
}
