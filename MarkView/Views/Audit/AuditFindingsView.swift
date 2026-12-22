import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The Findings section of the Audit tab (Project Audit, REQ-005 and REQ-006): the semantic pass the person starts after seeing
/// what it will read, and the list of findings with the decision for each: keep, record, or send to an assistant to fix.
struct AuditFindingsView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    /// Opens a project-relative path at a 1-based line.
    let openFile: (String, Int?) -> Void
    /// The finding the person just made from a measured item, shown open.
    @Binding var expanded: Set<String>
    @State private var selected: Set<String> = []
    @State private var planning = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let pass = host.pass {
                running(pass)
            } else if planning || host.findings.date == nil {
                plan
            } else {
                lastPass
            }
            if let problem = host.findingsProblem {
                Text(problem).uiFont(size: 12).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
            }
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
    }

    // MARK: The pass

    @ViewBuilder
    private var plan: some View {
        box {
            Text("Semantic pass").uiFont(size: 13, weight: .semibold).foregroundColor(palette.textBright)
            if let plan = host.passPlan, !plan.slices.isEmpty {
                HStack(spacing: 6) {
                    Text(host.mode == .change ? "Read up to" : "Read the top").uiFont(size: 12).foregroundColor(palette.text)
                    Stepper(value: $host.fileLimit, in: 5...100, step: 5) {
                        Text("\(host.fileLimit)").uiFont(size: 12, weight: .semibold).foregroundColor(palette.textBright).monospacedDigit()
                    }
                    .fixedSize()
                    Text(host.mode == .change ? "changed files, the most complex first"
                         : "hotspots of \(host.scope.isEmpty ? "the project" : "the chosen modules")").uiFont(size: 12).foregroundColor(palette.text)
                }
                Text("\(plan.assistant) will read \(count(plan.files, "file")) in \(count(plan.slices.count, "slice")) and return findings; "
                     + "a second call per slice checks every finding against the cited lines.")
                    .uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
                Text("Up to \(plan.slices.count * 2) assistant calls. The assistant reads the project folder and changes nothing."
                     + (host.mode == .change ? " The change is read again first; a problem that was there before it is marked." : ""))
                    .uiFont(size: 11).foregroundColor(palette.textDim)
                HStack(spacing: 8) {
                    Button("Start semantic pass") {
                        planning = false
                        host.startPass()
                    }
                    .controlSize(.small).disabled(host.stage != nil)
                    if host.findings.date != nil {
                        Button("Not now") { planning = false }.controlSize(.small)
                    }
                }
                .padding(.top, 2)
            } else {
                Text("There is no measured file to read in this scope.").uiFont(size: 12).foregroundColor(palette.textDim)
            }
        }
    }

    private func running(_ pass: AuditHost.Pass) -> some View {
        box {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(pass.cancelling ? "Stopping: waiting for the slices being read"
                     : "Reading: \(pass.finished) of \(count(pass.slices.count, "slice")) done")
                    .uiFont(size: 13, weight: .semibold).foregroundColor(palette.textBright)
                Spacer()
                Button("Cancel") { host.cancelPass() }.controlSize(.small).disabled(pass.cancelling)
            }
            Text("\(pass.assistant). Findings of the slices that finished are kept if you cancel.").uiFont(size: 11).foregroundColor(palette.textDim)
            slices(pass.slices)
        }
    }

    @ViewBuilder
    private var lastPass: some View {
        let file = host.findings
        let read = file.slices.filter { $0.state == .read }.count
        let failed = file.slices.filter { $0.state == .failed }
        let notRead = file.slices.filter { $0.state == .notRead }.count
        box {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Last pass: \(file.date?.formatted(date: .abbreviated, time: .shortened) ?? "") · \(file.assistant)")
                        .uiFont(size: 12, weight: .semibold).foregroundColor(palette.textBright)
                    Text(([count(read, "slice") + " read"]
                          + (failed.isEmpty ? [] : ["\(failed.count) failed"])
                          + (notRead == 0 ? [] : ["\(notRead) not read"])
                          + (file.dropped == 0 ? [] : ["\(count(file.dropped, "finding")) dropped: the cited file or lines do not exist"]))
                        .joined(separator: " · "))
                        .uiFont(size: 11).foregroundColor(palette.textDim)
                }
                Spacer()
                Button("Semantic pass…") { planning = true }.controlSize(.small)
            }
            ForEach(failed) { slice in
                Text("Slice \(slice.id) (\(slice.files.count == 1 ? slice.files[0] : "\(slice.folder.isEmpty ? "project root" : slice.folder), \(slice.files.count) files")) failed: \(slice.problem)")
                    .uiFont(size: 11).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func slices(_ slices: [AuditSlice]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(slices) { slice in
                HStack(spacing: 6) {
                    Image(systemName: slice.state == .read ? "checkmark.circle.fill" : slice.state == .failed ? "exclamationmark.triangle.fill" : "circle")
                        .uiFont(size: 10)
                        .foregroundColor(slice.state == .read ? palette.green : slice.state == .failed ? palette.orange : palette.textDim)
                    Text("\(slice.folder.isEmpty ? "(project root)" : slice.folder) · \(count(slice.files.count, "file"))")
                        .uiFont(size: 11, design: .monospaced).foregroundColor(palette.text)
                    if !slice.problem.isEmpty {
                        Text(slice.problem).uiFont(size: 11).foregroundColor(palette.orange).lineLimit(1)
                    }
                }
            }
        }
    }

    private func box<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6, content: content)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.bgSidebar)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
            .cornerRadius(6)
    }

    private func count(_ number: Int, _ noun: String) -> String { "\(number.formatted()) \(noun)\(number == 1 ? "" : "s")" }

    // MARK: The findings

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
                Toggle("", isOn: Binding(get: { selected.contains(finding.key) }, set: { isOn in
                    if isOn { selected.insert(finding.key) } else { selected.remove(finding.key) }
                }))
                .toggleStyle(.checkbox).labelsHidden()
                .accessibilityLabel("Select \(finding.label)")
                Button {
                    if open { expanded.remove(finding.key) } else { expanded.insert(finding.key) }
                } label: {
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
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            if open { detail(finding) }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(palette.border.opacity(0.5)).frame(height: 1) }
    }

    private func detail(_ finding: AuditFinding) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(finding.principle.title) · effort \(finding.effort.rawValue)").uiFont(size: 11).foregroundColor(palette.textDim)
            if finding.measured {
                Text("Made from a measured item; no assistant wrote or checked it.").uiFont(size: 11).foregroundColor(palette.textDim)
            } else if !finding.verdictReason.isEmpty {
                Text((finding.verdict == .confirmed ? "Confirmed: " : finding.verdict == .notConfirmed ? "Not confirmed: " : "Not checked: ") + finding.verdictReason)
                    .uiFont(size: 12).foregroundColor(finding.verdict == .notConfirmed ? palette.orange : palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if finding.preExisting == true {
                Text("This problem was there before the change.").uiFont(size: 11).foregroundColor(palette.textDim)
            }
            if finding.gone {
                Text(finding.measured ? "The last run no longer measures this item over a threshold."
                     : "The last pass read this file and did not find this again.")
                    .uiFont(size: 11).foregroundColor(palette.textDim)
            }
            part("Evidence") {
                ForEach(Array(finding.evidence.enumerated()), id: \.offset) { _, evidence in
                    Button { openFile(evidence.path, evidence.startLine) } label: {
                        Text(evidence.text).uiFont(size: 12, design: .monospaced).foregroundColor(palette.blue)
                    }
                    .buttonStyle(.plain)
                }
            }
            part("Recommendation") { paragraph(finding.recommendation) }
            part("Done when") { paragraph(finding.acceptance) }
            HStack(spacing: 8) {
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
            .padding(.top, 2)
        }
        .padding(.leading, 46).padding(.trailing, 8).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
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
