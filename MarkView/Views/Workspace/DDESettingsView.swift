import SwiftUI
import AVFoundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Settings panel for DDE — AI CLI (assistant, model, paths), voice input, maintenance
struct DDESettingsView: View {
    @Environment(\.palette) var palette
    @EnvironmentObject var project: ProjectContext
    @Environment(\.windowCommands) var window
    /// The window's terminals, which the remote-connection settings work with.
    let terminals: AITerminalsController
    @State private var openaiKey: String = ""
    @AppStorage(Setting.outputLanguage) var outputLanguage: String
    @AppStorage(Setting.researchTimeoutMinutes) var researchTimeout: Int
    @AppStorage(Setting.assistantQuestionWaitMinutes) var questionWait: Int
    @AppStorage(Setting.autoAnalyze) var autoAnalyze: Bool
    @AppStorage(Setting.fontScalePercent) private var fontScalePercent: Int
    @ObservedObject private var transparencyStore = ProjectTransparencyStore.shared
    private var workspaceTransparency: Double { transparencyStore.value(for: project.projectFolder) }
    @State private var showKey = false
    @State var showDone = false
    @State private var saved = false
    @State private var openaiStatus: KeyStatus = .unknown

    // AI CLI tools (Claude Code / Codex)
    @State var cliPaths: [CLITool: String] = [:]
    @State var cliProbes: [CLITool: CLIToolLocator.ProbeResult] = [:]
    @State var cliProbing: Set<CLITool> = []
    @State var extraPath: String = ""

    // Voice input: Whisper (with an OpenAI key) or macOS's built-in recognition (without one)
    @AppStorage(Setting.whisperModel) var whisperModel: String
    @AppStorage(Setting.dictationLanguage) var dictationLanguage: String
    /// Languages macOS can recognize on this Mac; nil until the first lookup finishes.
    @State var installedLanguages: [String]?
    @StateObject var whisperClient = WhisperClient()
    @State var whisperTesting = false
    @State var whisperTestResult: String?
    /// The checks this panel started (CLI probes, the key check, the Whisper self-test): they end when the panel closes, and a new
    /// check replaces the running one of its kind (`AR-19`).
    @State var tasks = TaskBag()

    /// Shows and edits the validated value, so an invalid stored value starts from 100%.
    private var fontScaleBinding: Binding<Int> {
        Binding(get: { AppFontScale.validated(fontScalePercent) },
                set: { fontScalePercent = AppFontScale.validated($0) })
    }

    enum KeyStatus { case unknown, checking, valid, invalid(String) }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                settingsSections
                    .frame(width: max(0, geometry.size.width - 40), alignment: .leading)
                    .padding(20)
            }
        }
        .onAppear { loadPanel() }
    }

    private var settingsSections: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("DDE Settings")
                .uiFont(.title2, weight: .bold)

            appearanceSection

            openAISection

            cliToolsSection

            // Per-agent MCP service management (MarkView services, markview-control, and third-party/built-in servers).
            MCPServicesSettingsSection(
                isAgentRunning: { terminals.hasRunningSession(for: $0) },
                onRestartAgent: { terminals.restartRunningSessions(for: $0) }
            )

            agentUsageSection

            voiceInputSection

            GitHubSettingsSection()

            RemoteSettingsSection(terminals: terminals)

            workflowTemplatesSection

            implementWithAISection

            maintenanceSection

            Spacer()
        }
    }

    private func loadPanel() {
        openaiKey = EmbeddingClient.loadKey() ?? ""
        // Log presence and length only — never any part of the key itself.
        WorkspaceManager.debugLog("[DDE Settings] openai key: \(openaiKey.isEmpty ? "absent" : "present (\(openaiKey.count) chars)")")
        if !openaiKey.isEmpty { verifyOpenAIKey(openaiKey) }
        loadCLISettings()
        for tool in CLITool.allCases { probeCLI(tool) }
    }

    private var appearanceSection: some View {
        GroupBox("Appearance") {
            VStack(alignment: .leading, spacing: 6) {
                textSizeRow
                transparencyRow
                appearanceNotes
            }.padding(8)
        }
    }

    private var textSizeRow: some View {
        HStack {
            Stepper(value: fontScaleBinding, in: AppFontScale.range, step: AppFontScale.step) {
                Text("Interface text size: \(AppFontScale.validated(fontScalePercent))%")
            }
            Spacer()
            Button("Reset") { fontScalePercent = AppFontScale.defaultPercent }
                .disabled(AppFontScale.validated(fontScalePercent) == AppFontScale.defaultPercent)
        }
    }

    private var transparencyRow: some View {
        HStack {
            Text("Workspace transparency: \(Int(workspaceTransparency * 100))%")
            Slider(value: transparencyStore.binding(for: project.projectFolder), in: 0...0.7, step: 0.05)
                .disabled(project.projectFolder == nil)
            Button("Reset") { transparencyStore.set(0, for: project.projectFolder) }.disabled(workspaceTransparency == 0)
        }
    }

    @ViewBuilder
    private var appearanceNotes: some View {
        Text("Shows this project’s selected welcome background behind its workspace panels. Some embedded content retains its own background.")
            .uiFont(size: 9).foregroundColor(palette.textDim)
            .fixedSize(horizontal: false, vertical: true)
        Text("Scales text in every window: AI answers, settings, sidebars, labels, buttons and the terminal. Document text in the editor and previews keeps its own size slider.")
            .uiFont(size: 9).foregroundColor(palette.textDim)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// OpenAI (Whisper)
    private var openAISection: some View {
        GroupBox("OpenAI (optional: Whisper voice input)") {
            VStack(alignment: .leading, spacing: 6) {
                keyEntryRow
                HStack {
                    keyStatusView(openaiStatus)
                    Spacer()
                    Text("Optional: Whisper voice input")
                        .uiFont(size: 9).foregroundColor(palette.textDim)
                }
                Text("The 🎤 in the terminals and in the New Feature / New Bug / I Need to Understand text works without a key, using macOS's built-in speech recognition on this Mac (nothing is sent anywhere; choose its language below). With a key, dictation uses OpenAI Whisper instead: it detects the language by itself and is usually more accurate, but the dictated audio is sent to OpenAI and billed to this key; it is not stored — the temporary recording is deleted right after. Recordings stop at 10 minutes.")
                    .uiFont(size: 9).foregroundColor(palette.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(8)
        }
    }

    private var keyEntryRow: some View {
        HStack {
            SecureField("OpenAI API Key (sk-...)", text: $openaiKey)
                .textFieldStyle(.roundedBorder)
            Button("Save & Verify") {
                EmbeddingClient.saveKey(openaiKey)
                verifyOpenAIKey(openaiKey)
            }.disabled(openaiKey.isEmpty)
        }
    }

    /// Usage chips in the workspace top bar: which detected agents are shown (DEC-012).
    private var agentUsageSection: some View {
        GroupBox("Agent usage (Terminal tab)") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(CLITool.usageTracked) { agent in AgentUsageVisibilityToggle(agent: agent) }
                Text("Official limit data is requested with the agent's own sign-in, read locally and sent only to its vendor. Otherwise usage is counted from local logs (~/.claude, ~/.codex). Antigravity's numbers come from its own command (agy /usage); MarkView reads no sign-in for it.")
                    .uiFont(size: 9).foregroundColor(palette.textDim)
            }.padding(8)
        }
    }

    private static let openAIModelsURL: URL = {
        guard let url = URL(string: "https://api.openai.com/v1/models") else {
            preconditionFailure("The OpenAI models address is a constant, valid URL")
        }
        return url
    }()

    @ViewBuilder
    private func keyStatusView(_ status: KeyStatus) -> some View {
        switch status {
        case .unknown:
            Label("Not verified", systemImage: "questionmark.circle")
                .uiFont(.caption).foregroundColor(palette.textDim)
        case .checking:
            HStack(spacing: 4) {
                ProgressView().scaleEffect(0.5)
                Text("Verifying...").uiFont(.caption).foregroundColor(.orange)
            }
        case .valid:
            Label("Connected", systemImage: "checkmark.circle.fill")
                .uiFont(.caption).foregroundColor(.green)
        case .invalid(let msg):
            Label(msg, systemImage: "xmark.circle.fill")
                .uiFont(.caption).foregroundColor(.red)
        }
    }

    private static func keyStatus(httpStatus status: Int, body data: Data) -> KeyStatus {
        if status == 200 { return .valid }
        let body = String(data: data, encoding: .utf8) ?? ""
        if body.contains("invalid_api_key") { return .invalid("Invalid API key") }
        if body.contains("insufficient_quota") { return .invalid("No credits") }
        return .invalid("HTTP \(status)")
    }

    private func verifyOpenAIKey(_ key: String) {
        openaiStatus = .checking
        tasks.store(Task {
            var request = URLRequest(url: Self.openAIModelsURL)
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            request.timeoutInterval = 10

            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard !Task.isCancelled else { return }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                openaiStatus = Self.keyStatus(httpStatus: status, body: data)
            } catch {
                guard !Task.isCancelled else { return }
                openaiStatus = .invalid(error.localizedDescription)
            }
        }, for: "openai-key")
    }
}

/// Show or hide one agent's usage chip; undetected agents are listed but never shown.
private struct AgentUsageVisibilityToggle: View {
    @Environment(\.palette) private var palette
    let agent: CLITool
    @AppStorage private var hidden: Bool
    private let detected: Bool

    init(agent: CLITool) {
        self.agent = agent
        _hidden = AppStorage(Setting.usageHidden(agent.rawValue))
        detected = AgentUsageTracker.isDetected(agent)
    }

    var body: some View {
        HStack {
            Toggle("Show \(agent.displayName) usage", isOn: Binding(get: { !hidden }, set: { hidden = !$0 }))
                .uiFont(.caption)
                .disabled(!detected)
            if !detected {
                Text("not detected").uiFont(size: 9).foregroundColor(palette.textDim)
            }
        }
    }
}
