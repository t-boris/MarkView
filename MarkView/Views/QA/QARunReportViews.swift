import AppKit
import SwiftUI

// End-to-End QA (feature end-to-end-qa, REQ-015): deciding what to do about what a run found. The finding bar marks a finding (bug
// confirmed, not a bug, workaround, seen);
// the runs list and the run report bring a finished run back after the app was restarted.

// MARK: - Marking a finding

extension QATriageState: Identifiable {
    public var id: String { rawValue }
}

/// The marks of a finding: the buttons it offers, or the mark it has with a way to take it back. A workaround is asked for in a small box.
struct QAFindingTriageBar: View {
    @Environment(\.palette) private var palette
    let finding: QAFinding
    let mark: (QATriageState?, String) -> Void
    @State private var asking: QATriageState?
    @State private var note = ""

    var body: some View {
        HStack(spacing: 6) {
            if let state = finding.triage {
                Label(state.title, systemImage: icon(state)).uiFont(size: 10.5, weight: .semibold).foregroundColor(color(state))
                if let words = finding.triageNote {
                    Text(words).uiFont(size: 10.5).foregroundColor(palette.textDim).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Button("Undo") { mark(nil, "") }.buttonStyle(.link).uiFont(size: 10.5)
            } else {
                stateButtons
            }
            Spacer(minLength: 0)
        }
        .popover(item: $asking, arrowEdge: .bottom) { state in form(state) }
    }

    private var stateButtons: some View {
        ForEach(QATriage.states(for: finding)) { state in
            Button(state.action) { choose(state) }.controlSize(.small).uiFont(size: 10.5)
        }
    }

    private func choose(_ state: QATriageState) {
        if state.needsNote {
            note = ""
            asking = state
        } else {
            mark(state, "")
        }
    }

    private func form(_ state: QATriageState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(state.notePrompt).uiFont(size: 11.5, weight: .semibold)
            TextField("", text: $note).frame(width: 320).onSubmit { save(state) }
            HStack {
                Spacer()
                Button("Cancel") { asking = nil }.keyboardShortcut(.cancelAction)
                Button("Save") { save(state) }.keyboardShortcut(.defaultAction)
                    .disabled(state.needsNote && QATriage.clean(note).isEmpty)
            }
        }
        .padding(12)
    }

    private func save(_ state: QATriageState) {
        guard !(state.needsNote && QATriage.clean(note).isEmpty) else { return }
        asking = nil
        mark(state, note)
    }

    private func icon(_ state: QATriageState) -> String {
        switch state {
        case .confirmed: return "checkmark.seal.fill"
        case .notABug: return "xmark.circle.fill"
        case .workaround: return "arrow.triangle.branch"
        case .seen: return "eye.fill"
        case .dismissed: return "minus.circle.fill"
        }
    }

    private func color(_ state: QATriageState) -> Color {
        switch state {
        case .confirmed: return palette.red
        case .workaround: return palette.orange
        case .notABug, .seen, .dismissed: return palette.textDim
        }
    }
}

// MARK: - The runs of a scenario

/// A scenario's earlier runs on the Run tab: when, how each branch ended, how many findings are still unmarked. A run can be deleted, or
/// all of them; the person is asked first, with what goes and whether a filed bug names it (Q-010). A run that has not ended is not listed
/// for deletion, and a run in progress has no record on disk yet, so neither can be deleted from here.
struct QARunsList: View {
    @Environment(\.palette) private var palette
    @ObservedObject var archive: QARunArchive
    let scenarioID: String
    let phase: QARunModel.Phase

    private var busy: Bool { archive.cleaning }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text("Earlier runs").uiFont(size: 11.5, weight: .semibold)
            if archive.runs.isEmpty {
                Text("None yet. A finished run is kept here with its findings.").uiFont(size: 10.5).foregroundColor(palette.textDim)
            }
            ForEach(archive.runs.prefix(30), id: \.id) { run in runRow(run) }
            if let problem = archive.cleanupProblem { Text(problem).uiFont(size: 10.5).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true) }
            if !endedRuns.isEmpty {
                Button("Delete all runs of this scenario…") {
                    ask(endedRuns.map(\.id), title: "Delete \(endedRuns.count == 1 ? "the run" : "all \(endedRuns.count) runs") of this scenario?", action: endedRuns.count == 1 ? "Delete run" : "Delete all runs")
                }
                .buttonStyle(.link).uiFont(size: 10.5).disabled(busy)
            }
        }
        .onAppear { archive.reload(scenarioID: scenarioID) }
        .onChange(of: scenarioID) { archive.reload(scenarioID: $0) }
        .onChange(of: phase) { if $0 == .finished { archive.reload(scenarioID: scenarioID) } }
        .confirmationDialog(archive.deleteQuestion?.title ?? "", isPresented: Binding(get: { archive.deleteQuestion != nil }, set: { if !$0 { archive.dismissDeleteQuestion() } }), titleVisibility: .visible, presenting: archive.deleteQuestion) { asked in
            Button(asked.action, role: .destructive) { archive.startDeletion(asked) }
            Button("Cancel", role: .cancel) {}
        } message: { asked in
            Text(message(asked.plan))
        }
    }

    private func runRow(_ run: QARunRecord) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button { archive.open(run.id) } label: { runLabel(run) }
                .buttonStyle(.plain)
            if run.finishedAt != nil {
                deleteButton(run)
            }
        }
    }

    private func runLabel(_ run: QARunRecord) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(run.startedAt.formatted(date: .abbreviated, time: .shortened)).uiFont(size: 11, weight: .medium)
                Text(summary(run)).uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(2).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").uiFont(size: 10).foregroundColor(palette.textDim)
        }
        .contentShape(Rectangle())
    }

    private func deleteButton(_ run: QARunRecord) -> some View {
        Button { ask([run.id], title: "Delete the run of \(run.startedAt.formatted(date: .abbreviated, time: .shortened))?", action: "Delete run") } label: {
            Image(systemName: "trash").uiFont(size: 10.5)
        }
        .buttonStyle(.borderless).foregroundColor(palette.textDim)
        .disabled(busy).help("Delete run").accessibilityLabel("Delete run")
    }

    /// The runs that can be deleted: those that have ended.
    private var endedRuns: [QARunRecord] { archive.runs.filter { $0.finishedAt != nil } }

    private func ask(_ ids: [String], title: String, action: String) {
        archive.startDeletionPlan(ids, title: title, action: action)
    }

    /// What the dialog says under its title: how much goes, that it goes for good, and whether a filed bug names any of the runs.
    private func message(_ plan: QARunCleanup.Plan) -> String {
        let size = ByteCountFormatter.string(fromByteCount: plan.bytes, countStyle: .file)
        let count = plan.runIDs.count
        var parts = ["The recording and the screenshots of \(count == 1 ? "this run" : "these \(count) runs") (\(size)) are deleted from this Mac, not moved to the Trash."]
        if !plan.namedByBugs.isEmpty {
            let named = plan.namedByBugs.count
            parts.append(count == 1 ? "A filed bug names this run: the video it points to will be gone."
                                    : "\(named) of them \(named == 1 ? "is" : "are") named by filed bugs: the videos those bugs point to will be gone.")
        }
        if !plan.bugsChecked { parts.append("The bug reports could not be read, so it is not known whether a bug names \(count == 1 ? "this run" : "any of them").") }
        if !plan.namedByCockpit.isEmpty { parts.append("Copilot Cockpit results link to \(count == 1 ? "this run" : "some of these runs"); their detailed QA data will no longer be available.") }
        if !plan.cockpitChecked { parts.append("Cockpit links could not be checked; deletion will be refused until they can be read.") }
        return parts.joined(separator: " ")
    }

    private func summary(_ run: QARunRecord) -> String {
        let counts = Dictionary(grouping: run.results, by: { $0.verdict.outcome }).mapValues(\.count)
        let parts = [QAOutcome.passed, .failed, .blocked, .interrupted, .uncovered].compactMap { outcome in counts[outcome].map { "\($0) \(outcome.label.lowercased())" } }
        var text = parts.isEmpty ? (run.finishedAt == nil ? "Not finished" : "No result") : parts.joined(separator: " · ")
        if let findings = QATriage.summary(run.findings) { text += " · " + findings }
        return text
    }
}

// MARK: - A run opened from the list

struct QARunReportView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var archive: QARunArchive
    let scenario: QAScenario
    let record: QARunRecord
    let onClose: () -> Void
    @State private var showUncovered = false
    @State private var exportingFinding: QAFinding?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { onClose() } label: { Label("Back to the scenario", systemImage: "chevron.left") }.uiFont(size: 11)
                Spacer()
                Text("Run of \(record.startedAt.formatted(date: .abbreviated, time: .shortened))").uiFont(size: 11.5, weight: .medium)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            ScrollView { report }
        }
        .background(palette.bg)
        .sheet(item: $exportingFinding) { finding in
            QARegressionExportSheet(
                origin: QARegressionOrigin(finding: finding, run: record, scenario: scenario, findingFrameURL: archive.frame(of: finding, in: record)),
                projectRoot: archive.root,
                bugFiler: archive.bugFiler,
                onExported: { relativePath in
                    archive.recordRegressionExport(runID: record.id, findingID: finding.id, relativePath: relativePath)
                },
                onClose: { exportingFinding = nil }
            )
        }
    }

    private var report: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let notice = archive.notice { Text(notice).uiFont(size: 10.5).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true) }
            results
            if scenario.appKind != .api || !record.findings.isEmpty { findings }
            timeline
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Branches

    private var results: some View {
        let branches = record.lines.map { QABranch(nodes: $0.branch.components(separatedBy: ">")) }
        let labels = scenario.displayLabels(for: branches)
        let completed = record.lines.filter { $0.outcome != .uncovered && $0.outcome != nil }
        let uncovered = record.lines.filter { $0.outcome == .uncovered || $0.outcome == nil }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Branches (\(record.lines.count))").uiFont(size: 11.5, weight: .semibold)
            ForEach(completed, id: \.branch) { line in resultLine(line, label: labels[line.branch] ?? line.branch) }
            if !uncovered.isEmpty {
                uncoveredBranches(uncovered, labels: labels)
            }
        }
    }

    private func uncoveredBranches(_ uncovered: [QARunLine], labels: [String: String]) -> some View {
        DisclosureGroup(isExpanded: $showUncovered) {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(uncovered, id: \.branch) { line in resultLine(line, label: labels[line.branch] ?? line.branch) }
            }.padding(.top, 6)
        } label: { Text("Not executed (\(uncovered.count))").uiFont(size: 11, weight: .medium) }
    }

    private func resultLine(_ line: QARunLine, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(line.outcome?.label ?? "Not run").uiFont(size: 10.5, weight: .semibold).foregroundColor(.white)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Capsule().fill(tint(line.outcome)))
                Text(label).uiFont(size: 11.5, weight: .medium).lineLimit(2)
                Spacer(minLength: 0)
                if let video = archive.video(of: line.branch, in: record) {
                    videoButton(video)
                }
            }
            if let reason = line.reason, !reason.isEmpty {
                Text(reason).uiFont(size: 10.5).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func videoButton(_ video: URL) -> some View {
        Button { NSWorkspace.shared.open(video) } label: { Label("Video", systemImage: "play.rectangle") }
            .buttonStyle(.borderless).uiFont(size: 10.5)
    }

    private func tint(_ outcome: QAOutcome?) -> Color {
        switch outcome {
        case .passed?: return palette.green
        case .failed?: return palette.red
        case .blocked?, .interrupted?: return palette.orange
        case .uncovered?, nil: return palette.textDim
        }
    }

    // MARK: Findings

    private var findings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(record.findings.isEmpty ? "Findings" : "Findings (\(record.findings.count))").uiFont(size: 11.5, weight: .semibold)
            if record.findings.isEmpty {
                Text("The review found nothing to report in this run.").uiFont(size: 10.5).foregroundColor(palette.textDim)
            }
            ForEach(record.findings) { finding in findingRow(finding) }
        }
    }

    private func findingRow(_ finding: QAFinding) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if let url = archive.frame(of: finding, in: record) {
                Button { openViewer(at: finding.id) } label: { QAFileThumbnail(url: url) }
                    .buttonStyle(.plain).accessibilityLabel("Enlarge the screenshot").help("Click to enlarge")
            }
            findingDetails(finding)
            Spacer(minLength: 0)
        }
    }

    private func findingDetails(_ finding: QAFinding) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(finding.title).uiFont(size: 11.5, weight: .semibold).fixedSize(horizontal: false, vertical: true)
            Text("\(finding.severity.rawValue) · \(finding.isDefect ? "defect" : "suggestion")").uiFont(size: 10).foregroundColor(palette.textDim)
            if !finding.detail.isEmpty { Text(finding.detail).uiFont(size: 10.5).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true) }
            if !finding.proposal.isEmpty { Text("Better: " + finding.proposal).uiFont(size: 10.5).fixedSize(horizontal: false, vertical: true) }
            findingActions(finding)
            if let savedPath = finding.regressionTestPath, !savedPath.isEmpty {
                Label("Regression test: \(savedPath)", systemImage: "checkmark.circle.fill")
                    .uiFont(size: 10)
                    .foregroundColor(palette.green)
                    .textSelection(.enabled)
            }
        }
    }

    private func findingActions(_ finding: QAFinding) -> some View {
        HStack(alignment: .center, spacing: 8) {
            QAFindingTriageBar(finding: finding) { state, note in archive.mark(finding.id, state, note: note) }
            if scenario.appKind == .web {
                saveRegressionTestButton(finding)
            }
        }
    }

    private func saveRegressionTestButton(_ finding: QAFinding) -> some View {
        Button {
            exportingFinding = finding
        } label: {
            Label("Save as regression test", systemImage: "testtube.2")
        }
        .controlSize(.small)
        .uiFont(size: 10.5)
        .accessibilityLabel("Save as regression test")
    }

    private func openViewer(at id: String) {
        let slides = record.findings.compactMap { finding -> QAViewerSlide? in
            guard let url = archive.frame(of: finding, in: record) else { return nil }
            let words = [finding.title, finding.detail, finding.proposal.isEmpty ? "" : "Better: " + finding.proposal].filter { !$0.isEmpty }.joined(separator: "\n")
            return QAViewerSlide(id: finding.id, title: finding.title, caption: words, file: url, image: { NSImage(contentsOf: url) })
        }
        QAViewer.show(title: "Run of \(record.startedAt.formatted(date: .abbreviated, time: .shortened))", palette: palette) { QAViewerBody(slides: slides, start: id) }
    }

    // MARK: What happened

    private var timeline: some View {
        DisclosureGroup("What happened (\(record.timeline.count))") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(record.timeline, id: \.id) { entry in timelineRow(entry) }
            }
            .padding(.top, 4)
        }
        .uiFont(size: 11.5, weight: .semibold)
    }

    private func timelineRow(_ entry: QATimelineEntry) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(clock(entry.time)).uiFont(size: 10).foregroundColor(palette.textDim).monospacedDigit().frame(width: 38, alignment: .trailing)
            Text(entry.text).textSelection(.enabled).uiFont(size: 10.5).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func clock(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

/// A small picture of a file, read off the main thread.
struct QAFileThumbnail: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                Rectangle().fill(Color.black.opacity(0.2))
            }
        }
        .frame(width: 120, height: 75)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.gray.opacity(0.3)))
        .task(id: url) {
            let picture = await Task.detached(priority: .utility) { () -> CGImage? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return QAFrameComposer.thumbnailImage(from: data, width: 240)
            }.value
            image = picture.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        }
    }
}
