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

    /// The sheet's "Create" for a feature or a bug: the assistant makes it from `material`, then the window shows what it made and the sheet
    /// closes (`intakeFinished`). One sheet at a time per window; closing the folder ends the work. A quick feature closes the sheet as
    /// soon as its specification is written and finishes in the background: its preview takes minutes. `finished` is told once, with
    /// why nothing was made, or with nil when something was made or the work ended with the folder.
    func submitIntake(_ kind: IntakeKind, _ material: IntakeMaterial, finished: @escaping @MainActor (String?) -> Void) {
        guard !sheetAwaitsIntake else {
            finished("A new feature or bug is already being made — wait for it to finish.")
            return
        }
        sheetAwaitsIntake = true
        // A quick feature that goes on in the background keeps its own key, so that the next intake does not replace it.
        let key = "intake-\(UUID().uuidString)"
        tasks.store(Task { [weak self] in
            guard let self else { return }
            var shown = false
            // Shows what was made and closes the sheet, once.
            let show: (FeatureAssistant.IntakeOutcome) -> Void = { outcome in
                guard !shown else { return }
                shown = true
                self.sheetAwaitsIntake = false
                self.requests.intake = nil
                self.intakeFinished(kind, outcome: outcome)
                finished(nil)
            }
            let assistant = self.features.assistant
            let outcome: FeatureAssistant.IntakeOutcome?
            switch kind {
            case .feature:
                outcome = await assistant.filingAssumptions {
                    await assistant.newFeature(from: material.input, attachments: material.attachments, linkedIssue: material.linkedIssue)
                }
            case .quickFeature:
                outcome = await assistant.newQuickFeature(from: material.input, attachments: material.attachments,
                                                          linkedIssue: material.linkedIssue, onCreated: show)
            case .bug:
                outcome = await assistant.filingAssumptions {
                    await assistant.newBug(from: material.input, attachments: material.attachments, linkedIssue: material.linkedIssue,
                                           commentOnIssue: material.commentOnIssue)
                }
            case .understand, .research: outcome = nil
            }
            // Shown already: the files the background steps added appear in the tree; the window stays where the person is.
            guard !shown else { return self.project.refreshFileTree() }
            self.sheetAwaitsIntake = false
            guard !Task.isCancelled else { return finished(nil) }
            guard let outcome else { return finished(assistant.error ?? "The assistant did not answer.") }
            show(outcome)
        }, for: key)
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
