import Foundation

/// The scenario the session is on, the saved ones, and the application's screens.
extension StudioSession {
    /// Makes `next` the scenario the page and the simulator are on. The steps recorded so far belong to the scenario that was left, unless
    /// the trial of a requested scenario keeps them.
    func switchScenario(to next: StudioScenario, keepingRecordedSteps keep: Bool = false) {
        scenario = next
        simulator.activate(next)
        if !keep { recordedSteps = [] }
    }

    func activate(_ next: StudioScenario) {
        switchScenario(to: next)
        // Another scenario keeps the application signed in as the same test user (BUG-088); Reset starts signed out, as before.
        runWork("Resetting the scenario") { session in _ = await session.restore(keepingSignIn: true) }
    }

    /// Makes `next` the scenario and restores the page on it, keeping the sign-in, and says what went wrong, if anything: the check a
    /// prepared screen's first opening needs (REQ-021). Called inside `runWork`.
    func activateReturningProblem(_ next: StudioScenario) async -> String? {
        switchScenario(to: next)
        return await restore(keepingSignIn: true)
    }

    /// Replaces the list of saved scenarios with what is on disk now (after a file was written off the main thread).
    func reloadSavedScenarios(_ scenarios: [StudioScenario]) { savedScenarios = scenarios }

    /// Writes the screen book, off the main thread.
    func persistScreenBook() {
        let book = screenBook, root = root
        io.async { try? StudioStore.saveScreenBook(book, root: root) }
    }

    func setViewport(_ viewport: StudioViewport) {
        scenario.viewport = viewport
        resizeWebView()
    }

    func setTheme(_ theme: StudioScenario.Theme) {
        scenario.theme = theme
        applyTheme()
    }

    func setLocale(_ locale: String) {
        scenario.locale = locale
        simulator.activate(scenario)
        reset()
    }

    /// What the page gets for location, clipboard, camera and microphone, and notifications (REQ-008); the page is reset so
    /// that it starts under them. The default profile is stored as none, so scenario files stay as they were.
    func setBrowserProfile(_ profile: StudioBrowserProfile) {
        guard busy == nil else {
            notice = "Wait for \(busy ?? "the current work") to finish."
            return
        }
        scenario.browser = profile == StudioBrowserProfile() ? nil : profile
        simulator.activate(scenario)
        reset()
    }

    func problems(of scenario: StudioScenario) -> [String] {
        scenario.id.hasPrefix("builtin-") ? [] : StudioScenarioCompatibility.problems(scenario, spec: spec)
    }

    /// Saves the current situation as a scenario (SCN-01): route, role, overrides, viewport, theme, locale, seed, test time
    /// and the recorded steps; the baseline data is the environment's seed unless the scenario already had its own.
    func saveScenario(name: String, kind: StudioScenario.Kind) {
        var saved = scenario
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        saved.name = trimmed.isEmpty ? kind.title : trimmed
        saved.kind = kind
        saved.id = StudioStore.safeID(saved.name)
        if !recordedSteps.isEmpty { saved.steps = recordedSteps }
        saved.revision = (savedScenarios.first { $0.id == saved.id }?.revision ?? 0) + 1
        saved.updated = Date()
        saved.contractFingerprint = StudioScenarioCompatibility.fingerprint(saved, spec: spec)
        do {
            try StudioStore.saveScenario(saved, root: root)
            savedScenarios = StudioStore.loadScenarios(root)
            switchScenario(to: saved)
            notice = "Saved scenario \(saved.name) in .markview/studio/scenarios/."
        } catch {
            notice = "The scenario could not be saved: \(error.localizedDescription)"
        }
    }

    /// The explicit update of an incompatible scenario (SCN-04); the change is reported, the baseline is not silently rewritten.
    func updateScenario(_ old: StudioScenario) {
        let (updated, notes) = StudioScenarioCompatibility.updated(old, spec: spec)
        do {
            try StudioStore.saveScenario(updated, root: root)
            savedScenarios = StudioStore.loadScenarios(root)
            notice = "Updated \(updated.name) to revision \(updated.revision)" + (notes.isEmpty ? "." : ": " + notes.joined(separator: " "))
            if scenario.id == updated.id { activate(updated) }
        } catch {
            notice = "The scenario could not be updated: \(error.localizedDescription)"
        }
    }

    func deleteScenario(_ id: String) {
        StudioStore.deleteScenario(id, root: root)
        savedScenarios = StudioStore.loadScenarios(root)
    }

    /// The application folder relative to the project: empty for the project itself.
    var relativeAppFolder: String {
        appFolder.standardizedFileURL.path.dropFirst(root.path.count).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Asks the assistant for the application's screens: read-only, without the page. The Screens menu's Refresh and the background
    /// discovery both use it.
    func requestScreens(reportProgress: Bool) async throws -> (screens: [StudioScreen], notes: String) {
        let folder = relativeAppFolder
        var request = CLICompletion.Request(project: root,
                                            prompt: "Application folder (relative to the project): \(folder.isEmpty ? "." : folder)\n"
                                                + "Current route: \(route)\nFind the application's selectable screens and their prerequisites.",
                                            systemPrompt: StudioPrompts.screensSystem, jsonSchema: StudioPrompts.screensSchema,
                                            readableFolder: root)
        request.label = "ui-studio:screens"
        request.timeout = 900
        request.effort = "medium"
        let operation = AIOperation<CLICompletion.Request, (screens: [StudioScreen], notes: String)>(
            name: "ui-studio:screens",
            parse: { result in
                (StudioPrompts.screens(from: result.structured), (result.structured as? [String: Any])?["notes"] as? String ?? "")
            },
            onResult: { [weak self] result in self?.recordUsage(result.inputTokens, result.outputTokens, result.costUSD ?? 0) })
        var report: (@Sendable (CLICompletion.Activity) -> Void)?
        if reportProgress {
            report = { [weak self] activity in Task { @MainActor in self?.progress(activity) } }
        }
        return try await operation.execute(request, onActivity: report).output
    }

    /// Inventory screens without changing the page or writing project files. The list is kept in `.markview/studio/screens.json`.
    func discoverScreens() {
        guard appURL != nil, busy == nil else { return }
        runWork("Finding application screens") { session in
            do {
                let (found, notes) = try await session.requestScreens(reportProgress: true)
                guard !Task.isCancelled else { return }
                session.adoptScreens(found)
                session.notice = found.isEmpty ? "No screens with source-backed destination selectors were found. " + notes
                    : "Found \(found.count) screens. Choose one in the Screens menu." + (notes.isEmpty ? "" : " " + notes)
                session.scheduleScreenWork()
            } catch is CancellationError {
                return
            } catch {
                session.notice = "Screen discovery failed: \(error.localizedDescription)"
            }
        }
    }
}
