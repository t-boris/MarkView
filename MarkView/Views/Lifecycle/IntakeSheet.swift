import SwiftUI

/// "New Feature / New Bug / I Need to Understand": write everything you know, add files,
/// the AI does the rest (feature files + GitHub issue, bug report + GitHub issue, researched answer).
struct IntakeSheet: View {
    @Environment(\.palette) private var palette
    let request: IntakeRequest
    private var kind: IntakeKind { request.kind }
    /// The window's feature flow: it makes the feature or bug and shows it; the folder's GitHub feeds the issue picker.
    let flow: FeatureFlowCoordinator
    @ObservedObject var gitHub: GitHubStore
    let research: ResearchMapController
    let codeXRay: CodeAndXRayCoordinator
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var attachments: [URL] = []
    @State private var failed: String?
    @State private var dropping = false
    /// Started from an existing GitHub issue (no new issue is filed).
    @State private var linkedIssue: Int?
    @State private var commentOnIssue = false
    @State private var picking = false
    /// The issue chosen in the picker, until its text is read into the editor.
    @State private var pickedIssue: Int?
    @State private var issueFilter = ""
    @State private var loadingSource = false
    /// New Research: documents to analyse first, the output path and whether the user edited it.
    @State private var targets: [URL] = []
    @State private var outputPath = ""
    @State private var outputPathEdited = false
    /// Voice input for the text; lives as long as the sheet — closing it discards a recording.
    @State private var editorFocused = false

    init(request: IntakeRequest, flow: FeatureFlowCoordinator, research: ResearchMapController, codeXRay: CodeAndXRayCoordinator) {
        self.request = request
        self.flow = flow
        self.gitHub = flow.gitHub
        self.research = research
        self.codeXRay = codeXRay
        _text = State(initialValue: request.text)
        _attachments = State(initialValue: request.attachments)
        _linkedIssue = State(initialValue: request.linkedIssue)
        _commentOnIssue = State(initialValue: request.commentOnIssue)
        // Opened again after it was not made: the reason is under the text.
        _failed = State(initialValue: request.failure)
        if request.kind == .research {
            _targets = State(initialValue: request.targets ?? flow.researchDefaultTargets)
            _outputPath = State(initialValue: Self.suggestedPath(for: request.text, root: flow.projectRoot))
        }
    }

    var body: some View {
        DictationInput(text: $text, isFocused: { editorFocused }) { voice in
            form(voice)
        }
    }

    private func form(_ voice: DictationParts) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            titleRow(voice)
            Text(kind.prompt).uiFont(.caption).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            editor(voice)
            voice.status
            if kind == .research, let root = flow.projectRoot {
                ResearchIntakeOptions(root: root, targets: $targets, outputPath: $outputPath, outputPathEdited: $outputPathEdited)
            }
            gitHubSource
            IntakeAttachmentBar(attachments: $attachments, projectRoot: flow.projectRoot)
            Text(footnote).uiFont(.caption2).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            if let failed { Text(failed).uiFont(.caption).foregroundColor(.red).textSelection(.enabled) }
            actionRow(voice)
        }
        .padding(16)
        .task { await loadRequestedSource() }
        .task(id: pickedIssue) {
            guard let number = pickedIssue else { return }
            await loadPicked(number)
            pickedIssue = nil
        }
        .onChange(of: text) { newText in
            // The path follows the question until the user edits it (DEC-006).
            if kind == .research, !outputPathEdited {
                outputPath = Self.suggestedPath(for: newText, root: flow.projectRoot)
            }
        }
    }

    private func titleRow(_ voice: DictationParts) -> some View {
        HStack {
            Image(systemName: icon).foregroundColor(palette.blue)
            Text(kind.title).uiFont(.headline)
            Spacer()
            if kind == .understand || kind == .research {
                voice.mic(prominent: true)
            }
        }
    }

    private func editor(_ voice: DictationParts) -> some View {
        IntakeTextEditor(text: $text, focused: $editorFocused, attach: { add($0) }, failed: { failed = $0 })
            .frame(minWidth: 560, minHeight: 260)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(editorBorder(recording: voice.isRecording), lineWidth: dropping || voice.isRecording ? 2 : 1))
            .overlay(alignment: .bottomTrailing) { cornerMic(voice) }
            .onDrop(of: [.fileURL], isTargeted: $dropping) { attachDropped($0) }
    }

    /// The kinds without a microphone in the title row have it in the editor's corner.
    @ViewBuilder
    private func cornerMic(_ voice: DictationParts) -> some View {
        if kind != .understand, kind != .research {
            voice.mic().padding(6)
        }
    }

    private func add(_ urls: [URL]) {
        attachments += urls.filter { !attachments.contains($0) }
    }

    private func attachDropped(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers { attachFile(from: provider) }
        return true
    }

    private func attachFile(from provider: NSItemProvider) {
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            if let url { Task { @MainActor in attachments.append(url) } }
        }
    }

    /// "From GitHub Issue…" and the issue the result will link to.
    @ViewBuilder
    private var gitHubSource: some View {
        if kind == .feature || kind == .quickFeature || kind == .bug, gitHub.isAvailable {
            HStack(spacing: 8) {
                Button("From GitHub Issue…") { openIssuePicker() }
                .popover(isPresented: $picking) { issuePicker }
                if let linkedIssue { linkedIssueControls(linkedIssue) }
                Spacer()
            }
        }
    }

    private func openIssuePicker() {
        picking = true
        if gitHub.issues.isEmpty { gitHub.refreshIssues() }
    }

    @ViewBuilder
    private func linkedIssueControls(_ number: Int) -> some View {
        HStack(spacing: 3) {
            Text("Linked to #\(number) — no new issue is filed").uiFont(.caption)
            Button(action: { self.linkedIssue = nil }) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundColor(palette.textDim)
        }
        if kind == .bug { Toggle("Add the analysis to #\(number) as a comment", isOn: $commentOnIssue).uiFont(.caption) }
    }

    private func actionRow(_ voice: DictationParts) -> some View {
        HStack {
            progressIndicators
            Spacer()
            // Esc cancels a dictation first; the next Esc closes the sheet.
            Button(voice.isActive ? "Cancel Dictation" : "Cancel") {
                if voice.isActive { voice.cancel() } else { dismiss() }
            }
            .keyboardShortcut(.cancelAction)
            Button(submitTitle) { submit() }
                .keyboardShortcut(.defaultAction)
                .disabled(loadingSource || voice.isActive || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    @ViewBuilder
    private var progressIndicators: some View {
        if loadingSource {
            ProgressView().scaleEffect(0.6)
            Text("Loading \(request.loadIssue.map { "#\($0)" } ?? request.loadPullRequest.map { "PR #\($0)" } ?? "")…")
                .uiFont(.caption).foregroundColor(palette.textDim)
        }
    }

    private var submitTitle: String {
        kind == .understand ? "Show in X-Ray" : kind == .research ? "Start Research" : "Create"
    }

    private func editorBorder(recording: Bool) -> Color {
        if dropping { return palette.blue }
        return recording ? palette.red : palette.border
    }

    /// The issue or pull request the sheet was opened from: its text becomes the material.
    private func loadRequestedSource() async {
        guard let client = gitHub.client else { return }
        if let number = request.loadIssue {
            await loadRequestedIssue(number, from: client)
        } else if let number = request.loadPullRequest {
            await loadRequestedPullRequest(number, from: client)
        }
    }

    private func loadRequestedIssue(_ number: Int, from client: GitHubClient) async {
        loadingSource = true
        defer { loadingSource = false }
        do {
            text = try await issueMaterial(number, from: client)
        } catch { failed = "Could not read #\(number): \(error.localizedDescription)" }
    }

    private func loadRequestedPullRequest(_ number: Int, from client: GitHubClient) async {
        loadingSource = true
        defer { loadingSource = false }
        let body = (try? await client.gh(["pr", "view", String(number), "-R", client.repo.slug, "--json", "body", "-q", ".body"])) ?? ""
        if !body.isEmpty { text += "\n\n" + body }
    }

    /// The issue's title, body and comments as the editor's text.
    private func issueMaterial(_ number: Int, from client: GitHubClient) async throws -> String {
        let issue = try await client.issue(number)
        var material = "GitHub issue #\(number): \(issue.title)\n\n\(issue.body ?? "")"
        let comments = issue.comments ?? []
        if !comments.isEmpty {
            material += "\n\nComments:\n\n" + comments.map { "\($0.author?.login ?? "someone"): \($0.body)" }.joined(separator: "\n\n")
        }
        return material
    }

    /// Open issues of the repository; picking one puts its text and comments into the editor.
    private var issuePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Filter issues", text: $issueFilter).textFieldStyle(.roundedBorder)
            let issues = gitHub.issues.filter {
                issueFilter.isEmpty || "#\($0.number) \($0.title)".localizedCaseInsensitiveContains(issueFilter)
            }
            if issues.isEmpty {
                Text(gitHub.loadingIssues ? "Loading…" : "No open issues").uiFont(.caption).foregroundColor(palette.textDim)
            }
            issueList(issues)
        }
        .padding(10)
    }

    private func issueList(_ issues: [GHIssue]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(issues) { issueRow($0) }
            }
        }
        .frame(width: 420, height: 280)
    }

    private func issueRow(_ issue: GHIssue) -> some View {
        Button(action: { load(issue.number) }) {
            HStack(spacing: 5) {
                Text("#\(issue.number)").uiFont(size: 11, design: .monospaced).foregroundColor(palette.blue)
                Text(issue.title).uiFont(size: 11).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 3).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    /// The picker's choice: the issue is read by the sheet's own task (`pickedIssue`), which ends with the sheet.
    private func load(_ number: Int) {
        picking = false
        pickedIssue = number
    }

    /// The issue's text and comments become the material; the result links to the issue.
    private func loadPicked(_ number: Int) async {
        guard let client = gitHub.client else { return }
        do {
            let material = try await issueMaterial(number, from: client)
            text = material + (text.isEmpty ? "" : "\n\n---\n\n" + text)
            linkedIssue = number
        } catch {
            failed = "Could not read #\(number): \(error.localizedDescription)"
        }
    }

    private var icon: String {
        switch kind {
        case .feature: return "sparkles"
        case .quickFeature: return "bolt"
        case .bug: return "ladybug"
        case .understand: return "magnifyingglass"
        case .research: return "books.vertical"
        }
    }

    private var footnote: String {
        switch kind {
        case .feature, .quickFeature, .bug:
            return made + " It is made in the background: this sheet closes, the window stays free, and the Feature panel opens on it when it is ready."
        case .understand, .research: return made
        }
    }

    /// What Create makes.
    private var made: String {
        let github = gitHub.isAvailable
        switch kind {
        case .feature: return "Creates docs/features/<name>/ (overview, first requirements and questions, your text as a source)" + (github ? " and a GitHub issue." : ". Turn on the GitHub integration to also file an issue.")
        case .quickFeature: return "Creates a one-page feature specification with analysis and discussion, without question rounds" + (github ? " and a GitHub issue." : ".")
        case .bug: return "Writes docs/bugs/BUG-nnn-….md with reproduction steps and the suspected code" + (github ? ", and files it on GitHub." : ". Turn on the GitHub integration to also file it on GitHub.") + " What is still missing is asked in the Feature tab."
        case .understand: return "The answer opens at the top of the X-Ray right panel, with What, Why, How and Origin sections. Sources reveal the evidence in X-Ray or open it. Save as research keeps the answer in docs/research; nothing is saved automatically."
        case .research: return "Opens a mind map at once and fills it from the centre outwards while the assistant works in the background (progress and Cancel under the editor). Every finding on a node is labelled project fact, external fact, AI inference or open assumption, with file paths and URLs. The map is saved as a Markdown file; attachments are copied to docs/research/assets/."
        }
    }

    /// docs/research/<date>-<slug>.md for the question, with a free numeric suffix (DEC-006).
    static func suggestedPath(for question: String, root: URL?) -> String {
        ResearchDocument.relativePath(question: question, date: FeatureStore.today) { path in
            root.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent(path).path) } ?? false
        }
    }

    /// Why `path` cannot be the new research document, or nil.
    static func pathProblem(_ path: String, root: URL) -> String? {
        let path = path.trimmingCharacters(in: .whitespaces)
        if path.isEmpty || !path.hasSuffix(".md") { return "The research is saved as a Markdown file: give a path ending in .md." }
        if path.hasPrefix("/") || path.split(separator: "/").contains("..") { return "Give a path inside the folder, such as docs/research/name.md." }
        if FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) { return "\(path) already exists; choose another name." }
        return nil
    }

    private func submit() {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .understand {
            dismiss()
            codeXRay.understandInXRay(input, attachments: attachments)
            return
        }
        if kind == .research {
            guard let root = flow.projectRoot else { return }
            if let problem = Self.pathProblem(outputPath, root: root) {
                failed = problem
                return
            }
            dismiss()
            research.jobs.start(question: input, relativePath: outputPath.trimmingCharacters(in: .whitespaces),
                                 targets: targets, attachments: attachments)
            return
        }
        // The flow closes the sheet and makes it behind the window; what is not made is opened again from the toolbar's "+".
        flow.submitIntake(kind, IntakeMaterial(input: input, attachments: attachments, linkedIssue: linkedIssue,
                                               commentOnIssue: commentOnIssue))
    }
}
