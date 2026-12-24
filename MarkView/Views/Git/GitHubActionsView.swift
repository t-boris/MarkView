import SwiftUI

// MARK: Actions

struct GitHubActionsView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var gitHub: GitHubStore
    let flow: FeatureFlowCoordinator
    /// Shows a file of the project in a tab of the window (a workflow file); the window's command, handed down by the Git tab.
    let openFile: (URL) -> Void
    @State private var search = ""
    @State private var showDispatch = false

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            GitHubErrorBanner(gitHub.lastError)
            Divider().background(palette.border)
            runList
        }
        .onAppear {
            if gitHub.runs.isEmpty { gitHub.refreshRuns() }
            if gitHub.workflows.isEmpty { gitHub.refreshWorkflows() }
        }
        .sheet(isPresented: $showDispatch) { GitHubDispatchSheet(gitHub: gitHub) }
    }

    private var filterBar: some View {
        GitHubSectionBar(search: $search, loading: gitHub.loadingRuns, refresh: {
            gitHub.refreshRuns(); gitHub.refreshWorkflows()
        }) {
            Picker("", selection: $gitHub.runWorkflow) {
                Text("All workflows").tag(Int?.none)
                ForEach(gitHub.workflows) { Text($0.name).tag(Optional($0.id)) }
            }.labelsHidden().controlSize(.small).fixedSize()
            Picker("", selection: $gitHub.runBranch) {
                Text("All branches").tag("")
                if !gitHub.branch.isEmpty { Text(gitHub.branch).tag(gitHub.branch) }
            }.labelsHidden().controlSize(.small).fixedSize()
            workflowMenu
        }
    }

    @ViewBuilder
    private var runList: some View {
        let list = gitHub.runs.filter { gitHubMatches(search, $0.workflowName, $0.displayTitle, $0.headBranch, $0.event, "#\($0.number)") }
        if list.isEmpty {
            GitHubEmptyList(gitHub.loadingRuns ? "Loading…" : "No workflow runs")
        } else {
            // Redrawn every few seconds so running durations move.
            TimelineView(.periodic(from: .now, by: gitHub.runs.contains(where: \.isActive) ? 5 : 3600)) { _ in
                rows(list)
            }
        }
    }

    private func rows(_ list: [GHRun]) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(list) { run in
                    entry(run)
                    Divider().background(palette.border)
                }
            }
        }
    }

    private func entry(_ run: GHRun) -> some View {
        Button(action: { openTab(run) }) { row(run) }
        .buttonStyle(.plain)
    }

    private func openTab(_ run: GHRun) {
        guard let repo = gitHub.selectedRepo?.slug else { return }
        flow.openGitHubTab(.run(id: run.databaseId, repo: repo, title: "⚙ \(run.workflowName) #\(run.number)"))
    }

    private var workflowMenu: some View {
        Menu {
            Button("Run Workflow…") { showDispatch = true }
            if !gitHub.workflows.isEmpty {
                Divider()
                editWorkflowMenu
            }
        } label: {
            Image(systemName: "play.circle").uiFont(size: 11).foregroundColor(palette.blue)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Run a workflow, or edit a workflow file")
    }

    private var editWorkflowMenu: some View {
        Menu("Edit Workflow File") {
            ForEach(gitHub.workflows) { workflow in
                Button(workflow.name) { openWorkflowFile(workflow) }
            }
        }
    }

    private func openWorkflowFile(_ workflow: GHWorkflow) {
        guard let root = gitHub.root, !workflow.path.split(separator: "/").contains("..") else { return }
        let url = root.appendingPathComponent(workflow.path)
        if FileManager.default.fileExists(atPath: url.path) {
            openFile(url)
        } else if let web = gitHub.selectedRepo?.webURL {
            gitHubOpenInBrowser(web.absoluteString + "/blob/HEAD/" + workflow.path)
        }
    }

    private func row(_ run: GHRun) -> some View {
        HStack(alignment: .top, spacing: 6) {
            GitHubOutcomeIcon(outcome: run.outcome, size: 11).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(run.workflowName).uiFont(size: 11, weight: .medium).foregroundColor(palette.text).lineLimit(1)
                    Text("#\(run.number)").uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
                    Spacer(minLength: 4)
                    Text(GHDate.duration(run.duration)).uiFont(size: 9, design: .monospaced)
                        .foregroundColor(run.isActive ? palette.yellow : palette.textDim)
                }
                Text(run.displayTitle).uiFont(size: 10).foregroundColor(palette.text).lineLimit(1)
                Text("\(run.headBranch) · \(run.event) · \(run.isActive ? "running" : GHDate.ago(run.createdAt))")
                    .uiFont(size: 9).foregroundColor(palette.textDim).lineLimit(1)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// "Run workflow…": a `workflow_dispatch` workflow, the branch, and its inputs.
struct GitHubDispatchSheet: View {
    @Environment(\.palette) private var palette
    @ObservedObject var gitHub: GitHubStore
    @Environment(\.dismiss) private var dismiss
    @State private var workflowId: Int?
    @State private var ref = ""
    @State private var inputs: [GHWorkflowInput] = []
    @State private var values: [String: String] = [:]
    @State private var dispatchable = true
    @State private var loading = false

    private static let jobKey = "dispatch-workflow"
    private var job: GitHubStore.Job? { gitHub.jobs[Self.jobKey] }
    private var working: Bool { job?.isRunning == true }
    private var error: String? { job?.failure }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Run Workflow").uiFont(.headline)
            Picker("Workflow", selection: $workflowId) {
                Text("Choose…").tag(Int?.none)
                ForEach(gitHub.workflows.filter { $0.state == "active" }) { Text($0.name).tag(Optional($0.id)) }
            }
            TextField("Branch or tag", text: $ref).textFieldStyle(.roundedBorder)
            if loading { ProgressView().scaleEffect(0.6) }
            if !dispatchable {
                Text("This workflow has no `workflow_dispatch` trigger, so it cannot be started by hand. Add one to its file to run it from here.")
                    .uiFont(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(inputs, id: \.name) { input in inputField(input) }
            if let error { Text(error).uiFont(.caption).foregroundColor(.red).textSelection(.enabled) }
            footer
        }
        .padding(16)
        .frame(minWidth: 420)
        .onAppear {
            gitHub.clearJob(Self.jobKey)
            if ref.isEmpty { ref = gitHub.branch }
        }
        // The sheet owns the read of the inputs: choosing another workflow ends the one before it, and closing the sheet ends it.
        .task(id: workflowId) { await loadInputs() }
        .onChange(of: job?.end) { end in
            if end == .done { gitHub.clearJob(Self.jobKey); dismiss() }
        }
    }

    private var footer: some View {
        HStack {
            if working { ProgressView().scaleEffect(0.6) }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Run") { run() }
                .keyboardShortcut(.defaultAction)
                .disabled(cannotRun)
        }
    }

    private var cannotRun: Bool { working || workflowId == nil || !dispatchable || ref.isEmpty || missingRequired }

    private var missingRequired: Bool {
        inputs.contains { $0.required && (values[$0.name] ?? "").isEmpty }
    }

    @ViewBuilder
    private func inputField(_ input: GHWorkflowInput) -> some View {
        let binding = Binding(get: { values[input.name] ?? "" }, set: { values[input.name] = $0 })
        VStack(alignment: .leading, spacing: 2) {
            control(for: input, value: binding)
            if let description = input.description, !description.isEmpty {
                Text(description).uiFont(.caption2).foregroundColor(palette.textDim)
            }
        }
    }

    @ViewBuilder
    private func control(for input: GHWorkflowInput, value: Binding<String>) -> some View {
        switch input.type {
        case "boolean":
            Toggle(input.name, isOn: Binding(get: { value.wrappedValue == "true" }, set: { value.wrappedValue = $0 ? "true" : "false" }))
        case "choice":
            Picker(input.name + (input.required ? " *" : ""), selection: value) {
                ForEach(input.options, id: \.self) { Text($0).tag($0) }
            }
        default:
            TextField(input.name + (input.required ? " *" : ""), text: value).textFieldStyle(.roundedBorder)
        }
    }

    /// Read the inputs from the workflow file (the local copy, else GitHub's).
    private func loadInputs() async {
        inputs = []; values = [:]; dispatchable = true
        guard let id = workflowId, let workflow = gitHub.workflows.first(where: { $0.id == id }),
              let root = gitHub.root, let client = gitHub.client else { return }
        loading = true
        defer { if workflowId == id { loading = false } }
        var text = (try? String(contentsOf: root.appendingPathComponent(workflow.path), encoding: .utf8)) ?? ""
        if text.isEmpty { text = (try? await client.workflowFile(workflow.path)) ?? "" }
        let parsed = GHWorkflowFile.dispatchInputs(text)
        guard !Task.isCancelled, workflowId == id else { return }
        dispatchable = text.isEmpty || parsed.dispatchable
        inputs = parsed.inputs
        for input in parsed.inputs {
            values[input.name] = input.defaultValue ?? (input.type == "choice" ? input.options.first ?? "" : input.type == "boolean" ? "false" : "")
        }
    }

    private func run() {
        guard let id = workflowId, let client = gitHub.client else { return }
        let chosen = values.filter { !$0.value.isEmpty }, ref = ref
        gitHub.start(Self.jobKey, label: "Starting…") {
            do {
                try await client.dispatch(workflow: id, ref: ref, inputs: chosen)
                // The new run appears after a moment.
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { return nil }
                gitHub.refreshRuns()
                return nil
            } catch { return error.localizedDescription }
        }
    }
}
