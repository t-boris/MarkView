import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// "Implement with AI", "Fix with AI", conflict resolution and the batch of bugs.
extension FeatureFlowCoordinator {
    // MARK: - Hand-offs to the assistant

    /// Implement with AI: in a project the person first sees the definition of done for this run (and may change it); without a project
    /// folder the standard one is used at once.
    func implementWithAI(_ url: URL) {
        guard !previewBlocksHandoff(of: url) else { return }
        if project.aiProject != nil { requests.doneRequest = url } else { startImplementation(url, done: .standard) }
    }

    /// What the Definition of Done sheet needs to recommend a mode (REQ-001): the feature's plan issues and approved requirements, and
    /// the delivery rules of its process. nil for a document that is not a feature folder.
    func launchOptions(for url: URL) -> ImplementationLaunchOptions? {
        guard let feature = feature(at: url) else { return nil }
        let approved = feature.list(.requirement).filter { $0.status == "approved" }.count
        return ImplementationLaunchOptions(specification: .init(planIssues: feature.planIssues.map(\.id), approvedRequirements: approved),
                                           rules: features.lifecycle.deliveryRules(.feature, feature.slug))
    }

    /// The feature a managed Cockpit run implements, with the checklist the person reviewed and where it disagrees with the project's
    /// rules (REQ-001, REQ-004), and the goal its plan is written for.
    func cockpitLaunch(for url: URL, done: DefinitionOfDone) -> (feature: CockpitFeatureContext, goal: String)? {
        guard let feature = feature(at: url), !previewBlocksHandoff(of: url) else { return nil }
        let rules = features.lifecycle.deliveryRules(.feature, feature.slug)
        let path = project.relativePath(of: feature.folder)
        let context = CockpitFeatureContext(slug: feature.slug, title: feature.title, folder: path, branch: CockpitFeatureContext.branch(for: feature.slug),
                                            done: done, mandatory: ImplementationDeliveryRules.mandatory(rules: rules),
                                            conflicts: ImplementationDeliveryRules.conflicts(done: done, rules: rules))
        return (context, "Implement what \(path) specifies and verify the implementation against the specification.")
    }

    /// A UI feature whose required HTML preview is missing or does not open is not handed to implementation: nothing is sent,
    /// the feature stays as it is and the feature panel names the problem (feature required-html-previews-for-ui-features).
    private func previewBlocksHandoff(of url: URL) -> Bool {
        guard let slug = feature(at: url)?.slug, let refusal = features.lifecycle.previewStartRefusal(slug) else { return false }
        features.lastError = refusal
        return true
    }

    /// The HTML preview a reviewer looks at before the hand-off of the feature at `url`: its file and the link the overview
    /// gives; nil when the feature needs none or the link does not open.
    func previewToReview(for url: URL) -> (file: URL, link: String)? {
        guard let feature = feature(at: url), FeaturePreview.changesUI(feature.front) == true,
              case .opens(let link, let file) = FeaturePreview.check(overview: feature.overviewBody, folder: feature.folder) else { return nil }
        return (file, link)
    }

    /// Shows the rendered HTML preview of the feature at `url` in a browser tab; the feature panel says why when it cannot.
    func openPreview(of url: URL) {
        guard let feature = feature(at: url) else { return }
        let check = FeaturePreview.check(overview: feature.overviewBody, folder: feature.folder)
        if let file = check.file { tabs?.openHTML(file) } else { features.lastError = check.problem }
    }

    private func feature(at url: URL) -> Feature? {
        let target = url.standardizedFileURL.path
        return features.features.first { $0.folder.standardizedFileURL.path == target } ?? features.locate(url)?.feature
    }

    /// Hand a document to the AI to implement, establishing a goal in the receiving assistant. The goal carries the definition of done.
    /// The feature is recorded as "implementation started" with the CLI that got it.
    func startImplementation(_ url: URL, done: DefinitionOfDone, in terminal: TerminalSession? = nil) {
        guard !previewBlocksHandoff(of: url) else { return }
        let path = project.relativePath(of: url)
        let target = url.standardizedFileURL.path
        let slug = features.features.first(where: { $0.folder.standardizedFileURL.path == target })?.slug
            ?? features.locate(url)?.feature.slug
        let block = slug.map { features.lifecycle.handoffBlock(.feature, [$0]) } ?? ""
        guard let session = assistants.sendToAssistant(submit: true, to: terminal, promptFor: { session in
            guard let tool = session.profile.tool else { return nil }
            let prompt = ParallelWork.parts.ask(HandoffPrompt.feature(path, tool: tool, done: done), tool: tool)
            return block.isEmpty ? prompt : prompt + "\n\n" + block
        }) else { return }
        guard let slug else { return }
        // Handed to the assistant: the feature is being implemented (BUG-008). The hand-off that went out is the start
        // evidence; a hand-off that failed above left the status alone.
        features.markImplementing(slug, handoff: session.profile.tool?.displayName ?? "AI assistant")
        TerminalSessionUsage.shared.handed(session.id, task: .feature(slug), work: .coding)
        if let tool = session.profile.tool {
            features.recordImplementationStarted(slug, tool: tool, directory: session.directory, runningSince: session.runningSince)
        }
    }

    /// Hand the conflicted files to the assistant (Git tab → Conflicts → Resolve with AI). It resolves and stages them; committing,
    /// pushing and aborting stay with the person.
    func resolveConflictsWithAI() {
        let files = gitClient.repoStatus.entries(in: .conflicts).map(\.path)
        guard !files.isEmpty else { return }
        guard !assistants.assistantIsBusy else {
            gitClient.lastError = "The assistant is still working. Resolve the conflicts with it when it has finished."
            return
        }
        let prompt = ConflictPrompt.make(files: files, operation: gitClient.operationInProgress, branch: gitClient.branch)
        assistants.sendToAssistant(prompt, submit: true, work: files.count > 1 ? .items : .parts)
    }

    /// Hand a bug report to the assistant in the Terminal tab to fix; the report is marked `fixing`.
    /// `terminal`: the one to fix it in (an agent driving the window names it); else the usual choice.
    func fixBugWithAI(_ url: URL, in terminal: TerminalSession? = nil) {
        let path = project.relativePath(of: url)
        let key = features.bug(at: url)?.key
        // A bug the lifecycle does not let start (already fixed or closed) is not handed over: nothing could mark it.
        if let key, !features.lifecycle.canStartByHandoff(.bug, key) {
            features.lastError = "\(key) is \(features.lifecycle.storedStatus(.bug, key) ?? "not open") and cannot be handed to the assistant to fix. Reopen it first."
            return
        }
        // The report is still changing while the assistant answers in its discussion or investigates it (BUG-141).
        if let key, features.assistant.isWorkingOnBug(key) {
            features.lastError = "\(key) is not handed over yet: the assistant is still answering in its discussion or investigating it. Hand it over when that has finished, or stop it first."
            return
        }
        let block = key.map { features.lifecycle.handoffBlock(.bug, [$0]) } ?? ""
        // Build instructions for the actual receiving terminal after routing picks it, and mark the report
        // fixing only after the prompt went out: a hand-off that failed leaves it open (REQ-003, REQ-006).
        guard let session = assistants.sendToAssistant(submit: true, to: terminal, promptFor: { receiving in
            let base = ParallelWork.parts.ask(HandoffPrompt.bug(path, tool: receiving.profile.tool), tool: receiving.profile.tool)
            return block.isEmpty ? base : base + "\n\n" + block
        }), let key else { return }
        features.lifecycle.startByHandoff(.bug, key, tool: session.profile.tool?.displayName ?? "AI assistant", actor: .human(features.lifecycleActor))
        TerminalSessionUsage.shared.handed(session.id, task: .bug(key), work: .fixing)
    }

    /// Batch Fix with AI (issue #31): the basket's open bugs go to the assistant in one prompt — one branch made by the AI, one commit and
    /// one outcome per bug. A bug the lifecycle does not let start is left out of the prompt; once the prompt went out, each bug in it is
    /// marked `fixing` (the hand-off is the start evidence) and the basket is emptied. When too few bugs can start, or the prompt cannot
    /// be sent, nothing is marked and the basket is kept (BUG-032). The app runs no git itself (DEC-002).
    func fixBasketWithAI() {
        bugBatch.reconcile()
        let bugs = bugBatch.eligible
        guard bugs.count >= BugBasket.minimumBatch, !assistants.assistantIsBusy, features.root != nil else { return }
        var session: TerminalSession?
        let outcome = BatchStart.run(bugs, canStart: { bug in
            features.lifecycle.canStartByHandoff(.bug, bug.key) && !features.assistant.isWorkingOnBug(bug.key)
        }, send: { startable in
            let block = features.lifecycle.handoffBlock(.bug, startable.map(\.key))
            session = assistants.sendToAssistant(submit: true, to: nil) { receiving in
                let base = ParallelWork.items.ask(BatchFixPrompt.make(startable, tool: receiving.profile.tool), tool: receiving.profile.tool)
                return block.isEmpty ? base : base + "\n\n" + block
            }
            return session != nil
        }, start: { bug in
            let tool = session?.profile.tool?.displayName ?? "AI assistant"
            let result = features.lifecycle.startByHandoff(.bug, bug.key, tool: tool, actor: .human(features.lifecycleActor), surface: false)
            return result.reachedStatus
        })
        if case .started = outcome {
            bugBatch.clear()
            // Several bugs in one conversation: its calls are fixing, and no single bug's.
            if let session { TerminalSessionUsage.shared.handed(session.id, task: nil, work: .fixing) }
        }
        bugBatch.notice = BatchStart.notice(outcome)
    }
}
