import SwiftUI

/// What ties the prototype to the code: the sync status in the header and its panel, and the hand-off sheet.
extension PrototypeStudioView {
    // MARK: Sync status (REQ-014)

    private func stateColor(_ state: PrototypeBaseline.State) -> Color {
        switch state {
        case .inSync: return palette.green
        case .codeChanged: return palette.orange
        case .prototypeEdited: return palette.blue
        case .bothChanged: return Color.red
        case .unknown: return palette.textDim
        }
    }

    private func stateSymbol(_ state: PrototypeBaseline.State) -> String {
        switch state {
        case .inSync: return "checkmark.circle"
        case .codeChanged: return "arrow.triangle.2.circlepath"
        case .prototypeEdited: return "pencil.circle"
        case .bothChanged: return "exclamationmark.triangle"
        case .unknown: return "questionmark.circle"
        }
    }

    /// The state as a word with a symbol, never a color alone.
    func stateBadge(_ unit: PrototypeBaseline.UnitStatus) -> some View {
        Label(unit.state.title, systemImage: stateSymbol(unit.state))
            .uiFont(size: 9, weight: .semibold).foregroundColor(stateColor(unit.state))
            .help(unit.state.meaning + (unit.changedSources.isEmpty && unit.editedFiles.isEmpty ? "" : "\n" + unit.summary))
    }

    var syncStatusButton: some View {
        let status = session.syncStatus
        let attention = (status?.counts[.codeChanged] ?? 0) + (status?.counts[.bothChanged] ?? 0)
        let label: String = {
            guard let status else { return session.checkingSync ? "Checking code…" : "Code match" }
            if !status.hasBaseline { return "No baseline" }
            if attention > 0 { return "\(attention) changed in code" }
            if (status.counts[.prototypeEdited] ?? 0) > 0 { return "Prototype edited" }
            return status.codeUnchanged ? "Matches the code" : "Check the code"
        }()
        return Button { showingSyncStatus.toggle() } label: {
            Label(label, systemImage: attention > 0 ? "arrow.triangle.2.circlepath" : "checkmark.circle")
        }
        .controlSize(.small).fixedSize()
        .popover(isPresented: $showingSyncStatus, arrowEdge: .bottom) { syncPanel }
        .help("Which screens and components of this prototype still match the code they were built from")
    }

    /// The units by state, with the files behind each state, and a button to check again (REQ-014).
    private var syncPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if let status = session.syncStatus {
                    syncReport(status)
                } else {
                    Text(session.checkingSync ? "Comparing the code with the last sync…" : "Not checked yet.").uiFont(size: 11).foregroundColor(palette.textDim)
                }
                checkAgainRow
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .frame(width: 440)
        .frame(maxHeight: 460)
    }

    private var checkAgainRow: some View {
        HStack {
            Button { session.startSyncStatusCheck() } label: { Label("Check again", systemImage: "arrow.clockwise") }
                .controlSize(.small).disabled(session.checkingSync)
            Spacer()
        }
    }

    @ViewBuilder
    private func syncReport(_ status: PrototypeBaseline.Status) -> some View {
        Text(status.summary).uiFont(size: 11, weight: .semibold).foregroundColor(palette.text)
            .fixedSize(horizontal: false, vertical: true)
        if status.hasBaseline {
            Text("Last synced at v\(status.baselineVersion ?? 0). Checked just now, on this computer, without an assistant run.")
                .uiFont(size: 10).foregroundColor(palette.textDim)
        }
        ForEach(PrototypeBaseline.State.allCases, id: \.self) { state in
            stateSection(state, of: status)
        }
        if !status.unclaimed.isEmpty {
            Text("Changed files no unit lists (the prototype may depend on them): " + PrototypeBaseline.list(status.unclaimed, limit: 6))
                .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
        if !status.added.isEmpty {
            Text("New files since the last sync: " + PrototypeBaseline.list(status.added, limit: 6))
                .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func stateSection(_ state: PrototypeBaseline.State, of status: PrototypeBaseline.Status) -> some View {
        let units = status.units.filter { $0.state == state }
        if !units.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Label("\(state.title) (\(units.count))", systemImage: stateSymbol(state))
                    .uiFont(size: 11, weight: .semibold).foregroundColor(stateColor(state))
                Text(state.meaning).uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                ForEach(units, id: \.unit.id) { unit in
                    unitStateRow(unit, state: state, hasBaseline: status.hasBaseline)
                }
            }
        }
    }

    private func unitStateRow(_ unit: PrototypeBaseline.UnitStatus, state: PrototypeBaseline.State, hasBaseline: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(unit.unit.name + (unit.unit.kind == .component ? " · component" : unit.unit.kind == .foundation ? " · shell" : ""))
                .uiFont(size: 11).foregroundColor(palette.text)
            if !unit.changedSources.isEmpty {
                Text("code: " + unit.changedSources.joined(separator: ", ")).uiFont(size: 10, design: .monospaced)
                    .foregroundColor(palette.textDim).lineLimit(3)
            }
            if !unit.editedFiles.isEmpty {
                Text("prototype: " + unit.editedFiles.joined(separator: ", ")).uiFont(size: 10, design: .monospaced)
                    .foregroundColor(palette.textDim).lineLimit(3)
            }
            if state == .unknown && hasBaseline {
                Text(unit.unit.sources.isEmpty ? "No source file is known for this unit." : "Some sources the plan named were not found.")
                    .uiFont(size: 10).foregroundColor(palette.textDim)
            }
        }
        .padding(.leading, 8)
    }

    // MARK: Hand-off sheet (REQ-012, REQ-016)

    /// What the changes since the last sync are, as a feature to create or a brief for an agent. Studio writes nothing to the project
    /// until the person creates the feature; the agent works under the repository's own rules.
    var handoffSheet: some View {
        Group {
            if let handoff = session.handoff {
                if let run = session.handoffRun {
                    PrototypeHandoffDraftView(run: run, terminals: terminals, onClose: closeHandoff)
                } else {
                    emptyHandoff(hasBaseline: handoff.changes.hasBaseline, baselineVersion: handoff.changes.baselineVersion)
                }
            }
        }
    }

    private func closeHandoff() {
        session.handoff = nil
    }

    private func emptyHandoff(hasBaseline: Bool, baselineVersion: Int?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Hand off to code").uiFont(size: 15, weight: .semibold).foregroundColor(palette.text)
            if !hasBaseline {
                Text(PrototypeBaseline.Status(baselineVersion: nil, units: [], unclaimed: [], added: []).summary)
                    .uiFont(size: 11).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Nothing to hand off: the prototype's files are as they were at the last sync (v\(baselineVersion ?? 0)).")
                    .uiFont(size: 11).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            }
            HStack { Spacer(); Button("Close") { session.handoff = nil }.keyboardShortcut(.defaultAction) }
        }
        .padding(16)
        .frame(width: 520)
    }
}
