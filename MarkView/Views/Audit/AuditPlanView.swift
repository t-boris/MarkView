import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The plan made from the chosen problems (Project Audit, REQ-015): ordered steps, each done when a check no longer
/// finds its problems. The plan is copied or saved as features; the audit itself starts no assistant.
struct AuditPlanView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    let openFile: (String, Int?) -> Void
    let seeProblems: () -> Void
    @State private var expanded: Set<String> = []

    var body: some View {
        let steps = host.plan.steps
        AuditPanel(title: title(of: steps)) {
            if steps.isEmpty {
                emptyPlan
            } else {
                planHeader
                if let notice = host.planNotice { Text(notice).uiFont(size: 11).foregroundColor(palette.textDim) }
                ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                    Divider().background(palette.border)
                    row(index + 1, step)
                }
            }
        }
    }

    private func title(of steps: [AuditPlanStep]) -> String {
        steps.isEmpty ? "Plan" : "Plan · \(steps.count) \(steps.count == 1 ? "step" : "steps") · \(steps.filter { host.open($0) == 0 }.count) done"
    }

    @ViewBuilder
    private var emptyPlan: some View {
        Text("Nothing is planned yet").uiFont(size: 14, weight: .semibold).foregroundColor(palette.textBright)
        Text("Select problems in the Problems list, or press Add to plan on an entry of the feed. The problems of one kind in one file "
             + "become one step; safety comes first, then architecture, then the files that change most.")
            .uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
        Button("Choose problems") { seeProblems() }.controlSize(.small)
    }

    private var planHeader: some View {
        HStack(spacing: 8) {
            Text("A step is done when a check no longer finds its problems. The audit starts no assistant: copy the plan for one, "
                 + "or save the steps as features.")
                .uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Copy plan") { host.copyPlan() }.controlSize(.small)
            Button("Save as features") { host.savePlanAsFeatures() }.controlSize(.small).keyboardShortcut(.defaultAction)
        }
    }

    private func row(_ number: Int, _ step: AuditPlanStep) -> some View {
        let open = host.open(step)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 10) {
                stepMark(number, done: open == 0)
                stepSummary(step, open: open)
                Spacer(minLength: 8)
                stepControls(step)
            }
            stepPlaces(step)
        }
        .padding(.vertical, 8)
    }

    /// The step's number, or a check mark once nothing of it is left.
    private func stepMark(_ number: Int, done: Bool) -> some View {
        ZStack {
            Circle().fill(done ? palette.green.opacity(0.25) : palette.bgInput)
            if done {
                Image(systemName: "checkmark").uiFont(size: 10, weight: .bold).foregroundColor(palette.green)
            } else {
                Text("\(number)").uiFont(size: 11, weight: .semibold).foregroundColor(palette.textBright)
            }
        }
        .frame(width: 22, height: 22)
    }

    private func stepSummary(_ step: AuditPlanStep, open: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(step.title).uiFont(size: 13, weight: .semibold).foregroundColor(open == 0 ? palette.textDim : palette.textBright)
                .strikethrough(open == 0)
            HStack(spacing: 5) {
                AuditTag(text: step.group.title, color: palette.color(of: step.group))
                if !step.path.isEmpty {
                    fileLink(step.path)
                }
                Text(open == 0 ? "done" : "\(open) of \(step.problemKeys.count) still open").uiFont(size: 11)
                    .foregroundColor(open == 0 ? palette.green : palette.textDim)
            }
        }
    }

    private func fileLink(_ path: String) -> some View {
        Button { openFile(path, nil) } label: {
            Text(path).uiFont(size: 11, design: .monospaced).foregroundColor(palette.accent).lineLimit(1).truncationMode(.middle)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func stepControls(_ step: AuditPlanStep) -> some View {
        Text("effort \(step.effort)").uiFont(size: 11).foregroundColor(palette.textDim)
        if step.record != nil { Button("Open feature") { host.openRecord(of: step) }.controlSize(.small) }
        Button(expanded.contains(step.id) ? "Hide" : "Places") {
            if expanded.contains(step.id) { expanded.remove(step.id) } else { expanded.insert(step.id) }
        }
        .controlSize(.small)
        Button("Remove") { host.removeFromPlan([step.id]) }.controlSize(.small)
    }

    @ViewBuilder
    private func stepPlaces(_ step: AuditPlanStep) -> some View {
        if expanded.contains(step.id) {
            ForEach(step.lines, id: \.self) { line in
                Text(line).uiFont(size: 11.5, design: .monospaced).foregroundColor(palette.text).textSelection(.enabled)
                    .padding(.leading, 32).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
