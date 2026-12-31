import Foundation
#if canImport(MarkViewCore)
#endif

/// What the person gave the intake sheet to make a feature or a bug from.
struct IntakeMaterial {
    let input: String
    let attachments: [URL]
    let linkedIssue: Int?
    /// Whether the linked issue is told about the bug made from it.
    let commentOnIssue: Bool
}

/// A feature or a bug the assistant makes behind the window from what the person gave the sheet, or one it did not make.
struct IntakeMaking: Identifiable {
    let id = UUID()
    let kind: IntakeKind
    let material: IntakeMaterial
    /// Its steps in order (`FeatureAssistant.intakeSteps`), the one that runs and when that one began.
    let steps: [IntakeStep]
    let started = Date()
    var step = IntakeStep.writing
    var stepStarted = Date()
    /// How long the assistant's own step usually takes, from the log of past calls; nil until the log is read, and when it holds
    /// too few such calls.
    var usual: TimeInterval?
    /// Why it was not made; nil while the assistant works on it.
    var failure: String?

    /// Its assistant call, with a key of its own: several of one kind are made side by side.
    var key: String { "\(kind.call?.rawValue ?? kind.rawValue):\(id.uuidString.prefix(8))" }

    /// The first words of the person's text, which tell one from another in a list.
    var summary: String {
        let line = material.input.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return line.count > 60 ? line.prefix(60).trimmingCharacters(in: .whitespaces) + "…" : line
    }
}

/// What the window says about a feature or a bug that is being made (`FeatureFlowCoordinator.progress`).
struct IntakeProgress: Equatable {
    /// The kind and the first words of the request: "New Feature · Export the list as CSV".
    let title: String
    /// The step that runs: "Step 1 of 3 · Writing the specification"; without the count when it is the only step.
    let step: String
    /// What the assistant is at inside its call ("Reading project files"), and which assistant and model it is; nil outside the call.
    let activity: String?
    let assistant: String?
    /// The steps done and the steps in all.
    let done: Int
    let count: Int
    let started: Date
    let stepStarted: Date
    /// How long the running step usually takes; nil when nobody knows.
    let usual: TimeInterval?
    /// Whether it can be stopped now: while the assistant's call runs. After it the item exists, and its last steps are short.
    let stops: Bool

    /// "Step 2 of 3", for where the step's name does not fit; nil when the making has one step.
    var stepNumber: String? { count > 1 ? "Step \(done + 1) of \(count)" : nil }

    /// The clock of the making and, when it is known, the usual time of the running step: "1:12 · usually about 1.5 min".
    func time(at now: Date) -> String {
        let clock = Self.clock(now.timeIntervalSince(started))
        return usual.map { "\(clock) · usually \(Self.about($0))" } ?? clock
    }

    /// The part of the making that is behind it, 0...1: the steps done, and of the running step the part of its usual time that
    /// has passed (never all of it: the step ends when it ends). A step with no usual time adds nothing until it is done.
    func fraction(at now: Date) -> Double {
        guard count > 0 else { return 0 }
        let running = usual.map { $0 > 0 ? min(max(now.timeIntervalSince(stepStarted), 0) / $0, 0.95) : 0 } ?? 0
        return (Double(done) + running) / Double(count)
    }

    /// "0:07", "1:12", "12:05".
    static func clock(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds))
        return "\(whole / 60):" + String(format: "%02d", whole % 60)
    }

    /// "about 50 s", "about 1.5 min", "about 2 min": seconds to the nearest five under a minute, then half minutes.
    static func about(_ seconds: TimeInterval) -> String {
        guard seconds >= 57.5 else { return "about \(max(5, Int((seconds / 5).rounded()) * 5)) s" }
        let halves = Int((seconds / 30).rounded())
        return halves.isMultiple(of: 2) ? "about \(halves / 2) min" : "about \(halves / 2).5 min"
    }
}

/// The intake that starts a feature, a bug or a research.
extension FeatureFlowCoordinator {
    // MARK: - Intake

    /// "New Feature / New Bug from #n": the issue's text and comments as the material, linked.
    func startIntake(_ kind: IntakeKind, fromIssue number: Int) {
        // The sheet opens at once and loads the issue itself (with a spinner).
        requests.intake = IntakeRequest(kind: kind, linkedIssue: number, loadIssue: number)
    }

    /// "New … from this pull request": its description as the material (a new issue is filed).
    func startIntake(_ kind: IntakeKind, fromPullRequest pr: GHPullRequest) {
        requests.intake = IntakeRequest(kind: kind, text: "Pull request #\(pr.number): \(pr.title) (\(pr.headRefName) → \(pr.baseRefName))",
                                        loadPullRequest: pr.number)
    }

    /// "New … from this document": the document is the material (attached, so the AI reads it whole).
    func startIntake(_ kind: IntakeKind, fromDocument url: URL) {
        let path = project.relativePath(of: url)
        let lead: String
        switch kind {
        case .feature, .quickFeature: lead = "Build a feature from the document \(path) (attached)."
        case .bug: lead = "The document \(path) (attached) describes a problem to analyze as a bug."
        case .understand: lead = "What implements \(path) in this project, and how do the documented parts work in the code?"
        case .research: lead = "Review \(path): "
        }
        switch kind {
        case .understand: requests.intake = IntakeRequest(kind: kind, text: lead)
        case .research: requests.intake = IntakeRequest(kind: kind, text: lead, targets: [url])
        default: requests.intake = IntakeRequest(kind: kind, text: lead, attachments: [url])
        }
    }

    /// New Research (replaces the Deep Research AI tool, DEC-010): the intake sheet, with the open document as its first target.
    func newResearch() {
        requests.intake = IntakeRequest(kind: .research)
    }

    func startResearch(fromFolder folder: URL) {
        requests.intake = IntakeRequest(kind: .research, text: "Review the documents in \(project.relativePath(of: folder)) and its subfolders: ", targets: [folder])
    }

    /// The sheet's "Create" for a feature or a bug: the sheet closes at once and the assistant makes it from `material` behind the
    /// window, which stays free; several are made side by side. When one is made the window shows it (`intakeFinished`): a quick
    /// feature as soon as its specification is written, its preview takes minutes more. One that is not made stays in `makings`
    /// with the reason, and `reopen` gives its text and files back to the sheet. Closing the folder ends the work and keeps nothing.
    func submitIntake(_ kind: IntakeKind, _ material: IntakeMaterial) {
        let steps = features.assistant.intakeSteps(kind, linkedIssue: material.linkedIssue, commentOnIssue: material.commentOnIssue)
        let making = IntakeMaking(kind: kind, material: material, steps: steps)
        makings.append(making)
        requests.intake = nil
        readUsualTime(of: making)
        tasks.store(Task { [weak self] in
            guard let self else { return }
            var shown = false
            // Shows what was made, once.
            let show: (FeatureAssistant.IntakeOutcome) -> Void = { outcome in
                guard !shown else { return }
                shown = true
                self.makings.removeAll { $0.id == making.id }
                self.intakeFinished(kind, outcome: outcome)
            }
            let outcome = await self.make(making, onCreated: show)
            // Shown already: the files the later steps added appear in the tree; the window stays where the person is.
            guard !shown else { return self.project.refreshFileTree() }
            guard !Task.isCancelled else { return self.makings.removeAll { $0.id == making.id } }
            guard let outcome else { return self.keepUnmade(making) }
            show(outcome)
        }, for: "intake-\(making.id.uuidString)")
    }

    /// How long the assistant's step of such a making usually takes, read from the usage ledger off the main thread.
    private func readUsualTime(of making: IntakeMaking) {
        guard let work = making.kind.call, let root = project.root else { return }
        tasks.store(Task { [weak self] in
            let usual = await Task.detached {
                AssistantUsage.ledger.usualSeconds(of: work.rawValue, project: AssistantUsage.project(root))
            }.value
            guard let self, let index = self.makings.firstIndex(where: { $0.id == making.id }) else { return }
            self.makings[index].usual = usual
        }, for: "intake-usual-\(making.id.uuidString)")
    }

    /// The making began `step`.
    private func reached(_ step: IntakeStep, by making: IntakeMaking) {
        guard let index = makings.firstIndex(where: { $0.id == making.id }), makings[index].step != step else { return }
        makings[index].step = step
        makings[index].stepStarted = Date()
    }

    /// What the window says about `making` now; nil for one that was not made. The assistant's live activity is read from its
    /// call, so a view that shows this observes the assistant too.
    func progress(of making: IntakeMaking) -> IntakeProgress? {
        guard making.failure == nil else { return nil }
        let call = features.assistant.actions[making.key]
        let position = making.steps.firstIndex(of: making.step) ?? 0
        let name = making.kind.title(of: making.step)
        let writing = making.step == .writing
        return IntakeProgress(title: making.summary.isEmpty ? making.kind.title : "\(making.kind.title) · \(making.summary)",
                              step: making.steps.count > 1 ? "Step \(position + 1) of \(making.steps.count) · \(name)" : name,
                              activity: writing ? call?.stage : nil, assistant: writing ? call?.assistant : nil,
                              done: position, count: making.steps.count, started: making.started, stepStarted: making.stepStarted,
                              usual: writing ? making.usual : nil, stops: writing)
    }

    private func make(_ making: IntakeMaking, onCreated: (FeatureAssistant.IntakeOutcome) -> Void) async -> FeatureAssistant.IntakeOutcome? {
        let assistant = features.assistant
        let material = making.material
        let onStep: (IntakeStep) -> Void = { self.reached($0, by: making) }
        switch making.kind {
        case .feature:
            return await assistant.filingAssumptions {
                await assistant.newFeature(from: material.input, attachments: material.attachments, linkedIssue: material.linkedIssue,
                                           key: making.key, onStep: onStep)
            }
        case .quickFeature:
            return await assistant.newQuickFeature(from: material.input, attachments: material.attachments,
                                                   linkedIssue: material.linkedIssue, key: making.key, onCreated: onCreated)
        case .bug:
            return await assistant.filingAssumptions {
                await assistant.newBug(from: material.input, attachments: material.attachments, linkedIssue: material.linkedIssue,
                                       commentOnIssue: material.commentOnIssue, key: making.key, onStep: onStep)
            }
        case .understand, .research: return nil
        }
    }

    /// The assistant did not make it: it stays in the list with the reason. The reason is told there, so the call's own card goes.
    private func keepUnmade(_ making: IntakeMaking) {
        let assistant = features.assistant
        let call = assistant.actions[making.key]
        let reason: String?
        switch call?.phase {
        case .stopped: reason = "Stopped before it was made."
        case .failed: reason = call?.stage
        default: reason = assistant.error
        }
        assistant.dismissAction(making.key)
        guard let index = makings.firstIndex(where: { $0.id == making.id }) else { return }
        makings[index].failure = reason ?? "The assistant did not answer."
    }

    /// "Stop" on one that is being made: the assistant's call ends, and it stays in the list as not made.
    func stop(_ making: IntakeMaking) {
        features.assistant.stopAction(making.key)
    }

    /// "Open Again" on one that was not made: the sheet returns with its text, its files and the reason.
    func reopen(_ making: IntakeMaking) {
        guard let index = makings.firstIndex(where: { $0.id == making.id && $0.failure != nil }) else { return }
        let unmade = makings.remove(at: index)
        requests.intake = IntakeRequest(kind: unmade.kind, text: unmade.material.input, linkedIssue: unmade.material.linkedIssue,
                                        attachments: unmade.material.attachments, commentOnIssue: unmade.material.commentOnIssue,
                                        failure: unmade.failure)
    }

    /// "Dismiss" on one that was not made: its text and files are given up.
    func dismiss(_ making: IntakeMaking) {
        makings.removeAll { $0.id == making.id && $0.failure != nil }
    }

    /// The open folder, for the sheets that suggest paths in it; nil while nothing is open.
    var projectRoot: URL? { project.root }

    /// Whether the assistant's terminal is working: a batch of bugs is not handed to it then. Read when the view draws; the terminal's
    /// activity is not observed.
    var assistantIsBusy: Bool { assistants.assistantIsBusy }

    /// Documents a new research starts with (DEC-009): the open document when it is a file in the folder.
    var researchDefaultTargets: [URL] {
        guard let root = project.root, let tab = tabs?.activeTab, tab.isFileBacked,
              ResearchJobs.relative(tab.url, to: root) != nil else { return [] }
        return [tab.url]
    }
}
