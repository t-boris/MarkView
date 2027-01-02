import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// AI CLI tools (Claude Code / Codex): the project's assistant, its paths, sign-in and PATH.
extension DDESettingsView {
    /// Paths, auth, and PATH, all overridable so a broken integration can always be repaired from the UI.
    var cliToolsSection: some View {
        GroupBox("AI CLI Tools (Claude Code / Codex)") {
            VStack(alignment: .leading, spacing: 10) {
                assistantPreferences

                Divider()
                cliToolRows

                Divider()
                extraPathEntries
            }.padding(8)
        }
    }

    private var cliToolRows: some View {
        ForEach(CLITool.allCases, id: \.self) { tool in
            cliToolRow(tool)
            if tool != CLITool.allCases.last { Divider() }
        }
    }

    private var assistantPreferences: some View {
        VStack(alignment: .leading, spacing: 4) {
            // The window's project, as its toolbar menu edits it; other projects keep
            // theirs (BUG-022). Without a project these are the defaults.
            let project = project.aiProject
            Text(project.map { "Assistant & model for \($0.lastPathComponent)" } ?? "Default assistant & model")
                .uiFont(.caption, weight: .bold)
            Text(project == nil
                 ? "No project is open in this window, so this sets the defaults for projects that have not chosen their own. Each project chooses its assistant, model and X-Ray model in its own window: here or in the toolbar."
                 : "This project's choice, the same as its window's toolbar menu; other projects keep theirs. Applies to its X-Ray, Explain, selection actions, translation, diagrams, Recursive Insight and AI terminal. The X-Ray model is chosen in the toolbar.")
                .uiFont(size: 9).foregroundColor(palette.textDim)
                .fixedSize(horizontal: false, vertical: true)
            AIAssistantPickerView(project: project)
            outputLanguagePicker
            Text("Explanations, descriptions, reviews and Actions results. Changing it marks existing explanations as outdated.")
                .uiFont(size: 9).foregroundColor(palette.textDim)
            backgroundWorkSettings
        }
    }

    private var outputLanguagePicker: some View {
        HStack {
            Text("AI output language").uiFont(.caption)
            Picker("", selection: $outputLanguage) {
                ForEach(ActionOutputLanguage.options, id: \.value) { option in
                    Text(option.label).tag(option.value)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    @ViewBuilder
    private var backgroundWorkSettings: some View {
        Stepper(value: $researchTimeout, in: 5...120, step: 5) {
            Text("New Research time limit: \(researchTimeout) min").uiFont(.caption)
        }
        .fixedSize()
        Text("A research job that runs longer stops; what it found so far is saved and marked incomplete.")
            .uiFont(size: 9).foregroundColor(palette.textDim)
        Stepper(value: $questionWait, in: 1...240) {
            Text("Wait for an answer to a background question: \(questionWait) min").uiFont(.caption)
        }
        .fixedSize()
        Text("After this time a background call without a terminal continues on the recommendation it sent with the question; dismissing the question does the same at once. The assumption is shown in the notification and in the result. Not affected: owner-only questions, questions from a visible terminal or a Cockpit step without a supervisor (they wait with no time limit), and items the supervisor parks for you.")
            .uiFont(size: 9).foregroundColor(palette.textDim)
            .fixedSize(horizontal: false, vertical: true)
        Toggle("Analyze code projects automatically (X-Ray)", isOn: $autoAnalyze)
            .uiFont(.caption)
        Text("When a code project opens, X-Ray scans it and the assistant reads its architecture and traces its main scenarios in the background; refreshed after code changes (60 s of quiet, at most one AI run per 15 min, projects up to 5000 source files). Off: only the local layers, no CLI is started.")
            .uiFont(size: 9).foregroundColor(palette.textDim)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var extraPathEntries: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Extra PATH entries")
                .uiFont(.caption, weight: .bold)
            TextField("/opt/homebrew/bin:/some/other/bin", text: $extraPath)
                .textFieldStyle(.roundedBorder)
                .uiFont(size: 10, design: .monospaced)
                .onSubmit { Settings.standard.set(extraPath, for: Setting.extraPATH) }
            Text("Added to PATH for spawned CLIs. Node version dirs are included automatically.")
                .uiFont(size: 9).foregroundColor(palette.textDim)
        }
    }

    // MARK: - AI CLI Tools

    /// One configurable CLI: path override, auto-detect, probe, and Terminal login.
    @ViewBuilder
    private func cliToolRow(_ tool: CLITool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tool.displayName).uiFont(.caption, weight: .bold)
            if tool.provider.server != nil {
                Text("A model server, reached at the address below. It answers requests that carry their own text: it reads no project files, runs no tools and has no terminal, so the AI panel and Cockpit keep using the CLI assistants.")
                    .uiFont(size: 9).foregroundColor(palette.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }

            cliPathControls(tool)
            cliStatusControls(tool)

            if let path = cliProbes[tool]?.path {
                Text(path)
                    .uiFont(size: 9, design: .monospaced)
                    .foregroundColor(palette.textDim)
                    .textSelection(.enabled)
            }
        }
    }

    private func cliPathControls(_ tool: CLITool) -> some View {
        let server = tool.provider.server
        return HStack(spacing: 6) {
            TextField(
                CLIToolLocator.resolve(tool) ?? server.map { "enter the server address, like \($0.addressExample)" } ?? "not found — enter the full path",
                text: Binding(
                    get: { cliPaths[tool] ?? "" },
                    set: { cliPaths[tool] = $0 }
                )
            )
            .textFieldStyle(.roundedBorder)
            .uiFont(size: 10, design: .monospaced)
            .onSubmit { applyCLIPath(tool) }

            Button("Save") { applyCLIPath(tool) }
                .uiFont(.caption)
            Button(server == nil ? "Auto-detect" : "Clear") {
                cliPaths[tool] = ""
                CLIToolLocator.setOverride(nil, for: tool)
                probeCLI(tool)
            }.uiFont(.caption)
        }
    }

    private func cliStatusControls(_ tool: CLITool) -> some View {
        HStack(spacing: 8) {
            if cliProbing.contains(tool) {
                ProgressView().scaleEffect(0.5)
                Text("Checking...").uiFont(.caption).foregroundColor(.orange)
            } else if let probe = cliProbes[tool] {
                cliProbeStatusView(probe, signsIn: tool.provider.server == nil)
            } else {
                Label("Not checked", systemImage: "questionmark.circle")
                    .uiFont(.caption).foregroundColor(palette.textDim)
            }
            Spacer()
            Button("Check") { probeCLI(tool) }
                .uiFont(.caption).disabled(cliProbing.contains(tool))
            if tool.provider.server == nil {
                Button("Login in Terminal") {
                    if let error = CLIToolLocator.openLoginInTerminal(tool) {
                        cliProbes[tool] = CLIToolLocator.ProbeResult(error: error)
                    }
                }.uiFont(.caption)
            }
        }
    }

    @ViewBuilder
    private func cliProbeStatusView(_ probe: CLIToolLocator.ProbeResult, signsIn: Bool) -> some View {
        if let error = probe.error {
            Label(error, systemImage: "xmark.circle.fill")
                .uiFont(.caption).foregroundColor(.red)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(spacing: 6) {
                Label(probe.version ?? "found", systemImage: "checkmark.circle.fill")
                    .uiFont(.caption).foregroundColor(.green)
                if signsIn {
                    switch probe.loggedIn {
                    case .some(true):
                        Text("· signed in").uiFont(.caption).foregroundColor(.green)
                    case .some(false):
                        Text("· NOT signed in").uiFont(.caption).foregroundColor(.orange)
                    case nil:
                        Text("· sign-in state unknown").uiFont(.caption).foregroundColor(palette.textDim)
                    }
                }
            }
        }
    }

    private func applyCLIPath(_ tool: CLITool) {
        CLIToolLocator.setOverride(cliPaths[tool], for: tool)
        probeCLI(tool)
    }

    func probeCLI(_ tool: CLITool) {
        cliProbing.insert(tool)
        tasks.store(Task {
            let result = await CLIToolLocator.probe(tool)
            guard !Task.isCancelled else { return }
            cliProbes[tool] = result
            cliProbing.remove(tool)
        }, for: "probe-" + tool.rawValue)
    }

    func loadCLISettings() {
        for tool in CLITool.allCases {
            cliPaths[tool] = CLIToolLocator.override(for: tool) ?? ""
        }
        extraPath = Settings.standard.value(Setting.extraPATH)
    }
}
