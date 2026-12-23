import SwiftUI

// MARK: - Editor tabs

/// The editor-area view of a GitHub tab (drawn over the editor like terminal tabs).
struct GitHubTabView: View {
    @Environment(\.palette) private var palette
    let item: GitHubItem
    @EnvironmentObject var flow: FeatureFlowCoordinator
    @EnvironmentObject var codeXRay: CodeAndXRayCoordinator
    @EnvironmentObject var project: ProjectContext

    var body: some View {
        Group {
            switch item {
            case .run(let id, let repo, _):
                if let model = flow.gitHub.runModel(id, repo: repo) {
                    GitHubRunView(model: model, flow: flow, project: project)
                } else { unavailable }
            case .issue(let number, let repo, _):
                if let model = flow.gitHub.issueModel(number, repo: repo) {
                    GitHubIssueView(model: model, gitHub: flow.gitHub, flow: flow)
                } else { unavailable }
            case .pullRequest(let number, let repo, _):
                if let model = flow.gitHub.pullRequestModel(number, repo: repo) {
                    GitHubPullRequestView(model: model, gitHub: flow.gitHub, flow: flow, codeXRay: codeXRay)
                } else { unavailable }
            }
        }
        .background(palette.bg)
    }

    private var unavailable: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle").uiFont(size: 22).foregroundColor(palette.textDim)
            Text("The GitHub integration is off or this folder has no \(item.repo) repository.")
                .uiFont(size: 12).foregroundColor(palette.textDim)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Run

struct GitHubRunView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var model: GitHubRunModel
    let flow: FeatureFlowCoordinator
    let project: ProjectContext
    @State private var expanded: Set<Int> = []
    @State private var search = ""
    @State private var confirmCancel = false

    var body: some View {
        VStack(spacing: 0) {
            header
            if let error = model.error { GitHubErrorBanner(error) }
            if model.explaining || !model.explanation.isEmpty { explanationBox }
            Divider().background(palette.border)
            HStack(spacing: 0) {
                jobList.frame(width: 220)
                Divider().background(palette.border)
                stepsAndLog
            }
        }
    }

    /// Seconds between redraws: every second while the run is going (durations move).
    private var tick: TimeInterval { model.isLive ? 1 : 3600 }

    private var header: some View {
        TimelineView(.periodic(from: .now, by: tick)) { _ in
            headerContent
        }
        .confirmationDialog("Cancel this run?", isPresented: $confirmCancel) {
            Button("Cancel Run", role: .destructive) { model.cancel() }
        }
    }

    private var headerContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            titleLine
            if let run = model.run {
                Text(statusLine(run))
                    .uiFont(size: 11).foregroundColor(palette.textDim)
            }
            actionBar
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var titleLine: some View {
        HStack(spacing: 6) {
            GitHubOutcomeIcon(outcome: model.run?.outcome, size: 14)
            Text(model.run.map { "\($0.workflowName) #\($0.number)" } ?? "Run \(model.runId)")
                .uiFont(size: 14, weight: .semibold).foregroundColor(palette.textBright)
            if let run = model.run {
                Text(run.displayTitle).uiFont(size: 12).foregroundColor(palette.text).lineLimit(1)
            }
            Spacer()
            if model.busy { ProgressView().scaleEffect(0.5) }
        }
    }

    private func statusLine(_ run: GHRun) -> String {
        let line = "\(run.conclusion ?? run.status) · \(run.headBranch) · \(run.event) · \(GHDate.duration(run.duration))"
        guard let attempt = run.attempt, attempt > 1 else { return line }
        return line + " · attempt \(attempt)"
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            if let run = model.run {
                actions(for: run)
            }
            Spacer()
            Button(action: { model.refresh() }) { Image(systemName: "arrow.clockwise") }.help("Refresh")
        }
        .buttonStyle(.link).uiFont(size: 11).disabled(model.busy)
    }

    @ViewBuilder
    private func actions(for run: GHRun) -> some View {
        if run.isActive {
            Button("Cancel Run") { confirmCancel = true }
        } else {
            if run.outcome == .failure { Button("Re-run Failed Jobs") { model.rerun(failedOnly: true) } }
            Button("Re-run All Jobs") { model.rerun(failedOnly: false) }
        }
        Button("Open on GitHub") { gitHubOpenInBrowser(run.url) }
        if run.outcome == .failure {
            Button(action: { model.explainFailure(db: project.database) }) {
                Label("Explain Failure", systemImage: "sparkles")
            }.disabled(model.explaining)
            Button(action: { flow.fixRunWithAI(model) }) {
                Label("Fix with AI", systemImage: "sparkles")
            }.help("Send the failed steps' logs to the AI terminal")
        }
    }

    private var explanationBox: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(model.explaining ? "Reading the failure…" : "Why it failed", systemImage: "sparkles")
                    .uiFont(size: 11, weight: .semibold).foregroundColor(palette.blue)
                Spacer()
            }
            ScrollView {
                Text(model.explanation.isEmpty ? "…" : model.explanation)
                    .uiFont(size: 12).foregroundColor(palette.text).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 180)
        }
        .padding(10).background(palette.bgSidebar)
    }

    private var jobList: some View {
        TimelineView(.periodic(from: .now, by: tick)) { _ in
            jobRows
        }
        .background(palette.bgSidebar)
    }

    private var jobRows: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("Jobs").uiFont(size: 10, weight: .bold).foregroundColor(palette.textDim)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                ForEach(model.jobs) { job in jobRow(job) }
            }
        }
    }

    private func jobRow(_ job: GHJob) -> some View {
        Button(action: { model.select(job) }) {
            HStack(spacing: 6) {
                GitHubOutcomeIcon(outcome: job.outcome, size: 10)
                Text(job.name).uiFont(size: 11).foregroundColor(palette.text).lineLimit(2)
                Spacer(minLength: 4)
                Text(GHDate.duration(job.duration)).uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(model.selected?.databaseId == job.databaseId ? palette.selection.opacity(0.35) : Color.clear)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder
    private var stepsAndLog: some View {
        if let job = model.selected {
            stepsPane(job)
        } else {
            GitHubEmptyList(model.run == nil ? "Loading…" : "No jobs")
        }
    }

    private func stepsPane(_ job: GHJob) -> some View {
        let log = model.logs[job.databaseId]
        return VStack(spacing: 0) {
            logToolbar(job)
            Divider().background(palette.border)
            TimelineView(.periodic(from: .now, by: job.outcome == .running ? 1 : 3600)) { _ in
                stepList(job, log: log)
            }
        }
        .onAppear { expandFailed(job) }
        .onChange(of: job.databaseId) { _ in expandFailed(job) }
    }

    private func logToolbar(_ job: GHJob) -> some View {
        HStack(spacing: 6) {
            Text(job.name).uiFont(size: 12, weight: .semibold).foregroundColor(palette.textBright)
            if model.loadingLog.contains(job.databaseId) { ProgressView().scaleEffect(0.4) }
            Spacer()
            Image(systemName: "magnifyingglass").uiFont(size: 10).foregroundColor(palette.textDim)
            TextField("Search log", text: $search).textFieldStyle(.plain).uiFont(size: 11).frame(width: 180)
            if let url = job.url { Button("Open on GitHub") { gitHubOpenInBrowser(url) }.buttonStyle(.link).uiFont(size: 11) }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    private func stepList(_ job: GHJob, log: [Int: [GHLogLine]]?) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if job.outcome == .running {
                    Text("The log appears when the job finishes; steps update live.")
                        .uiFont(size: 10).foregroundColor(palette.textDim).padding(8)
                }
                ForEach(job.steps ?? [], id: \.number) { step in
                    stepRow(step, job: job, lines: log?[step.number] ?? [])
                }
            }
        }
    }

    private func expandFailed(_ job: GHJob) {
        for step in job.steps ?? [] where step.outcome == .failure { expanded.insert(job.databaseId * 1000 + step.number) }
    }

    /// What the log search looks for; empty shows everything.
    private var logQuery: String { search.trimmingCharacters(in: .whitespaces).lowercased() }

    @ViewBuilder
    private func stepRow(_ step: GHStep, job: GHJob, lines: [GHLogLine]) -> some View {
        let key = job.databaseId * 1000 + step.number
        let query = logQuery
        let shown = query.isEmpty ? lines : lines.filter { $0.text.lowercased().contains(query) }
        let isOpen = expanded.contains(key) || (!query.isEmpty && !shown.isEmpty)
        if query.isEmpty || !shown.isEmpty {
            stepHeader(step, key: key, isOpen: isOpen, matchCount: query.isEmpty ? nil : shown.count)
            if isOpen {
                stepLog(job, lines: lines, shown: shown)
            }
        }
    }

    private func stepHeader(_ step: GHStep, key: Int, isOpen: Bool, matchCount: Int?) -> some View {
        Button(action: { toggleStep(key) }) {
            HStack(spacing: 6) {
                Image(systemName: isOpen ? "chevron.down" : "chevron.right").uiFont(size: 8).foregroundColor(palette.textDim)
                    .frame(width: 10)
                GitHubOutcomeIcon(outcome: step.outcome, size: 10)
                Text(step.name).uiFont(size: 11).foregroundColor(palette.text)
                if let matchCount { Text("\(matchCount)").uiFont(size: 9).foregroundColor(palette.yellow) }
                Spacer()
                Text(GHDate.duration(step.duration)).uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim)
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func toggleStep(_ key: Int) {
        if expanded.contains(key) { expanded.remove(key) } else { expanded.insert(key) }
    }

    @ViewBuilder
    private func stepLog(_ job: GHJob, lines: [GHLogLine], shown: [GHLogLine]) -> some View {
        if lines.isEmpty {
            Text(emptyLogText(job))
                .uiFont(size: 10).foregroundColor(palette.textDim).padding(.leading, 40).padding(.vertical, 2)
        } else {
            ForEach(shown.suffix(logQuery.isEmpty ? 5000 : 2000), id: \.index) { line in
                logLine(line)
            }
        }
    }

    private func emptyLogText(_ job: GHJob) -> String {
        if job.outcome == .running { return "Running…" }
        return model.loadingLog.contains(job.databaseId) ? "Loading log…" : "No output"
    }

    private func logLine(_ line: GHLogLine) -> some View {
        Text(line.text.isEmpty ? " " : line.text)
            .uiFont(size: 11, design: .monospaced)
            .foregroundColor(line.isError ? palette.red : line.isWarning ? palette.yellow : palette.text)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 40).padding(.trailing, 12)
            .background(line.isError ? palette.red.opacity(0.08) : Color.clear)
    }
}
