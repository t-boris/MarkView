import Foundation

/// The runs of a session: the progress the studio shows while the assistant works, and building the prototype.
extension PrototypeSession {
    // MARK: - Runs

    /// Events of a run, applied on the main actor. A build's milestones become versions unless `milestones` is
    /// off: a sync records one version at its end, not the shell on its way (REQ-006).
    func stageReporter(milestones: Bool = true) -> PrototypeAI.Stage {
        { [weak self] event in Task { @MainActor in self?.receive(event, milestones: milestones) } }
    }

    /// An event that arrives after its run ended changes nothing.
    private func receive(_ event: PrototypeAI.Event, milestones: Bool) {
        guard stage != nil else { return }
        apply(event, milestones: milestones)
    }

    private func apply(_ event: PrototypeAI.Event, milestones: Bool) {
        switch event {
        case .status(let text): stage = text
        case .log(let text): log(text)
        case .step(let text): stage = text; log(text)
        case .phase(let text): phase = text; log(text)
        case .plan(let title, let summary, let assumptions, let planned):
            adoptPlan(title: title, summary: summary, assumptions: assumptions, planned: planned)
        case .screen(let id, let state): updateScreen(id, state)
        case .component(let path, let state): updateComponent(path, state)
        case .written: reloadPreview()
        case .milestone(let summary): acceptMilestone(summary, when: milestones)
        }
    }

    private func adoptPlan(title: String, summary: String, assumptions: [String], planned: [PrototypeAI.PlannedScreen]) {
        if !title.isEmpty { manifest.title = title }
        manifest.screens = planned.map(\.name)
        manifest.assumptions = assumptions
        screens = planned.map { ScreenProgress(id: $0.id, name: $0.name, state: .queued) }
        var text = "Plan: \(planned.count) screens.\n" + planned.map { "• \($0.name): \($0.purpose)" }.joined(separator: "\n")
        if !summary.isEmpty { text = summary + "\n\n" + text }
        messages.append(Message(role: .assistant, text: text))
    }

    private func updateScreen(_ id: String, _ state: PrototypeAI.ScreenState) {
        if let index = screens.firstIndex(where: { $0.id == id }) { screens[index].state = state }
        let done = screens.filter { $0.state == .done }.count
        stage = "Writing the screens (\(done) of \(screens.count) done)"
        let name = screens.first { $0.id == id }?.name ?? id
        switch state {
        case .writing: log("Started: \(name)")
        case .done: log("Done: \(name)")
        case .failed(let problem): log("Failed: \(name) — \(problem)")
        case .queued: break
        }
    }

    /// Isolated component views join the progress list after the screens, under their source path.
    private func updateComponent(_ path: String, _ state: PrototypeAI.ScreenState) {
        let id = "component:" + path
        if let index = screens.firstIndex(where: { $0.id == id }) {
            screens[index].state = state
        } else {
            screens.append(ScreenProgress(id: id, name: "Component \(path)", state: state))
        }
        let components = screens.filter { $0.id.hasPrefix("component:") }
        stage = "Writing the isolated component views (\(components.filter { $0.state == .done }.count) of \(components.count) done)"
        switch state {
        case .writing: log("Started: component \(path)")
        case .done: log("Done: component \(path)")
        case .failed(let problem): log("Could not isolate component \(path) — \(problem)")
        case .queued: break
        }
    }

    private func acceptMilestone(_ summary: String, when wanted: Bool) {
        guard wanted else { return }
        do { try accept(instruction: "", summary: summary) } catch { messages.append(Message(role: .error, text: error.localizedDescription)) }
    }

    func log(_ text: String) {
        guard activity.last?.text != text else { return }
        activity.append(ActivityLine(time: Date(), text: text))
        if activity.count > 300 { activity.removeFirst(activity.count - 300) }
    }

    func beginRun(_ first: String) {
        activity = []
        runStarted = Date()
        stage = first
        log(first)
    }

    func endRun() {
        phase = nil
        screens = []
        stage = nil
        runStarted = nil
        task = nil
    }

    /// Builds the prototype from the sources and the brief: plan, foundation, then the screens side by side.
    func generate() {
        guard !isBusy else { return }
        beginRun(manifest.mode == .code ? "Reading the code" : "Reading the requirements")
        task = Task { [self] in
            defer { endRun() }
            do {
                try FileManager.default.createDirectory(at: PrototypeFiles.site(of: folder), withIntermediateDirectories: true)
                let order = PrototypeAI.BuildOrder(folder: folder, brief: manifest.brief, sources: manifest.sources,
                                                   mode: manifest.mode, codeScope: codeScope)
                let context = PrototypeAI.RunContext(root: root, language: promptLanguage, record: record, stage: stageReporter())
                let built = try await PrototypeAI.build(order, in: context)
                adopt(built)
                await refreshThemes(planned: built.themes, defaultID: built.defaultTheme, persist: false)
                if !built.screens.isEmpty {
                    try accept(instruction: "", summary: "All screens: \(built.screens.joined(separator: ", ")).")
                    await writeBaseline(built)
                }
                messages.append(Message(role: .assistant, text: reply(for: built, opening: "The prototype is ready.")))
                await settleFixAndCompare(language: promptLanguage)
            } catch is CancellationError {
                messages.append(Message(role: .error, text: manifest.version > 0
                    ? "Stopped. What was built so far is kept; ask for the missing screens to continue."
                    : "Stopped."))
            } catch {
                messages.append(Message(role: .error, text: error.localizedDescription))
            }
        }
    }

    /// Puts what a build found into the manifest: screens, assumptions, gaps and components. Gaps and components
    /// are fixed at generation (and at a sync); review edits never change them (DEC-004).
    func adopt(_ built: PrototypeAI.Built) {
        if !built.title.isEmpty { manifest.title = built.title }
        manifest.screens = built.screens + built.failed
        failedScreens = Set(built.failed)
        manifest.assumptions = built.assumptions
        manifest.gaps = built.gaps
        manifest.components = built.components
    }

    /// The assistant's message after a build: summary, screens that failed, assumptions, gaps and components.
    func reply(for built: PrototypeAI.Built, opening: String) -> String {
        var reply = built.summary.isEmpty ? opening : built.summary
        if !built.failed.isEmpty {
            reply += "\n\nThese screens could not be written: \(built.failed.joined(separator: ", ")). Ask me to build them and I will try again."
        }
        if !built.assumptions.isEmpty {
            reply += "\n\nAssumptions I made:\n" + built.assumptions.map { "• \($0)" }.joined(separator: "\n")
        }
        if !built.gaps.isEmpty {
            reply += "\n\nKnown gaps (what the original does that this prototype only simulates or lacks):\n"
                + built.gaps.map { "• \($0)" }.joined(separator: "\n")
        }
        if !built.components.isEmpty {
            let isolated = built.components.filter { $0.page != nil }.count
            reply += "\n\nSource components linked: \(built.components.count) (\(isolated) with an isolated view). "
                + "Use Components in the preview header to see them."
        }
        return reply
    }

    func cancel() { task?.cancel() }
}
