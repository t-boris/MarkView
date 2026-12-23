import SwiftUI
import AppKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - The generation sheet

struct QAGenerateSheet: View {
    @Environment(\.palette) var palette
    @ObservedObject var model: QAModel
    @Binding var isPresented: Bool
    @State var goal = ""
    @State private var editorFocused = false
    @State var attachments: [URL] = []
    @State var problem: String?
    /// The scenario the new one starts from; nil writes one from nothing.
    @State var baseID: String?
    @State var kind: QAAppKind = .web
    @State var apps: [QAApp] = [QAApp(id: "app1", name: "")]
    @State var players = ""
    @State var discussion: QADiscovery.Round?
    @State var history: [QAClarification] = []
    @State var answers: [String: String] = [:]
    @State var isDiscussing = false
    @State var discussionToken = UUID()
    @State var discussionTask: Task<Void, Never>?

    init(model: QAModel, isPresented: Binding<Bool>, baseID: String? = nil) {
        self.model = model
        _isPresented = isPresented
        _baseID = State(initialValue: baseID)
        if let base = model.scenarios.first(where: { $0.id == baseID }) {
            _kind = State(initialValue: base.appKind)
            _apps = State(initialValue: base.apps.isEmpty ? [QAApp(id: "app1", name: "")] : base.apps)
            _players = State(initialValue: base.actors.map(\.name).joined(separator: ", "))
        }
    }

    private var base: QAScenario? { model.scenarios.first { $0.id == baseID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                form.padding(2)
            }
            .frame(maxHeight: min(680, (NSScreen.main?.visibleFrame.height ?? 900) - 180))
            footer
        }
        .padding(18)
        .frame(width: 560)
        .onDisappear { discussionTask?.cancel() }
        .onChange(of: model.phase) { phase in
            // The sheet closes when the scenario has been written.
            if phase == .idle, started { isPresented = false }
        }
    }

    @State private var started = false

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading
            goalPrompt
            goalInput
            IntakeAttachmentBar(attachments: $attachments, projectRoot: model.root,
                                hint: "screens, designs, specifications: paste images with ⌘V or drop files")
            if let problem { Text(problem).uiFont(size: 11).foregroundColor(palette.red).textSelection(.enabled) }
            kindSection
            applicationsSection
            playersSection
            discussionView
            progress
        }
    }

    @ViewBuilder private var heading: some View {
        Text("New scenario").uiFont(size: 15, weight: .semibold)
        Text("Assistant: \(model.isGenerating ? model.generationAssistant : model.assistantSummary)")
            .uiFont(size: 11).foregroundColor(palette.textDim)
        if !model.scenarios.isEmpty { basedOnPicker }
    }

    private var basedOnPicker: some View {
        Picker("Based on", selection: $baseID) {
            Text("Nothing: write it from the goal").tag(String?.none)
            ForEach(model.scenarios) { scenario in
                Text(scenario.title.isEmpty ? scenario.id : scenario.title).tag(Optional(scenario.id))
            }
        }
        .onChange(of: baseID) { _ in useBase() }
        .help("Start from a scenario that is alike: the assistant keeps it and changes what you write below")
    }

    private var goalPrompt: some View {
        Text(base == nil
             ? "What should a person be able to do? Say who takes part and which applications are involved. The assistant writes the steps, the alternatives and the failures."
             : "What should be different from “\(base?.title ?? "")”? The assistant keeps its steps and changes what you write here. The original stays as it is.")
            .uiFont(size: 11.5).foregroundColor(palette.textDim)
    }

    private var goalInput: some View {
        DictationInput(text: $goal, isFocused: { editorFocused }) { voice in
            VStack(alignment: .leading, spacing: 4) {
                IntakeTextEditor(text: $goal, focused: $editorFocused, attach: { attach($0) }, failed: { problem = $0 })
                    .frame(height: 110)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(voice.isRecording ? palette.red : palette.border, lineWidth: voice.isRecording ? 2 : 1))
                    .overlay(alignment: .bottomTrailing) { voice.mic().padding(6) }
                voice.status
            }
        }
    }

    private func attach(_ urls: [URL]) {
        attachments += urls.filter { !attachments.contains($0) }
    }

    @ViewBuilder private var kindSection: some View {
        Picker("Applications are", selection: $kind) {
            Text("Web").tag(QAAppKind.web)
            Text("Native macOS").tag(QAAppKind.nativeMacOS)
            Text("HTTP API").tag(QAAppKind.api)
        }
        .pickerStyle(.segmented)
        if kind == .api {
            Text("Describe the backend flow. Attach an OpenAPI/Swagger file or API documentation; the assistant also reads the project's routes and tests. It proposes requests and response checks for you to review before running.")
                .uiFont(size: 11).foregroundColor(palette.textDim)
        }
    }

    private var applicationsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Applications").uiFont(size: 11.5, weight: .semibold)
                Spacer()
                Button { addApp() } label: { Image(systemName: "plus") }.buttonStyle(.borderless).disabled(apps.count >= QAGeneration.maxApps)
            }
            ForEach($apps) { $app in applicationRow($app) }
        }
    }

    private func applicationRow(_ app: Binding<QAApp>) -> some View {
        HStack {
            TextField(apps.count == 1 ? "Name (optional)" : "Name, for example Customer app", text: app.name).textFieldStyle(.roundedBorder)
            Picker("", selection: app.profile) {
                ForEach(QAReviewProfile.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden().frame(width: 140)
            .help("A user-facing application is judged on looks and readiness, an administration application on speed and automation")
            if apps.count > 1 {
                Button { removeApp(app.wrappedValue.id) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
            }
        }
    }

    private var playersSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Players (optional)").uiFont(size: 11.5, weight: .semibold)
            TextField("One per line or separated by commas, for example Buyer, Seller, Courier", text: $players, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...3)
        }
    }

    private var footer: some View {
        HStack {
            Spacer()
            stopOrCancelButton
            if discussion != nil {
                Button("Ask follow-up questions") { askQuestions() }
                    .disabled(!questionsComplete || isDiscussing || model.isGenerating)
            }
            Button(discussion == nil ? "Discuss with AI" : "Write scenario") {
                if discussion == nil { askQuestions() } else { start() }
            }
            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            .disabled(isPrimaryDisabled)
        }
    }

    private var stopOrCancelButton: some View {
        Button(model.isGenerating || isDiscussing ? "Stop" : "Cancel") { stopOrCancel() }
            .keyboardShortcut(.cancelAction)
    }

    private func stopOrCancel() {
        if model.isGenerating { started = false; model.cancelGeneration() }
        else if isDiscussing { discussionTask?.cancel() }
        else { isPresented = false }
    }

    private var isPrimaryDisabled: Bool {
        goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isGenerating || isDiscussing || (discussion != nil && !questionsComplete)
    }

    @ViewBuilder private var progress: some View {
        switch model.phase {
        case .generating(let attempt, let activity):
            generatingStatus(attempt: attempt, activity: activity)
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon.fill").uiFont(size: 11).foregroundColor(palette.red)
        case .idle:
            EmptyView()
        }
    }

    private func generatingStatus(attempt: Int, activity: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                // The clock runs even when the assistant says nothing for a while.
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    elapsedLine(attempt: attempt, activity: activity, now: context.date)
                }
            }
            Text("The assistant reads the project and attached files first. There is no time limit; Cancel stops generation.")
                .uiFont(size: 10).foregroundColor(palette.textDim)
        }
    }

    private func elapsedLine(attempt: Int, activity: String, now: Date) -> some View {
        let seconds = model.generationStarted.map { max(0, now.timeIntervalSince($0)) } ?? 0
        return Text("\(attempt > 1 ? "Try \(attempt): " : "")\(activity) · \(DictationStatusView.clock(seconds))")
            .uiFont(size: 11).foregroundColor(palette.textDim)
    }

    private func addApp() {
        var number = apps.count + 1
        while apps.contains(where: { $0.id == "app\(number)" }) { number += 1 }
        apps.append(QAApp(id: "app\(number)", name: ""))
    }
    private func removeApp(_ id: String) {
        apps.removeAll { $0.id == id }
    }

    func makeRequest() -> QAGenerationRequest {
        let named: [QAApp] = apps.enumerated().map { index, app in
            var app = app
            app.name = app.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if app.name.isEmpty { app.name = apps.count == 1 ? "Application" : "Application \(index + 1)" }
            return app
        }
        let names = players.split(whereSeparator: { $0 == "," || $0 == "\n" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var request = QAGenerationRequest(goal: goal.trimmingCharacters(in: .whitespacesAndNewlines), appKind: kind, apps: named, actorNames: names, now: Date())
        request.base = base
        request.targets = base?.targets ?? []
        request.attachments = attachments
        request.clarifications = discussionAnswers
        return request
    }

    private func start() {
        model.dismissFailure()
        started = true
        model.generate(makeRequest())
    }

    /// Choosing a scenario to start from takes its kind, applications and players, which the person can still change.
    private func useBase() {
        guard let base else { return }
        kind = base.appKind
        apps = base.apps.isEmpty ? [QAApp(id: "app1", name: "")] : base.apps
        players = base.actors.map(\.name).joined(separator: ", ")
    }
}
