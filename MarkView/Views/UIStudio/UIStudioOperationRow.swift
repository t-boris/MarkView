import SwiftUI

/// One request with what came of it: the answer or summary, the checks, the files and the actions on the change.
struct UIStudioOperationRow: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: StudioSession
    let operation: StudioOperation
    /// The form of a turn in the element panel's conversation: the whole request and answer, and checks that all passed
    /// folded into one line.
    let compact: Bool
    let openFile: (URL) -> Void
    var showEvidence: () -> Void
    @State private var showingPatch = false


    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            requestLine
            if !operation.selection.isEmpty {
                Text(operation.selection).uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim).lineLimit(1)
            }
            StudioAttachmentThumbnails(root: session.root, paths: operation.attachedImages)
            Text(kindLine)
                .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            if let change = operation.context { contextDetails(change) }
            answerText
            conflictNotice
            checkResults
            changedFiles
            pullRequestLine
            changeActions
        }
    }

    private var requestLine: some View {
        HStack(spacing: 6) {
            Image(systemName: kindIcon).uiFont(size: 10)
                .foregroundColor(palette.blue).help(kindTitle)
            Text(operation.request).uiFont(size: 11, weight: .semibold).foregroundColor(palette.text).lineLimit(compact ? nil : 4)
                .fixedSize(horizontal: false, vertical: compact)
            Spacer()
            Text(operation.status.rawValue).uiFont(size: 9, weight: .semibold).foregroundColor(statusColor)
                .padding(.horizontal, 4).padding(.vertical, 1)
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(statusColor.opacity(0.6)))
        }
    }

    private var kindLine: String {
        kindTitle + (operation.kind == .edit && operation.scope != .unknown
                     ? " · Scope: \(operation.scope.title)" + (operation.scopeNote.isEmpty ? "" : " — \(operation.scopeNote)") : "")
    }

    @ViewBuilder private var answerText: some View {
        let text = operation.answer.isEmpty ? operation.summary : operation.answer
        if !text.isEmpty {
            Text(text).uiFont(size: 11).foregroundColor(palette.text)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }

    @ViewBuilder private var conflictNotice: some View {
        if let conflict = operation.conflict {
            Text(conflict).uiFont(size: 10).foregroundColor(palette.red).fixedSize(horizontal: false, vertical: true)
            if session.undoConflicts[operation.id] != nil {
                Button("Write the conflict markers into the files") { session.resolveUndoConflictInEditor(operation.id) }
                    .controlSize(.small)
                    .help("Writes both versions with <<<<<<< markers into the files and opens them, so you resolve the overlap yourself")
            }
        }
    }

    @ViewBuilder private var checkResults: some View {
        if compact, !operation.checks.isEmpty, operation.checks.allSatisfy(\.passed) {
            passedChecks
        } else if !operation.checks.isEmpty {
            ForEach(operation.checks, id: \.name) { check in checkLine(check) }
        }
    }

    private var passedChecks: some View {
        HStack(alignment: .top, spacing: 4) {
            Image(systemName: operation.status == .undone ? "clock" : "checkmark.circle.fill")
                .foregroundColor(operation.status == .undone ? palette.textDim : palette.green).uiFont(size: 10)
            Text(operation.status == .undone ? "\(operation.checks.count) checks passed before Undo (not the current screen)"
                 : operation.checks.count == 1 ? operation.checks[0].name : "\(operation.checks.count) checks passed")
                .uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(1)
        }
        .help(operation.checks.map(\.name).joined(separator: "\n"))
    }

    private func checkLine(_ check: StudioCheck) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Image(systemName: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundColor(check.passed ? palette.green : palette.red).uiFont(size: 10)
            Text(check.name + (check.detail.isEmpty ? "" : ": " + check.detail)).uiFont(size: 10)
                .foregroundColor(palette.textDim).lineLimit(3)
        }
    }

    @ViewBuilder private var changedFiles: some View {
        if !operation.files.isEmpty {
            ForEach(operation.files, id: \.path) { file in fileLink(file) }
        }
    }

    private func fileLink(_ file: StudioFileChange) -> some View {
        Button { openFile(session.root.appendingPathComponent(file.path)) } label: {
            Label(file.path, systemImage: file.before == nil ? "doc.badge.plus" : "doc.text").uiFont(size: 10)
        }
        .buttonStyle(.plain).foregroundColor(palette.blue)
    }

    /// Where the change stands in the pull request that collects the session's changes (DEC-018).
    @ViewBuilder private var pullRequestLine: some View {
        if let handoff = operation.handoff {
            if let commit = handoff.commit {
                Text("Commit \(commit)" + (handoff.number.map { " in pull request #\($0)" } ?? handoff.branch.map { " on \($0)" } ?? ""))
                    .uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim).lineLimit(1).textSelection(.enabled)
            }
            if let problem = handoff.problem {
                Text(problem).uiFont(size: 10).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var changeActions: some View {
        if operation.kind != .question { actionRow }
    }

    private var actionRow: some View {
        HStack(spacing: 6) {
            if operation.status == .applied {
                Button("Keep") { session.keep(operation.id) }.help("Keep the change; it can still be undone later")
            }
            if canUndo {
                Button("Undo") { session.undo(operation.id) }
                    .help(operation.kind == .context
                          ? "Return to the scenario this one was made from; the new scenario stays saved in the Scenario menu"
                          : "Remove this change only; later independent changes stay, overlapping ones are shown as a conflict")
            }
            if !operation.patch.isEmpty { patchButton }
            compareButton
        }
        .controlSize(.small).disabled(session.busy != nil)
    }

    private var patchButton: some View {
        Button("Diff") { showingPatch.toggle() }
            .popover(isPresented: $showingPatch, arrowEdge: .leading) { patchText }
    }

    private var patchText: some View {
        ScrollView([.vertical, .horizontal]) {
            Text(operation.patch).uiFont(size: 10, design: .monospaced).textSelection(.enabled).padding(10)
        }
        .frame(width: 620, height: 420)
    }

    @ViewBuilder private var compareButton: some View {
        if let before = operation.beforeCapture, let after = operation.afterCapture {
            Button("Compare") {
                session.compare(before, after, enlarge: true)
                showEvidence()
            }
            .help("Before and after at the size of the whole tab: side by side, as a difference, or one at a time")
        }
    }

    private var kindIcon: String {
        switch operation.kind {
        case .question: return "questionmark.bubble"
        case .edit: return "wand.and.stars"
        case .context: return "square.stack.3d.up"
        }
    }

    /// Which kind the assistant chose for the request (DEC-010).
    private var kindTitle: String {
        switch operation.kind {
        case .question: return "Answer"
        case .edit: return "Code change"
        case .context: return "Context change"
        }
    }

    private var canUndo: Bool {
        switch operation.kind {
        case .question: return false
        case .edit: return [.applied, .kept, .conflict].contains(operation.status) && !operation.files.isEmpty
        case .context: return [.applied, .kept, .failed].contains(operation.status) && operation.context?.scenarioId.isEmpty == false
        }
    }

    /// The scenario a context change made and what it changed, with what could not be done (REQ-013).
    @ViewBuilder private func contextDetails(_ change: StudioContextChange) -> some View {
        if !change.scenarioId.isEmpty {
            Text("New scenario \u{201C}\(change.scenarioName)\u{201D}, made from \u{201C}\(change.previousScenarioName)\u{201D}; the source code is not changed")
                .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(change.lines, id: \.self) { line in
            Text(line).uiFont(size: 10).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(change.unsupported, id: \.self) { note in
            Text("Not done: " + note).uiFont(size: 10).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var statusColor: Color {
        switch operation.status {
        case .applied, .kept, .answered: return palette.green
        case .undone: return palette.textDim
        case .conflict, .failed: return palette.red
        case .clarification: return palette.yellow
        }
    }
}
