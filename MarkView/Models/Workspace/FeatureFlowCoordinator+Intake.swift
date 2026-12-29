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
    let started = Date()
    /// Why it was not made; nil while the assistant works on it.
    var failure: String?

    /// Its assistant call, with a key of its own: several of one kind are made side by side.
    var key: String { "\(kind.call ?? kind.rawValue):\(id.uuidString.prefix(8))" }

    /// The first words of the person's text, which tell one from another in a list.
    var summary: String {
        let line = material.input.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return line.count > 60 ? line.prefix(60).trimmingCharacters(in: .whitespaces) + "…" : line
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
        let making = IntakeMaking(kind: kind, material: material)
        makings.append(making)
        requests.intake = nil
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

    private func make(_ making: IntakeMaking, onCreated: (FeatureAssistant.IntakeOutcome) -> Void) async -> FeatureAssistant.IntakeOutcome? {
        let assistant = features.assistant
        let material = making.material
        switch making.kind {
        case .feature:
            return await assistant.filingAssumptions {
                await assistant.newFeature(from: material.input, attachments: material.attachments, linkedIssue: material.linkedIssue,
                                           key: making.key)
            }
        case .quickFeature:
            return await assistant.newQuickFeature(from: material.input, attachments: material.attachments,
                                                   linkedIssue: material.linkedIssue, key: making.key, onCreated: onCreated)
        case .bug:
            return await assistant.filingAssumptions {
                await assistant.newBug(from: material.input, attachments: material.attachments, linkedIssue: material.linkedIssue,
                                       commentOnIssue: material.commentOnIssue, key: making.key)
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
