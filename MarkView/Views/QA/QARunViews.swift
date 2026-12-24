import AppKit
import SwiftUI

// End-to-End QA (feature end-to-end-qa, REQ-003, REQ-008, REQ-009): the run on screen. The players are side by side, each as its page looks
// now; beneath them is the live feed of what is being done and why (the same lines the video carries as subtitles) and of what the review
// finds, with a picture of the screen it is about; the end of every branch shows what it cost a person.

struct QALiveRunView: View {
    @Environment(\.palette) var palette
    @ObservedObject var run: QARunModel
    let onClose: () -> Void
    @State var showUncovered = false
    @State private var exportingFinding: QAFinding?
    var onRestart: (QAStartPoint) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            statusBar
            Divider()
            if let question = run.question {
                confirmation(question)
                Divider()
            }
            if run.scenario?.appKind != .api {
                players
                Divider()
            }
            feed
            if !run.results.isEmpty {
                Divider()
                results
            }
        }
        .background(palette.bg)
        .sheet(item: $exportingFinding) { finding in
            if let scenario = run.scenario, let record = run.record {
                QARegressionExportSheet(
                    origin: QARegressionOrigin(finding: finding, run: record, scenario: scenario, findingFrameURL: run.frame(of: finding)),
                    projectRoot: run.projectRoot,
                    bugFiler: run.bugFiler,
                    onExported: { relativePath in
                        run.recordRegressionExport(findingID: finding.id, relativePath: relativePath)
                    },
                    onClose: { exportingFinding = nil }
                )
            }
        }
    }

    // MARK: Status

    private var statusBar: some View {
        HStack(spacing: 8) {
            if run.isRunning {
                runningControls
            } else {
                finishedControls
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    @ViewBuilder private var runningControls: some View {
        if !run.isPaused { ProgressView().controlSize(.small) }
        Text(statusText).uiFont(size: 11.5, weight: .medium).lineLimit(1)
        Spacer()
        pauseControls
        Button(role: .destructive) { run.stop() } label: { Label("Stop", systemImage: "stop.fill") }.uiFont(size: 11)
    }

    @ViewBuilder private var pauseControls: some View {
        if run.isPaused {
            Button { run.resume() } label: { Label("Resume", systemImage: "play.fill") }
            continueMenu
        } else {
            Button { run.pause() } label: { Label(run.pauseRequested ? "Pausing…" : "Pause", systemImage: "pause.fill") }
                .disabled(run.pauseRequested)
        }
    }

    private var continueMenu: some View {
        Menu("Continue from step") {
            ForEach(run.continuationSteps) { node in Button(node.title) { run.resume(at: node.id) } }
        }.disabled(run.currentNode == nil)
    }

    @ViewBuilder private var finishedControls: some View {
        Image(systemName: "flag.checkered").foregroundColor(palette.textDim)
        Text(finishedText).uiFont(size: 11.5, weight: .medium).lineLimit(2)
        Spacer()
        restartMenu
        Button("Back to the scenario", action: onClose).uiFont(size: 11)
    }

    private var restartMenu: some View {
        Menu("Run from step") {
            ForEach(run.restartBranches) { branch in branchMenu(branch) }
        }
    }

    private func branchMenu(_ branch: QABranch) -> some View {
        Menu(run.labels[branch.id] ?? branch.id) {
            ForEach(branch.nodes, id: \.self) { id in
                Button(run.scenario?.node(id)?.title ?? id) { onRestart(QAStartPoint(branch: branch.id, node: id)) }
            }
        }
    }

    /// The branches in progress, by their number in the plan and their names; once all have ended, how many have.
    private var statusText: String {
        guard !run.running.isEmpty else {
            if run.results.isEmpty { return "Starting…" }
            return "\(run.results.count) of \(run.branchCount) branches done"
        }
        let paused = run.isPaused ? "Paused · " : ""
        var numbers: [String] = [], names: [String] = []
        for branch in run.running {
            let index = run.restartBranches.firstIndex { $0.id == branch } ?? 0
            numbers.append(String(index + 1))
            names.append(run.labels[branch] ?? branch)
        }
        let which = numbers.count == 1 ? "Branch \(numbers[0])" : "Branches \(numbers.joined(separator: ", "))"
        return paused + "\(which) of \(run.branchCount): \(names.joined(separator: " · "))"
    }

    private var finishedText: String {
        let counts = Dictionary(grouping: run.results, by: { $0.verdict.outcome }).mapValues(\.count)
        let parts = [QAOutcome.passed, .failed, .blocked, .interrupted, .uncovered].compactMap { outcome in counts[outcome].map { "\($0) \(outcome.label.lowercased())" } }
        var text = parts.isEmpty ? "The run ended" : parts.joined(separator: " · ")
        if let cost = run.costUSD { text += String(format: " · $%.2f", cost) }
        return text
    }

    private func confirmation(_ question: QAConfirmation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(question.manual ? "This is for you to do" : "This needs your yes", systemImage: "hand.raised.fill").uiFont(size: 11.5, weight: .semibold).foregroundColor(palette.orange)
            Text(question.title).uiFont(size: 11.5, weight: .medium)
            if !question.reason.isEmpty { Text(question.reason).uiFont(size: 10.5).foregroundColor(palette.textDim) }
            HStack {
                Button(question.manual ? "It is done, go on" : "Yes, do it") { run.reply(true) }.buttonStyle(.borderedProminent)
                Button("No, skip this check") { run.reply(false) }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.orange.opacity(0.12))
    }

    // MARK: Players

    private var players: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(run.players) { player in playerColumn(player) }
            }
            .padding(10)
        }
        .frame(height: 210)
    }

    private func playerColumn(_ player: QARunModel.Player) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: "person.fill").uiFont(size: 10).foregroundColor(palette.textDim)
                Text(player.name).uiFont(size: 11, weight: .semibold)
                Spacer(minLength: 0)
            }
            Button { enlarge("player:\(player.id)") } label: { playerPicture(player) }
                .buttonStyle(.plain)
                .disabled(player.picture == nil)
                .accessibilityLabel("Enlarge the page of \(player.name)")
                .help(player.picture == nil ? "" : "Click to enlarge")
            Text(player.title.isEmpty ? player.address : player.title).uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(1)
        }
        .frame(width: players2(run.players.count))
    }

    private func playerPicture(_ player: QARunModel.Player) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.35))
            if let picture = player.picture {
                Image(nsImage: picture).resizable().aspectRatio(contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 5))
            } else {
                Text("Waiting").uiFont(size: 10.5).foregroundColor(palette.textDim)
            }
        }
        .aspectRatio(1280.0 / 800.0, contentMode: .fit)
        .contentShape(Rectangle())
    }

    private func players2(_ count: Int) -> CGFloat { count <= 1 ? 320 : 260 }

    /// Opens the viewer on a picture of the run: a player's page now, or a screen from the feed.
    private func enlarge(_ start: String) {
        QAViewer.show(title: run.scenario?.title ?? "End-to-End QA", palette: palette) { QALiveViewer(run: run, start: start) }
    }

    // MARK: The feed

    private var feed: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    feedRows
                }
                // SwiftUI's lazy accessibility scroll action can trap on macOS 27. Keep visual rows lazy and expose the same
                // interactive rows through an eager accessibility representation instead.
                .accessibilityRepresentation { eagerFeed }
                .padding(10)
            }
            .onChange(of: run.feed.count) { _ in scrollToLatest(proxy) }
        }
    }

    private var eagerFeed: some View {
        VStack(alignment: .leading, spacing: 6) { feedRows }
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy) {
        if let last = run.feed.last { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(last.id, anchor: .bottom) } }
    }

    @ViewBuilder private var feedRows: some View {
        if run.feed.isEmpty { Text("Nothing has happened yet.").uiFont(size: 11).foregroundColor(palette.textDim).padding(10) }
        ForEach(run.feed) { item in row(item).id(item.id) }
    }

    private func row(_ item: QARunModel.FeedItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(clock(item.time)).uiFont(size: 10).foregroundColor(palette.textDim).monospacedDigit().frame(width: 38, alignment: .trailing)
            Image(systemName: icon(item)).uiFont(size: 10.5).foregroundColor(color(item)).frame(width: 14)
            rowText(item)
            Spacer(minLength: 0)
            if let picture = item.picture, item.kind != .preparation {
                screenshotButton(item, picture: picture)
            }
        }
    }

    private func rowText(_ item: QARunModel.FeedItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.text).textSelection(.enabled).uiFont(size: 11.5, weight: item.kind == .result || item.finding != nil ? .semibold : .regular).fixedSize(horizontal: false, vertical: true)
            if let shown = item.finding {
                findingNote(shown)
            }
        }
    }

    @ViewBuilder private func findingNote(_ shown: QAFinding) -> some View {
        let finding = run.findings.first { $0.id == shown.id } ?? shown
        Text(finding.detail).uiFont(size: 10.5).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        if !finding.proposal.isEmpty {
            Text("Better: " + finding.proposal).uiFont(size: 10.5).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
        }
        if run.phase == .finished {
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
            QAFindingTriageBar(finding: finding) { state, note in run.mark(finding.id, state, note: note) }
            if run.scenario?.appKind == .web, run.record != nil {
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

    private func screenshotButton(_ item: QARunModel.FeedItem, picture: NSImage) -> some View {
        Button { enlarge("screen:\(item.screen)") } label: {
            Image(nsImage: picture).resizable().aspectRatio(contentMode: .fit).frame(width: 96)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(palette.textDim.opacity(0.3)))
        }
        .buttonStyle(.plain)
        .disabled(item.screen == 0)
        .accessibilityLabel("Enlarge the screenshot")
        .help("Click to enlarge")
    }

    private func icon(_ item: QARunModel.FeedItem) -> String {
        if let finding = item.finding { return finding.isDefect ? "exclamationmark.bubble.fill" : "lightbulb.fill" }
        switch item.kind {
        case .preparation: return "gearshape"
        case .action: return "cursorarrow.click"
        case .observation: return "eye"
        case .result: return "flag.fill"
        }
    }

    private func color(_ item: QARunModel.FeedItem) -> Color {
        if let finding = item.finding { return finding.isDefect ? palette.red : palette.orange }
        return item.kind == .result ? palette.green : palette.textDim
    }

    private func clock(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
