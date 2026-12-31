import Foundation

/// Research maps (feature mind-map, DEC-004, DEC-008): New Research creates a map file, opens its
/// tab at once and runs one cancellable agent job that adds nodes to the open map as they are
/// written (`ResearchMapDeepResearch.swift`); Expand topic ("develop"), Continue and the three single-node actions
/// (Expand description, Correct, Research; REQ-006) are jobs of the same kind on an existing map.
extension ResearchJobs {
    // MARK: - Develop a branch, continue

    /// Expand topic: the AI develops `node` of the map in `file`, in the direction the person gave (empty: its own
    /// choice). Returns a one-line reason when it cannot start.
    func developMap(file: URL, node: String, direction: String) -> String? {
        guard host != nil, let maps, let root = project.root else { return "No project is open." }
        if isRunning(on: file) { return "An AI job is already working on this map; develop the branch when it has finished." }
        guard case .success(let map)? = maps.text(of: file).map({ ResearchMap.parse($0) }), let target = map.node(node) else {
            return "That node no longer exists."
        }
        guard let profile = resolveProfile(root: root, taskName: "expand research topic") else { return nil }
        let run = MapRunRequest(file: file, root: root, kind: .mapDevelop, title: "Expand topic: " + Self.title(target.title),
                                mode: .develop(node: node), profile: profile)
        launchMapRun(run) { job in
            job.update("Listing the repository")
            let scope = await ResearchScope.files(root: root, always: map.targets)
            let limits = ResearchMapRun.limits(for: .develop(node: node))
            // The map as it is now, not as it was when the sheet opened.
            let current = Self.currentMap(of: file, in: maps, else: map)
            let prompt = ResearchMapPrompt.develop(map: current, node: current.node(node) ?? target, direction: direction,
                                                   scope: ResearchPrompt.scopeText(scope), limits: limits)
            return MapTask(prompt: prompt, web: profile.webTuple, noProjectFiles: scope.isEmpty)
        }
        return nil
    }

    /// Expand description (REQ-006): the AI rewrites and extends the description of `node`; nothing else changes.
    func describeMap(file: URL, node: String) -> String? {
        let action = NodeAction(kind: .mapDescribe, label: "Expand description", mode: .describe(node: node))
        return runOnNode(file: file, node: node, action: action) { map, target, scope in
            ResearchMapPrompt.describe(map: map, node: target, scope: scope)
        }
    }

    /// Correct (REQ-006): the AI rewrites `node` after what the person says is wrong with it.
    func correctMap(file: URL, node: String, note: String) -> String? {
        let action = NodeAction(kind: .mapCorrect, label: "Correct", mode: .correct(node: node))
        return runOnNode(file: file, node: node, action: action) { map, target, scope in
            ResearchMapPrompt.correct(map: map, node: target, note: note, scope: scope)
        }
    }

    /// Research (REQ-006): the AI adds findings and web searches for `node` only.
    func investigateMap(file: URL, node: String) -> String? {
        let action = NodeAction(kind: .mapInvestigate, label: "Research node", mode: .investigate(node: node))
        return runOnNode(file: file, node: node, action: action) { map, target, scope in
            ResearchMapPrompt.investigate(map: map, node: target, scope: scope)
        }
    }

    /// Starts one of the single-node actions. Returns a one-line reason when it cannot start.
    private func runOnNode(file: URL, node: String, action: NodeAction,
                           prompt: @escaping (ResearchMap, ResearchMap.Node, String) -> String) -> String? {
        guard host != nil, let maps, let root = project.root else { return "No project is open." }
        if isRunning(on: file) { return "An AI job is already working on this map; run this action when it has finished." }
        guard case .success(let map)? = maps.text(of: file).map({ ResearchMap.parse($0) }), let target = map.node(node) else {
            return "That node no longer exists."
        }
        guard let profile = resolveProfile(root: root, taskName: action.label.lowercased()) else { return nil }
        let run = MapRunRequest(file: file, root: root, kind: action.kind, title: action.label + ": " + Self.title(target.title),
                                mode: action.mode, profile: profile)
        launchMapRun(run) { job in
            job.update("Listing the repository")
            let scope = await ResearchScope.files(root: root, always: map.targets)
            // The map as it is now, not as it was when the action was chosen.
            let current = Self.currentMap(of: file, in: maps, else: map)
            let text = prompt(current, current.node(node) ?? target, ResearchPrompt.scopeText(scope))
            return MapTask(prompt: text, web: profile.webTuple, noProjectFiles: scope.isEmpty)
        }
        return nil
    }

    /// Continues a map whose research stopped early.
    func continueMap(file: URL) -> String? {
        guard host != nil, let maps, let root = project.root else { return "No project is open." }
        if isRunning(on: file) { return "An AI job is already working on this map." }
        guard case .success(let map)? = maps.text(of: file).map({ ResearchMap.parse($0) }) else {
            return "This file is not a readable research map."
        }
        guard let profile = resolveProfile(root: root, taskName: "continue research map") else { return nil }
        maps.update(file) { $0.markResearching() }
        let run = MapRunRequest(file: file, root: root, kind: .mapContinue, title: "Continue: " + Self.title(map.title),
                                mode: .continuation, profile: profile)
        launchMapRun(run) { job in
            job.update("Listing the repository")
            let scope = await ResearchScope.files(root: root, always: map.targets + map.attachments)
            let limits = ResearchMapRun.limits(for: .continuation)
            let current = Self.currentMap(of: file, in: maps, else: map)
            let prompt = ResearchMapPrompt.continuation(map: current, question: current.question, scope: ResearchPrompt.scopeText(scope), limits: limits)
            return MapTask(prompt: prompt, web: profile.webTuple, noProjectFiles: scope.isEmpty)
        }
        return nil
    }

    /// Stops the jobs working on `file`; what they produced so far stays in the map.
    func cancelJobs(on file: URL) {
        for job in jobs where job.file.standardizedFileURL == file.standardizedFileURL { cancel(job.id) }
    }

    /// What the map view calls each kind of job; a kind that is not listed is "other".
    private static let mapViewKinds: [Job.Kind: String] = [
        .map: "research", .research: "research", .mapDevelop: "develop", .mapContinue: "continue",
        .mapDescribe: "describe", .mapCorrect: "correct", .mapInvestigate: "investigate", .mapDraw: "draw",
        .mapTranslate: "translate", .mapReport: "report",
    ]

    /// The running job of `file`, for the map view.
    func mapJobInfo(for file: URL) -> ResearchMap.JobInfo? {
        guard let job = jobs.first(where: { $0.file.standardizedFileURL == file.standardizedFileURL }) else { return nil }
        return ResearchMap.JobInfo(kind: Self.mapViewKinds[job.kind] ?? "other", label: job.title, step: job.step,
                                   startedAt: job.started.timeIntervalSince1970)
    }

    // MARK: - Running

    /// A single-node action of the map menu.
    private struct NodeAction {
        let kind: Job.Kind
        let label: String
        let mode: ResearchMapRun.Mode
    }

    /// A map job to add to the bar: the file it works on, what it does and who runs it.
    private struct MapRunRequest {
        let file: URL
        let root: URL
        let kind: Job.Kind
        let title: String
        let mode: ResearchMapRun.Mode
        let profile: ResolvedResearchProfile
    }

    /// What a map job needs to run once it has listed its inputs.
    private struct MapTask {
        var prompt: String
        var web: (allowed: Bool, unavailable: String?, note: String?)
        var noProjectFiles: Bool
    }

    private typealias MapRunSummary = (added: Int, updated: Int, lost: Int)

    /// The map as the file holds it now, or `fallback` when it cannot be read.
    private static func currentMap(of file: URL, in maps: ResearchMapController, else fallback: ResearchMap) -> ResearchMap {
        guard case .success(let map)? = maps.text(of: file).map({ ResearchMap.parse($0) }) else { return fallback }
        return map
    }

    /// Adds a job to the bar; `prepare` builds the prompt (it may take a while for big folders);
    /// the agent's node lines are applied to the map while it works, in batches.
    private func launchMapRun(_ run: MapRunRequest, prepare: @escaping (JobHandle) async -> MapTask) {
        launch(kind: run.kind, file: run.file, title: run.title) { [weak self] job in
            guard let self, let maps = self.maps else { return nil }
            let driver = MapRunDriver(file: run.file, root: run.root, mode: run.mode, maps: maps, webAllowed: run.profile.webAllowed)
            let task = await prepare(job)
            let single = run.mode.singleNode != nil
            let system = ResearchMapPrompt.system(web: task.web.allowed, webRules: ResearchPrompt.webRules, languageLine: ResearchPrompt.languageLine, singleNode: single)
            let stream = driver.stream
            let agent = AgentRun(prompt: task.prompt, root: run.root, web: task.web.allowed, system: system,
                                 writing: single ? "Updating the node" : "Building the map",
                                 toolOverride: run.profile.tool, operation: .researchMap, detail: single ? "node" : "")
            let outcome = await job.run(agent, observers: AgentRunObservers(onText: { stream.feed($0) },
                                                                            onQuery: { stream.query($0) }))
            let summary = driver.finish(outcome: outcome)
            let reason = Self.mapRunReason(outcome, task: task, summary: summary, mode: run.mode)
            if let problem = Self.closeMapRun(run, task: task, reason: reason, maps: maps) { return problem }
            return Self.mapRunMessage(run.mode, reason: reason, outcome: outcome, summary: summary)
        }
    }

    private static func mapRunReason(_ outcome: JobOutcome, task: MapTask, summary: MapRunSummary,
                                     mode: ResearchMapRun.Mode) -> String? {
        if let reason = incompleteReason(outcome, web: task.web) { return reason }
        if summary.lost > 0 { return "the map file could not be read, so \(summary.lost) nodes were not saved" }
        return mode.isResearch && summary.added == 0 ? "the assistant wrote no map nodes" : nil
    }

    /// The last write of a run: its notes and, for a research, its status. Returns the problem when the map could not
    /// take it (the Markdown source holds text that is not a map, or the disk refused the write); the status is then
    /// settled the next time the map is shown.
    private static func closeMapRun(_ run: MapRunRequest, task: MapTask, reason: String?,
                                    maps: ResearchMapController) -> String? {
        let final = maps.update(run.file) { map in
            if run.mode.isResearch { map.noteRunLimits(web: task.web, noProjectFiles: task.noProjectFiles) }
            switch run.mode {
            case .research, .continuation:
                if let reason { map.markIncomplete(reason) } else { map.markComplete() }
            case .develop, .describe, .correct, .investigate:
                break
            }
        }
        switch final {
        case .rejected(let problem), .unreadable(let problem):
            return "The research map could not be updated at the end of the run: \(problem)"
        case .done:
            return nil
        }
    }

    /// What the jobs bar says when the run is over; nil when there is nothing to say.
    private static func mapRunMessage(_ mode: ResearchMapRun.Mode, reason: String?, outcome: JobOutcome,
                                      summary: MapRunSummary) -> String? {
        switch mode {
        case .develop:
            if let reason = reason ?? outcome.failure {
                return "Developing the branch stopped: \(reason). The nodes received are kept."
            }
            return summary.added == 0 ? "The assistant added no nodes to this branch." : nil
        case .describe, .correct, .investigate:
            if let reason = reason ?? outcome.failure { return "The action stopped: \(reason). The node is unchanged." }
            return summary.updated == 0 ? "The assistant changed nothing on this node." : nil
        case .research, .continuation:
            return reason.map { "Research saved as incomplete: \($0)" }
        }
    }
}
