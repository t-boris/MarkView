import Foundation

/// The flow tools of `ControlToolRunner`: take a feature through New Feature → Explore → Review → Plan → Implementation
/// by calling what the Feature panel calls. The AI steps take from seconds to minutes, so a step runs as a `Job` that
/// outlives the request which started it; the request waits for it for `wait_s` and the next call (or
/// `markview_flow_status`) picks the result up.
///
/// What is the person's to decide (an answer, leaving Explore, approving requirements, filing issues, handing work to an
/// agent) needs `by_user: true` — the agent says it asked. `delegate` is the app's own "let the AI decide": the
/// decisions it makes stay proposed until the person accepts them in MarkView.
@MainActor
extension ControlToolRunner {
    /// One AI step started from here.
    final class Job {
        let key: String
        let started = Date()
        var finished: Date?
        /// What it came to, in a sentence; set when it finishes.
        var note = ""
        /// The feature the step made or worked on, when it says so.
        var slug: String?
        var task: Task<Void, Never>?
        init(key: String) { self.key = key }
    }

    /// Per window: the jobs by the assistant's key ("explore:<slug>"), and what the last ones came to.
    private static var jobs: [UUID: [String: Job]] = [:]
    private static var outcomes: [UUID: [String]] = [:]

    // MARK: - Jobs

    /// Start `work` under `key` unless that step is already running. It returns once the assistant shows the step as
    /// running, or it ended.
    static func start(_ target: Target, key: String, _ work: @escaping @MainActor (Job) async -> String) async throws -> Job {
        let assistant = target.workspace.controlFeatures.assistant
        if assistant.isRunning(key) || jobs[target.id]?[key]?.finished == nil && jobs[target.id]?[key] != nil {
            throw Invalid(message: "\(key) is already running. markview_flow_status { wait_s: 60 } waits for it.")
        }
        let job = Job(key: key)
        jobs[target.id, default: [:]][key] = job
        let id = target.id
        job.task = Task { @MainActor in
            let before = assistant.error
            var note = await work(job)
            if assistant.actions[key]?.phase == .failed || (assistant.error != nil && assistant.error != before) {
                note = "\(key) failed: \(assistant.error ?? assistant.actions[key]?.stage ?? "see MarkView")."
            }
            job.note = note
            job.finished = Date()
            outcomes[id, default: []].append(note)
            if outcomes[id, default: []].count > 6 { outcomes[id]?.removeFirst() }
        }
        _ = await waitUntil(3) { assistant.isRunning(key) || job.finished != nil }
        return job
    }

    /// Wait for `job` for `seconds`, then say how it stands.
    static func settle(_ target: Target, _ job: Job, seconds: Int, slug: String?) async -> Reply {
        let finished = await waitUntil(Double(seconds)) { job.finished != nil }
        var out: String
        if finished {
            out = job.note
        } else {
            let assistant = target.workspace.controlFeatures.assistant
            let stage = assistant.actions[job.key]?.stage ?? "working"
            let seconds = Int(Date().timeIntervalSince(job.started))
            out = "\(job.key) is still running (\(stage), \(seconds) s). "
            out += "markview_flow_status { wait_s: 60 } waits for it; the result is in MarkView meanwhile."
        }
        if let slug { out += "\n\n" + describe(target, slug) }
        return .init(text: out)
    }

    /// The keys of the AI steps running for `slug` (or all in the window).
    private static func runningKeys(_ assistant: FeatureAssistant, slug: String?) -> [String] {
        assistant.running.union(assistant.preparing).filter { key in
            guard let slug else { return true }
            return key.hasSuffix(":" + slug)
        }.sorted()
    }

    // MARK: - Choosing a feature

    private static func featureLine(_ feature: Feature) -> String {
        "\(feature.slug) — \(feature.title) (\(feature.status))"
    }

    static func feature(_ args: [String: Any], in target: Target) throws -> Feature {
        let store = target.workspace.controlFeatures
        guard store.root != nil else { throw Invalid(message: "Window \(target.shortID) has no project open.") }
        let query = try ProjectAgentTools.text(args, "feature").lowercased()
        let all = store.features
        if query.isEmpty {
            if let slug = store.activeSlug, let feature = store.feature(slug) { return feature }
            if all.count == 1 { return all[0] }
            var message = "Name the feature (`feature`: its slug or a part of its title)."
            message += all.isEmpty ? " There is none yet: markview_flow_new." : "\n" + all.map(featureLine).joined(separator: "\n")
            throw Invalid(message: message)
        }
        let groups = [all.filter { $0.slug.lowercased() == query },
                      all.filter { $0.slug.lowercased().hasPrefix(query) },
                      all.filter { $0.slug.lowercased().contains(query) || $0.title.lowercased().contains(query) }]
        for group in groups where !group.isEmpty {
            if group.count == 1 { return group[0] }
            throw Invalid(message: "“\(query)” matches several features:\n" + group.map(featureLine).joined(separator: "\n"))
        }
        var message = "No feature matches “\(query)”."
        if !all.isEmpty { message += "\n" + all.map(featureLine).joined(separator: "\n") }
        throw Invalid(message: message)
    }

    static func requirePerson(_ args: [String: Any], _ what: String, answer: Bool = false) throws {
        guard args["by_user"] as? Bool == true else {
            var message = "\(what) is the person's decision. Ask them, then call again with by_user: true."
            if answer { message += " (`delegate` lets the AI decide instead, kept as a proposed decision.)" }
            throw Invalid(message: message)
        }
    }

    // MARK: - What a feature looks like

    static func openFindings(_ feature: Feature) -> [FeatureObject] {
        feature.list(.finding).filter { !$0.isClosed }
    }

    private static func snapshot(_ target: Target, _ feature: Feature) -> ControlAgentTools.FlowSnapshot {
        let assistant = target.workspace.controlFeatures.assistant
        let requirements = feature.activeRequirements
        let issues = feature.planIssues
        return .init(slug: feature.slug, status: feature.status,
                     running: runningKeys(assistant, slug: feature.slug),
                     openQuestions: feature.openQuestions.count, understood: feature.discoveryDone, pastExplore: target.workspace.controlFeatures.isPastExplore(feature),
                     implementationStarted: target.workspace.controlFeatures.hasImplementationStarted(feature),
                     requirements: requirements.count, draftRequirements: requirements.filter { $0.status == "draft" }.count,
                     openFindings: openFindings(feature).count, planIssues: issues.count,
                     issuesFiled: issues.filter { $0.github != nil }.count, gitHubReady: assistant.gitHubClient() != nil)
    }

    private static func questionLines(_ question: FeatureObject) -> String {
        let blocking = question.isBlocking ? " [blocking]" : ""
        var out = "\(question.id)\(blocking) — \(question.title)\n"
        let text = question.section("Question")
        if !text.isEmpty, text != question.title { out += "    \(text.prefix(400).replacingOccurrences(of: "\n", with: " "))\n" }
        for option in question.front["options"]?.list ?? [] {
            out += "    \(option["label"]?.string ?? "?"). \(option["text"]?.string ?? "")\n"
        }
        let recommended = question.front.string("recommended")
        if !recommended.isEmpty { out += "    recommended: \(recommended)\n" }
        return out
    }

    /// The feature as the agent needs to see it: where it stands, what is open, what to do next.
    static func describe(_ target: Target, _ slug: String) -> String {
        guard let feature = target.workspace.controlFeatures.feature(slug) else { return "Feature \(slug) is gone." }
        let snap = snapshot(target, feature)
        var out = "\(feature.slug) — \(feature.title)\n"
        out += "Status: \(feature.status) · readiness \(feature.readiness)% · requirements \(snap.requirements) (\(snap.draftRequirements) draft)"
        out += " · findings open \(snap.openFindings) · plan \(snap.planIssues) issue(s), \(snap.issuesFiled) filed\n"
        if !snap.running.isEmpty {
            let assistant = target.workspace.controlFeatures.assistant
            let labels = snap.running.map { key -> String in
                guard let action = assistant.actions[key] else { return key }
                return "\(key) (\(action.stage), \(Int(Date().timeIntervalSince(action.started))) s)"
            }
            out += "Running: \(labels.joined(separator: ", "))\n"
        }
        let open = feature.openQuestions
        if !open.isEmpty { out += "\nOpen questions:\n" + open.map(questionLines).joined() }
        let findings = openFindings(feature)
        if !findings.isEmpty {
            let lines = findings.prefix(8).map { finding -> String in
                "  \(finding.id) [\(finding.front.string("severity"))] \(finding.title)"
            }
            out += "\nOpen findings:\n\(lines.joined(separator: "\n"))\n"
            if findings.count > 8 { out += "  …and \(findings.count - 8) more\n" }
        }
        out += "\nNext: " + ControlAgentTools.advice(snap)
        return out
    }

    // MARK: - Tools

    static func flowStatus(_ target: Target, _ args: [String: Any]) async throws -> Reply {
        let workspace = target.workspace
        let store = workspace.controlFeatures
        guard store.root != nil else { throw Invalid(message: "Window \(target.shortID) has no project open. markview_open_project first.") }
        let slug = try ProjectAgentTools.text(args, "feature").isEmpty ? nil : feature(args, in: target).slug
        let waitSeconds = ControlAgentTools.seconds(args["wait_s"], default: 0)
        if waitSeconds > 0 {
            _ = await waitUntil(Double(waitSeconds)) { runningKeys(store.assistant, slug: slug).isEmpty }
        }
        var out = ""
        let notes = outcomes[target.id] ?? []
        if !notes.isEmpty { out += "Recent results:\n" + notes.map { "  \($0)" }.joined(separator: "\n") + "\n\n" }
        if let slug {
            return .init(text: out + describe(target, slug))
        }
        let features = store.features
        out += "Window \(target.shortID) — \(workspace.projectFolder?.path ?? "")\nFeatures: \(features.count), bugs: \(store.bugs.count)\n"
        for feature in features { out += "  \(featureLine(feature)) · readiness \(feature.readiness)%\n" }
        let running = runningSteps(store.assistant)
        if !running.isEmpty { out += "Running: " + running.joined(separator: ", ") + "\n" }
        out += features.isEmpty ? "\nNext: markview_flow_new { idea } starts a feature." : "\nNext: markview_flow_status { feature } for one of them, or markview_flow_new."
        return .init(text: out)
    }

    static func flowNew(_ target: Target, _ args: [String: Any]) async throws -> Reply {
        let workspace = target.workspace
        guard workspace.controlFeatures.root != nil else { throw Invalid(message: "Window \(target.shortID) has no project open. markview_open_project first.") }
        let idea = try ProjectAgentTools.text(args, "idea", required: true)
        let quick = args["quick"] as? Bool == true
        let assistant = workspace.controlFeatures.assistant
        let kind: IntakeKind = quick ? .quickFeature : .feature
        let job = try await start(target, key: quick ? "intake:quick-feature" : "intake:feature") { job in
            let outcome = quick ? await assistant.newQuickFeature(from: idea, attachments: [])
                                : await assistant.filingAssumptions { await assistant.newFeature(from: idea, attachments: []) }
            guard let outcome else { return "The assistant did not write the feature: \(assistant.error ?? "no answer.")" }
            workspace.controlIntakeFinished(kind, outcome: outcome)
            job.slug = outcome.feature
            return "Created feature \(outcome.feature ?? "?")." + (outcome.note.map { " " + $0 } ?? "")
        }
        let reply = await settle(target, job, seconds: ControlAgentTools.seconds(args["wait_s"]), slug: nil)
        // A finished intake made a feature: show where it stands.
        if job.finished != nil, let slug = job.slug, workspace.controlFeatures.feature(slug) != nil {
            return .init(text: reply.text + "\n\n" + describe(target, slug))
        }
        return reply
    }

    // MARK: - Handing work to an agent

    /// The terminal that gets the work: the one named (idle), else a new one with `tool`.
    private static func workTerminal(_ target: Target, _ args: [String: Any], caller: Caller) async throws -> TerminalSession {
        if !(try ProjectAgentTools.text(args, "terminal")).isEmpty {
            let session = try terminal(target, args, caller: caller, forInput: true)
            if session.exitCode != nil { throw Invalid(message: "The agent in “\(session.title)” has exited.") }
            if isWorking(session, in: target.workspace) {
                throw Invalid(message: "“\(session.title)” is working (\(state(of: session, in: target.workspace))). Name another terminal, or leave `terminal` out for a new one.")
            }
            return session
        }
        return try await startTerminal(target, tool: chosenTool(args, in: target.workspace), resume: false)
    }

    static func flowImplement(_ target: Target, _ args: [String: Any], caller: Caller) async throws -> Reply {
        try requirePerson(args, "Starting an implementation")
        let feature = try feature(args, in: target)
        guard target.workspace.controlFeatures.isPastExplore(feature) else {
            throw Invalid(message: "\(feature.slug) is still in Explore (\(feature.status)). Finish discovery and review it first.\n\n" + describe(target, feature.slug))
        }
        let workspace = target.workspace
        // A UI feature without a working HTML preview is not handed over: no terminal is opened for it.
        if let refusal = workspace.controlFeatures.lifecycle.previewStartRefusal(feature.slug) {
            throw Invalid(message: "\(feature.slug) was not handed to implementation. \(refusal)")
        }
        let session = try await workTerminal(target, args, caller: caller)
        let done = DefinitionOfDone.load(root: workspace.projectFolder)
        workspace.controlStartImplementation(feature.folder, done: done, in: session)
        lastSent[session.id] = Date()
        let id = ControlAgentTools.shortID(session.id.uuidString)
        var text = "Gave \(feature.slug) to \(session.profile.title) in terminal \(id) as a goal with the project's definition of done; it is pasted once the agent is ready.\n"
        text += "Follow it: markview_agent_wait { terminal: \"\(id)\" } and markview_agent_read. A first run may ask to trust the folder (markview_agent_key enter). "
        text += "MarkView completes implemented from git and GitHub; verified is recorded by a person, or by an agent with evidence."
        if case .working(let link)? = workspace.controlFeatures.lifecycle.previewEvidence(.feature, feature.slug) {
            text += "\n" + FeaturePreview.reviewReminder(link: link)
        }
        return .init(text: text)
    }

    static func flowFixBug(_ target: Target, _ args: [String: Any], caller: Caller) async throws -> Reply {
        try requirePerson(args, "Fixing a bug with an agent")
        let key = try ProjectAgentTools.text(args, "bug", required: true)
        let store = target.workspace.controlFeatures
        guard let bug = store.bugs.first(where: { $0.key.caseInsensitiveCompare(key) == .orderedSame }) else {
            var message = "No bug report “\(key)”."
            if !store.bugs.isEmpty { message += " Bugs: \(store.bugs.prefix(20).map(\.key).joined(separator: ", "))." }
            throw Invalid(message: message)
        }
        let session = try await workTerminal(target, args, caller: caller)
        target.workspace.controlFixBug(bug.url, in: session)
        lastSent[session.id] = Date()
        let id = ControlAgentTools.shortID(session.id.uuidString)
        return .init(text: "Gave \(bug.key) (\(bug.title)) to \(session.profile.title) in terminal \(id); the report is marked fixing. Follow it with markview_agent_wait { terminal: \"\(id)\" }.")
    }

    static func flowStop(_ target: Target, _ args: [String: Any]) throws -> Reply {
        let assistant = target.workspace.controlFeatures.assistant
        let slug = try ProjectAgentTools.text(args, "feature").isEmpty ? nil : feature(args, in: target).slug
        let keys = runningKeys(assistant, slug: slug)
        guard !keys.isEmpty else {
            let scope = slug.map { " for \($0)" } ?? ""
            return .init(text: "Nothing is running\(scope).")
        }
        for key in keys { assistant.stopAction(key) }
        return .init(text: "Asked to stop: \(keys.joined(separator: ", ")).")
    }
}
