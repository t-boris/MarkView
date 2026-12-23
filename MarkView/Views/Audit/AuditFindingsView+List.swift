import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The list of findings: the actions for the ticked ones, one row per finding and what an open row shows.
extension AuditFindingsView {
    // MARK: The findings

    @ViewBuilder
    var findingsList: some View {
        let findings = host.findings.ordered
        if findings.isEmpty {
            if host.findings.date != nil, host.pass == nil {
                Text("The last pass found nothing in the files it read.").uiFont(size: 12).foregroundColor(palette.textDim)
            }
        } else {
            actions(findings)
            VStack(spacing: 0) {
                ForEach(findings) { finding in row(finding) }
            }
        }
    }

    /// The actions for the ticked findings.
    private func actions(_ findings: [AuditFinding]) -> some View {
        let chosen = selected.intersection(findings.map(\.key))
        return HStack(spacing: 8) {
            Toggle(isOn: Binding(get: { !chosen.isEmpty && chosen.count == findings.count },
                                 set: { selected = $0 ? Set(findings.map(\.key)) : [] })) {
                Text(chosen.isEmpty ? count(findings.count, "finding") : "\(chosen.count) selected")
                    .uiFont(size: 12).foregroundColor(palette.textDim)
            }
            .toggleStyle(.checkbox)
            if !chosen.isEmpty {
                decisionButtons(chosen)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private func decisionButtons(_ keys: Set<String>) -> some View {
        SmallButton(title: "Keep in report", icon: "doc.text") { host.keep(keys) }
        SmallButton(title: "Record as bug", icon: "ladybug") { host.record(keys, as: .bug) }
        SmallButton(title: "Record as feature", icon: "sparkles") { host.record(keys, as: .feature) }
        SmallButton(title: "Fix with assistant", icon: "wrench.and.screwdriver", prominent: true) { host.fix(keys) }
    }

    private func row(_ finding: AuditFinding) -> some View {
        let open = expanded.contains(finding.key)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Toggle("", isOn: selectionBinding(finding.key))
                    .toggleStyle(.checkbox).labelsHidden()
                    .accessibilityLabel("Select \(finding.label)")
                Button {
                    flipExpanded(finding.key)
                } label: {
                    summary(finding, open: open)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            if open { detail(finding) }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(palette.border.opacity(0.5)).frame(height: 1) }
    }

    private func selectionBinding(_ key: String) -> Binding<Bool> {
        Binding(get: { selected.contains(key) }, set: { isOn in
            if isOn { selected.insert(key) } else { selected.remove(key) }
        })
    }

    private func flipExpanded(_ key: String) {
        if expanded.contains(key) { expanded.remove(key) } else { expanded.insert(key) }
    }

    /// The one line a finding is listed with.
    private func summary(_ finding: AuditFinding, open: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: open ? "chevron.down" : "chevron.right").uiFont(size: 9).foregroundColor(palette.textDim).frame(width: 10)
            Text(finding.label).uiFont(size: 11, design: .monospaced).foregroundColor(palette.textDim)
            badge(finding.severity.rawValue, color: severityColor(finding.severity))
            Text(finding.title).uiFont(size: 12).foregroundColor(finding.gone ? palette.textDim : palette.textBright)
                .strikethrough(finding.gone).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 8)
            if finding.gone { badge("gone", color: palette.textDim) }
            if finding.preExisting == true { badge("was there", color: palette.textDim) }
            verdictBadge(finding)
            Text(decisionText(finding.decision)).uiFont(size: 11)
                .foregroundColor(finding.decision == .undecided ? palette.textDim : palette.text).frame(minWidth: 96, alignment: .trailing)
        }
        .contentShape(Rectangle())
    }

    private func detail(_ finding: AuditFinding) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(finding.principle.title) · effort \(finding.effort.rawValue)").uiFont(size: 11).foregroundColor(palette.textDim)
            verdictNote(finding)
            if finding.preExisting == true {
                Text("This problem was there before the change.").uiFont(size: 11).foregroundColor(palette.textDim)
            }
            if finding.gone {
                Text(finding.measured ? "The last run no longer measures this item over a threshold."
                     : "The last pass read this file and did not find this again.")
                    .uiFont(size: 11).foregroundColor(palette.textDim)
            }
            part("Evidence") { evidenceLinks(finding) }
            part("Recommendation") { paragraph(finding.recommendation) }
            part("Done when") { paragraph(finding.acceptance) }
            HStack(spacing: 8) {
                decisionActions(finding)
            }
            .padding(.top, 2)
        }
        .padding(.leading, 46).padding(.trailing, 8).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// How far the finding can be trusted: measured, or what the second call said about it.
    @ViewBuilder
    private func verdictNote(_ finding: AuditFinding) -> some View {
        if finding.measured {
            Text("Made from a measured item; no assistant wrote or checked it.").uiFont(size: 11).foregroundColor(palette.textDim)
        } else if !finding.verdictReason.isEmpty {
            Text((finding.verdict == .confirmed ? "Confirmed: " : finding.verdict == .notConfirmed ? "Not confirmed: " : "Not checked: ") + finding.verdictReason)
                .uiFont(size: 12).foregroundColor(finding.verdict == .notConfirmed ? palette.orange : palette.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func evidenceLinks(_ finding: AuditFinding) -> some View {
        ForEach(Array(finding.evidence.enumerated()), id: \.offset) { _, evidence in
            Button { openFile(evidence.path, evidence.startLine) } label: {
                Text(evidence.text).uiFont(size: 12, design: .monospaced).foregroundColor(palette.blue)
            }
            .buttonStyle(.plain)
        }
    }

    /// What can still be done with the finding, which depends on what was decided.
    @ViewBuilder
    private func decisionActions(_ finding: AuditFinding) -> some View {
        switch finding.decision {
        case .recorded(_, let id, _):
            SmallButton(title: "Open \(id)", icon: "arrow.up.forward.square") { host.openRecord(of: finding) }
            SmallButton(title: "Fix with assistant", icon: "wrench.and.screwdriver") { host.fix([finding.key]) }
        case .kept:
            SmallButton(title: "Undo keep", icon: "arrow.uturn.backward") { host.keep([finding.key], kept: false) }
            decisionButtons([finding.key])
        case .undecided, .sent:
            decisionButtons([finding.key])
        }
    }

    private func part<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased()).uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
            content()
        }
    }

    private func paragraph(_ text: String) -> some View {
        Text(text).uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text).uiFont(size: 10, weight: .semibold).foregroundColor(color)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(color.opacity(0.6), lineWidth: 1))
    }

    @ViewBuilder
    private func verdictBadge(_ finding: AuditFinding) -> some View {
        if finding.measured {
            badge("measured", color: palette.blue)
        } else {
            switch finding.verdict {
            case .confirmed: badge("confirmed", color: palette.green)
            case .notConfirmed: badge("not confirmed", color: palette.orange)
            case .notChecked: badge("not checked", color: palette.textDim)
            }
        }
    }

    private func severityColor(_ severity: AuditSeverity) -> Color {
        switch severity {
        case .critical, .high: return palette.red
        case .medium: return palette.yellow
        case .low: return palette.textDim
        }
    }

    private func decisionText(_ decision: AuditDecision) -> String {
        switch decision {
        case .undecided: return "Undecided"
        case .kept: return "Kept in report"
        case .recorded(_, let id, _): return "Recorded: \(id)"
        case .sent(let assistant): return "Sent to \(assistant)"
        }
    }
}
