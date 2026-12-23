import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The Layers section of the Audit tab (Project Audit, REQ-004): the proposal while the project declares no layers, and
/// after that the violations of the dependency rule, the cycles, the unassigned files and what the check did not cover.
struct AuditLayersView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    let run: AuditRun
    /// The files of the chosen modules, or nil for the whole project.
    let paths: Set<String>?
    let openFile: (String, Int?) -> Void
    /// A violation became a finding with this key.
    let made: (String) -> Void
    @State private var proposalHidden = false
    @State private var showUnassigned = false

    var body: some View {
        if let problem = run.rulesProblem {
            box {
                Text("The layers file cannot be used").uiFont(size: 13, weight: .semibold).foregroundColor(palette.textBright)
                Text(problem).uiFont(size: 12).foregroundColor(palette.orange)
                Text("Nothing is checked until the file is valid. Correct it and run the audit again.").uiFont(size: 12).foregroundColor(palette.text)
                Button("Edit layers…") { host.editRules() }.controlSize(.small)
            }
        } else if let check = run.layers {
            checked(check)
        } else if let proposal = run.proposal {
            if proposalHidden {
                Text("The dependency rule is not checked: no layers are declared for this project.").uiFont(size: 12).foregroundColor(palette.text)
                Button("Show the proposal") { proposalHidden = false }.controlSize(.small).padding(.top, 6)
            } else {
                proposed(proposal)
            }
        } else {
            Text("This run is from before the dependency rule was checked. Run the audit again.").uiFont(size: 12).foregroundColor(palette.text)
        }
    }

    // MARK: Proposal

    private func proposed(_ proposal: AuditRules) -> some View {
        box {
            Text("No layers are declared for this project").uiFont(size: 13, weight: .semibold).foregroundColor(palette.textBright)
            Text("The dependency rule needs to know which folders are inner and which are outer. This is a proposal from the folder "
                 + "structure and the imports; nothing is checked until you accept or edit it. Inner layers come first: a layer must "
                 + "not depend on a layer below it, and a pure layer must not use UI, storage, network or process frameworks. "
                 + "A file belongs to the layer of the longest path that matches it.")
                .uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            Text(proposal.text()).uiFont(size: 11, design: .monospaced).foregroundColor(palette.text).textSelection(.enabled)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(palette.bgInput).cornerRadius(4)
            let unassigned = run.proposalUnassigned ?? 0
            Text("Saved as \(AuditRules.fileName) in the project folder. \(unassigned.formatted()) \(unassigned == 1 ? "file matches" : "files match") no layer.")
                .uiFont(size: 11).foregroundColor(palette.textDim)
            HStack(spacing: 8) {
                Button("Accept and check") { host.acceptProposal() }.controlSize(.small).keyboardShortcut(.defaultAction)
                Button("Edit the file…") { host.editRules() }.controlSize(.small)
                Button("Not now") { proposalHidden = true }.controlSize(.small)
            }
            .disabled(host.isBusy)
        }
    }

    private func box<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .padding(14).frame(maxWidth: 860, alignment: .leading)
            .background(palette.bgSidebar)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
            .cornerRadius(6)
    }

    // MARK: Checked

    @ViewBuilder
    private func checked(_ check: AuditLayerCheck) -> some View {
        let violations = paths.map { check.violations(in: $0) } ?? check.violations
        let unassigned = paths.map { scope in check.unassigned.filter(scope.contains) } ?? check.unassigned
        HStack(spacing: 10) {
            card("Violations", violations.count.formatted(), violations.isEmpty ? "the rule holds" : pairLine(violations))
            card("Cycles between layers", check.cycles.count.formatted(),
                 check.cycles.isEmpty ? "none" : check.cycles.prefix(2).map { $0.joined(separator: " ↔ ") }.joined(separator: ", "))
            card("Unassigned files", unassigned.count.formatted(), "match no layer")
            card("Not covered", check.notCovered.isEmpty ? "–" : check.notCovered.count.formatted(),
                 check.notCovered.isEmpty ? "every language is checked" : check.notCovered.joined(separator: ", "))
        }
        HStack(spacing: 8) {
            Button("Edit layers…") { host.editRules() }.controlSize(.small).disabled(host.isBusy)
            Text("Layers, inner first: " + check.layers.joined(separator: " → ")).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1)
            Spacer()
        }
        .padding(.top, 10).padding(.bottom, 8)
        if violations.isEmpty {
            Text(paths == nil ? "No file breaks the dependency rule." : "No violation starts or ends in the chosen modules.")
                .uiFont(size: 12).foregroundColor(palette.text)
        } else {
            AuditTable(columns: [.text("File"), .number("Line"), .text("Layers"), .text("Rule"), .text("What")],
                       rows: violations.prefix(500).map { violation in
                AuditTable.Row(id: violation.key, cells: [violation.path, "\(violation.line)", violation.layers, violation.ruleTitle, violation.what])
            }, monospacedFirst: true, mark: { key in
                guard let violation = violations.first(where: { $0.key == key }) else { return }
                made(host.makeFinding(violation: violation))
            }, open: { key in
                guard let violation = violations.first(where: { $0.key == key }) else { return }
                openFile(violation.path, violation.line)
            })
            if violations.count > 500 { note("The first 500 of \(violations.count.formatted()) are shown.") }
        }
        if !unassigned.isEmpty {
            Button { showUnassigned.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: showUnassigned ? "chevron.down" : "chevron.right").uiFont(size: 9)
                    Text("\(unassigned.count.formatted()) unassigned \(unassigned.count == 1 ? "file" : "files")").uiFont(size: 12)
                }
                .foregroundColor(palette.text).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.top, 14)
            if showUnassigned {
                AuditTable(columns: [.text("File")], rows: unassigned.prefix(500).map { AuditTable.Row(id: $0, cells: [$0]) },
                           monospacedFirst: true, open: { openFile($0, nil) })
            }
        }
        note("Swift, Java, Kotlin and C# files are tied by the types they name (a type declared in one file of the project); JavaScript, "
             + "TypeScript, Python and C-family files by the files they import. Test files are not checked."
             + (check.notCovered.isEmpty ? "" : " Not covered, their imports are not resolved: \(check.notCovered.joined(separator: ", "))."))
    }

    private func pairLine(_ violations: [AuditViolation]) -> String {
        let pairs = Dictionary(grouping: violations, by: \.layers).map { ($0.key, $0.value.count) }.sorted { ($1.1, $0.0) < ($0.1, $1.0) }
        return pairs.prefix(2).map { "\($0.0): \($0.1)" }.joined(separator: " · ") + (pairs.count > 2 ? " · …" : "")
    }

    private func note(_ text: String) -> some View {
        Text(text).uiFont(size: 11).foregroundColor(palette.textDim).padding(.top, 10).fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ title: String, _ value: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).uiFont(size: 11).foregroundColor(palette.textDim)
            Text(value).uiFont(size: 22, weight: .semibold).foregroundColor(palette.textBright).monospacedDigit()
            Text(detail).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
        .background(palette.bgSidebar)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
        .cornerRadius(6)
    }
}
