import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The Findings section of the Audit tab (Project Audit, REQ-005 and REQ-006): the semantic pass the person starts after seeing
/// what it will read, and the list of findings with the decision for each: keep, record, or send to an assistant to fix.
struct AuditFindingsView: View {
    @Environment(\.palette) var palette
    @ObservedObject var host: AuditHost
    /// Opens a project-relative path at a 1-based line.
    let openFile: (String, Int?) -> Void
    /// The finding the person just made from a measured item, shown open.
    @Binding var expanded: Set<String>
    @State var selected: Set<String> = []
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
            findingsList
        }
    }

    // MARK: The pass

    @ViewBuilder
    private var plan: some View {
        box {
            Text("Semantic pass").uiFont(size: 13, weight: .semibold).foregroundColor(palette.textBright)
            if let plan = host.passPlan, !plan.slices.isEmpty {
                planDetails(plan)
            } else {
                Text("There is no measured file to read in this scope.").uiFont(size: 12).foregroundColor(palette.textDim)
            }
        }
    }

    /// What the pass would read and cost, with the buttons that start it.
    @ViewBuilder
    private func planDetails(_ plan: AuditHost.PassPlan) -> some View {
        fileLimitRow
        Text("\(plan.assistant) will read \(count(plan.files, "file")) in \(count(plan.slices.count, "slice")) and return findings; "
             + "a second call per slice checks every finding against the cited lines.")
            .uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
        Text("Up to \(plan.slices.count * 2) assistant calls. The assistant reads the project folder and changes nothing."
             + (host.mode == .change ? " The change is read again first; a problem that was there before it is marked." : ""))
            .uiFont(size: 11).foregroundColor(palette.textDim)
        planButtons.padding(.top, 2)
    }

    private var fileLimitRow: some View {
        HStack(spacing: 6) {
            Text(host.mode == .change ? "Read up to" : "Read the top").uiFont(size: 12).foregroundColor(palette.text)
            Stepper(value: $host.fileLimit, in: 5...100, step: 5) {
                Text("\(host.fileLimit)").uiFont(size: 12, weight: .semibold).foregroundColor(palette.textBright).monospacedDigit()
            }
            .fixedSize()
            Text(host.mode == .change ? "changed files, the most complex first"
                 : "files that are complex and change most").uiFont(size: 12).foregroundColor(palette.text)
        }
    }

    private var planButtons: some View {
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

    /// What the last pass read, in one line: the slices read, failed and not read, and the findings dropped.
    private func passSummary(read: Int, failed: Int, notRead: Int, dropped: Int) -> String {
        var parts: [String] = ["\(count(read, "slice")) read"]
        if failed > 0 { parts.append("\(failed) failed") }
        if notRead > 0 { parts.append("\(notRead) not read") }
        if dropped > 0 { parts.append("\(count(dropped, "finding")) dropped: the cited file or lines do not exist") }
        return parts.joined(separator: " · ")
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
                    Text(passSummary(read: read, failed: failed.count, notRead: notRead, dropped: file.dropped))
                        .uiFont(size: 11).foregroundColor(palette.textDim)
                }
                Spacer()
                Button("Semantic pass…") { planning = true }.controlSize(.small)
            }
            AuditAssumptionsBox(assumptions: file.slices.flatMap { $0.assumptions ?? [] })
            ForEach(failed) { slice in
                Text("Slice \(slice.id) (\(slice.files.count == 1 ? slice.files[0] : "\(slice.folder.isEmpty ? "project root" : slice.folder), \(slice.files.count) files")) failed: \(slice.problem)")
                    .uiFont(size: 11).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func slices(_ slices: [AuditSlice]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(slices) { slice in
                sliceRow(slice)
            }
        }
    }

    private func sliceRow(_ slice: AuditSlice) -> some View {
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

    private func box<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6, content: content)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.bgSidebar)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
            .cornerRadius(6)
    }

    func count(_ number: Int, _ noun: String) -> String { "\(number.formatted()) \(noun)\(number == 1 ? "" : "s")" }
}
