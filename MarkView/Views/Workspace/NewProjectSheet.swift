import SwiftUI

// MARK: - Start a Project from Scratch

/// Idea → clarification → confirmed brief → destination → local project → optional GitHub
/// (docs/features/start-a-project-from-scratch). Closing the sheet keeps the draft; the welcome
/// screen resumes or discards it (DEC-015).
struct NewProjectSheet: View {
    @Environment(\.palette) private var palette
    @ObservedObject var workspaceManager: WorkspaceManager
    @StateObject private var flow: NewProjectFlow
    @Environment(\.dismiss) private var dismiss
    @State private var idea = ""
    @State private var attachments: [URL] = []
    @State private var editorFocused = false
    @State private var confirmingDiscard = false
    @State private var publisher: GitHubPublisher?

    init(request: NewProjectRequest, workspaceManager: WorkspaceManager) {
        self.workspaceManager = workspaceManager
        _flow = StateObject(wrappedValue: NewProjectFlow(resume: request.resume))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            switch flow.step {
            case .idea: ideaStep
            case .clarify: ClarifyStep(flow: flow, store: flow.store, workspaceManager: workspaceManager)
            case .destination: destinationStep
            case .github(let url): githubStep(url)
            }
            if let error = flow.error {
                Text(error).uiFont(.caption).foregroundColor(.red).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            footer
        }
        .padding(16)
        .frame(width: 680)
        .frame(minHeight: 460)
        .onDisappear { flow.close() }
        .confirmationDialog("Discard this project draft?", isPresented: $confirmingDiscard) {
            Button("Discard Draft", role: .destructive) {
                flow.startDiscard { dismiss() }
            }
        } message: {
            Text("The idea and everything clarified so far are deleted. No project folder was created.")
        }
    }

    // MARK: Header and footer

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "sparkles.rectangle.stack").foregroundColor(palette.blue)
                Text(flow.draft.map { $0.title.isEmpty ? "New Project" : $0.title } ?? "New Project").uiFont(.headline)
                Spacer()
            }
            HStack(spacing: 4) {
                ForEach(Array(["Idea", "Clarify", "Create", "GitHub"].enumerated()), id: \.offset) { index, name in
                    stepName(name, at: index)
                }
            }
        }
    }

    @ViewBuilder private func stepName(_ name: String, at index: Int) -> some View {
        Text("\(index + 1) \(name)")
            .uiFont(size: 10, weight: index == stepIndex ? .bold : .regular)
            .foregroundColor(index == stepIndex ? palette.textBright : index < stepIndex ? palette.green : palette.textDim)
        if index < 3 { Image(systemName: "chevron.right").uiFont(size: 8).foregroundColor(palette.textDim) }
    }

    private var stepIndex: Int {
        switch flow.step {
        case .idea: return 0
        case .clarify: return 1
        case .destination: return 2
        case .github: return 3
        }
    }

    private var footer: some View {
        HStack {
            if flow.working {
                ProgressView().scaleEffect(0.6)
                Text(flow.step == .destination ? "Creating the project…" : "Analyzing the idea…").uiFont(.caption).foregroundColor(palette.textDim)
            }
            if canDiscard {
                Button("Discard Draft…") { confirmingDiscard = true }.disabled(flow.working)
            }
            Spacer()
            stepButtons
        }
    }

    private var canDiscard: Bool { flow.draft != nil && (flow.step == .clarify || flow.step == .destination) }

    @ViewBuilder private var stepButtons: some View {
        switch flow.step {
        case .idea: ideaButtons
        case .clarify: clarifyButtons
        case .destination: destinationButtons
        case .github:
            if publisher == nil {
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
    }

    @ViewBuilder private var ideaButtons: some View {
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Start") { flow.startIdea(idea, attachments: attachments) }
            .keyboardShortcut(.defaultAction)
            .disabled(flow.working || idea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    @ViewBuilder private var clarifyButtons: some View {
        Button("Continue Later") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Confirm Brief") { flow.startConfirm() }
            .keyboardShortcut(.defaultAction)
            .disabled(!flow.canConfirm || flow.working || assistantBusy)
            .help(flow.canConfirm ? "The brief is clear: choose where to create the project" : "Answer the blocking questions first")
    }

    @ViewBuilder private var destinationButtons: some View {
        Button("Back to Clarification") { flow.startReopenClarification() }
            .disabled(flow.working || flow.creationLocked)
        Button("Continue Later") { dismiss() }.keyboardShortcut(.cancelAction).disabled(flow.working)
        Button(flow.creationLocked ? "Retry" : "Create Project") { create() }
            .keyboardShortcut(.defaultAction)
            .disabled(flow.working || destinationProblem != nil)
    }

    private var assistantBusy: Bool { !flow.assistant.running.isEmpty || !flow.assistant.preparing.isEmpty }

    // MARK: 1 Idea (REQ-001)

    private var ideaStep: some View {
        DictationInput(text: $idea, isFocused: { editorFocused }) { voice in
            VStack(alignment: .leading, spacing: 8) {
                Text("Describe what you want to build — a sentence is enough. MarkView asks what it needs to know, you confirm the brief, and only then is a project folder created. GitHub is optional.")
                    .uiFont(.caption).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                IntakeTextEditor(text: $idea, focused: $editorFocused, attach: { attach($0) }, failed: { flow.error = $0 })
                    .frame(minHeight: 220)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(voice.isRecording ? palette.red : palette.border, lineWidth: voice.isRecording ? 2 : 1))
                    .overlay(alignment: .bottomTrailing) { voice.mic().padding(6) }
                voice.status
                IntakeAttachmentBar(attachments: $attachments, projectRoot: nil)
                Text("The draft is kept on this Mac until the project is created; you can continue it later from the welcome screen.")
                    .uiFont(.caption2).foregroundColor(palette.textDim)
            }
        }
    }

    private func attach(_ urls: [URL]) {
        attachments += urls.filter { !attachments.contains($0) }
    }

    // MARK: 3 Destination (REQ-004, DEC-009)

    private var destination: URL { flow.parentFolder.appendingPathComponent(flow.folderName, isDirectory: true) }

    private var destinationProblem: String? {
        if let problem = ProjectNaming.folderNameProblem(flow.folderName) { return problem }
        if flow.draft?.createdPath != destination.path, FileManager.default.fileExists(atPath: destination.path) {
            return "“\(flow.folderName)” already exists there. Choose another name or location — nothing in it will be changed."
        }
        return nil
    }

    private var destinationStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let feature = flow.feature {
                BriefSummary(feature: feature, goal: flow.goal, compact: true)
            }
            Divider()
            HStack {
                Text("Create in").frame(width: 80, alignment: .leading)
                Text(flow.parentFolder.path).uiFont(size: 11, design: .monospaced).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Choose…") { chooseParent() }.disabled(flow.working || flow.creationLocked)
            }
            HStack {
                Text("Folder name").frame(width: 80, alignment: .leading)
                TextField("project-name", text: $flow.folderName).textFieldStyle(.roundedBorder)
                    .disabled(flow.working || flow.creationLocked)
            }
            if let problem = destinationProblem {
                Text(problem).uiFont(.caption).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(destination.path).uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim).textSelection(.enabled)
            }
            createdFiles
            if let draft = flow.draft, let created = draft.createdPath {
                Text("Creation stopped at \(created). Retry continues in that folder; nothing else is touched.")
                    .uiFont(.caption).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    /// What "Create Project" writes into the new folder.
    private var createdFiles: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("MarkView creates:").uiFont(.caption, weight: .semibold)
            Group {
                Text("• README.md — the brief, with a link to the specification")
                if let feature = flow.feature { specificationLine(feature) }
                Text("• .gitignore — keeps MarkView's local .dde/ folder out of Git")
                Text("• a local Git repository; nothing is committed until you publish")
            }
            .uiFont(.caption).foregroundColor(palette.textDim)
        }
    }

    private func specificationLine(_ feature: Feature) -> some View {
        Text("• docs/features/\(feature.slug)/ — the brief, \(Self.count(feature.list(.decision).count, "decision")), \(Self.count(feature.activeRequirements.count, "requirement")), \(Self.count(flow.openQuestions.count, "open question"))")
    }

    private static func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }

    private func chooseParent() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = flow.parentFolder
        panel.prompt = "Choose"
        panel.message = "Choose the folder the new project is created in"
        if panel.runModal() == .OK, let url = panel.url { flow.parentFolder = url }
    }

    private func create() {
        flow.startCreate { url, slug in
            let features = workspaceManager.flow
            let opening = workspaceManager.openFolder(url)
            // The specification shows once the new folder has opened; the window's close or another folder ends the wait.
            workspaceManager.taskBag.store(Task {
                if await opening.value { features.showCreatedProject(url, specification: slug) }
            }, for: "show-created-project")
        }
    }

    // MARK: 4 GitHub (REQ-003)

    @ViewBuilder
    private func githubStep(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill").foregroundColor(palette.green)
                Text("Project created").uiFont(size: 13, weight: .semibold)
            }
            Text(url.path).uiFont(size: 11, design: .monospaced).textSelection(.enabled)
            Text("It is open in this window with its specification. A local Git repository is initialized; the files are not committed yet.")
                .uiFont(.caption).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            Divider()
            if let publisher {
                GitHubPublishView(publisher: publisher) { self.publisher = nil; dismiss() }
            } else {
                githubOffer(url)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func githubOffer(_ url: URL) -> some View {
        Text("Connect it to GitHub? (optional)").uiFont(size: 12, weight: .semibold)
        Text("You choose the owner, the name and the visibility, and review the first commit before anything is published. You can also do this later: Git tab › Publish to GitHub…, or File › Publish to GitHub….")
            .uiFont(.caption).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        Button("Connect to GitHub…") { connectGitHub(url) }
    }

    private func connectGitHub(_ url: URL) {
        let manager = workspaceManager
        let publisher = GitHubPublisher(root: url) { [weak manager] slug in
            // nil from activateGitHub is success: only a missing window is an error here.
            guard let manager else { return "The window was closed." }
            return await manager.flow.activateGitHub(expecting: slug, in: url)
        }
        self.publisher = publisher
        publisher.startPrepare()
    }
}

// MARK: - Welcome screen

/// Unfinished new projects on the welcome screen: Resume or Discard (DEC-015).
struct ProjectDraftList: View {
    @Environment(\.palette) private var palette
    @ObservedObject var drafts: ProjectDraftStore
    let resume: (UUID) -> Void
    @State private var discarding: ProjectDraft?

    var body: some View {
        if !drafts.drafts.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Unfinished projects").uiFont(size: 11, weight: .semibold).foregroundColor(palette.textDim)
                ForEach(drafts.drafts) { draft in row(draft) }
            }
            .frame(width: 420)
            .confirmationDialog("Discard “\(discarding?.displayTitle ?? "")”?", isPresented: isConfirmingDiscard) {
                Button("Discard Draft", role: .destructive) { discardSelected() }
            } message: {
                Text("The idea and everything clarified so far are deleted. A folder already created for it is left as it is.")
            }
        }
    }

    private var isConfirmingDiscard: Binding<Bool> {
        Binding(get: { discarding != nil }, set: { if !$0 { discarding = nil } })
    }

    private func discardSelected() {
        if let id = discarding?.id { drafts.startRemove(id) }
        discarding = nil
    }

    private func row(_ draft: ProjectDraft) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(draft.displayTitle).uiFont(size: 12).foregroundColor(palette.textBright)
                Text(draft.resumeDescription).uiFont(size: 10).foregroundColor(palette.textDim)
            }
            Spacer()
            Button("Resume") { resume(draft.id) }
            Button("Discard…") { discarding = draft }
        }
        .padding(6).background(palette.bgInput.opacity(0.6)).cornerRadius(5)
    }
}
