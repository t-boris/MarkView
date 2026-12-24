import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The plan made from the chosen problems (Project Audit, REQ-015): batches, one a kind of problem, each done when a check
/// no longer finds its problems. A batch is looked through here and then fixed: handed to an assistant of the window, or
/// saved as one feature.
struct AuditPlanView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    let openFile: (String, Int?) -> Void
    let seeProblems: () -> Void
    @State private var expanded: Set<String> = []
    @State private var page = 0
    /// At most this many places of a batch are listed; the rest are counted.
    private static let placesShown = 60

    var body: some View {
        // The progress of every batch, worked out once a redraw.
        let planned = host.planSteps
        let open = Dictionary(planned.map { ($0.id, host.open($0)) }, uniquingKeysWith: { first, _ in first })
        let unfinished = planned.filter { (open[$0.id] ?? 0) > 0 }
        // What is left to do comes first; the batches that are done follow in the plan's order.
        let steps = unfinished + planned.filter { (open[$0.id] ?? 0) == 0 }
        AuditPanel(title: title(steps: steps.count, done: steps.count - unfinished.count)) {
            if steps.isEmpty {
                emptyPlan
            } else {
                planHeader(unfinished: unfinished, places: unfinished.reduce(0) { $0 + (open[$1.id] ?? 0) }, finished: steps.count - unfinished.count)
                if let notice = host.planNotice { Text(notice).uiFont(size: 11).foregroundColor(palette.textDim) }
                let first = min(max(0, page), AuditPager.lastPage(of: steps.count)) * AuditPager.size
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(AuditPager.rows(of: steps, page: page).enumerated()), id: \.element.id) { index, step in
                        Divider().background(palette.border)
                        row(first + index + 1, step, open: open[step.id] ?? 0)
                    }
                }
                AuditPager(count: steps.count, page: $page)
            }
        }
    }

    private func title(steps: Int, done: Int) -> String {
        steps == 0 ? "Plan" : "Plan · \(steps) \(steps == 1 ? "batch" : "batches") · \(done) done"
    }

    @ViewBuilder
    private var emptyPlan: some View {
        Text("Nothing is planned yet").uiFont(size: 14, weight: .semibold).foregroundColor(palette.textBright)
        Text("Select problems in the Problems list and press Fix…, or press it on any other screen. The problems of one kind become one "
             + "batch, fixed together and verified once; safety comes first, then architecture.")
            .uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
        Button("Choose problems") { seeProblems() }.controlSize(.small)
    }

    private func planHeader(unfinished: [AuditPlanStep], places: Int, finished: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("A batch is one kind of problem. It is fixed as a whole and built and tested once, not place by place, and it is done when "
                 + "a check no longer finds its problems. Look through the places, then start the fix.")
                .uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(unfinished.isEmpty ? "Everything is fixed" : "Fix all: \(unfinished.count) \(unfinished.count == 1 ? "batch" : "batches"), \(places.formatted()) places") {
                    host.fixPlan()
                }
                .controlSize(.small).keyboardShortcut(.defaultAction).disabled(unfinished.isEmpty)
                .help("Hands the open batches to an assistant of this window as one request")
                Button("Fix as features") { host.savePlanAsFeatures() }.controlSize(.small).disabled(unfinished.isEmpty)
                    .help("One feature a batch, \(unfinished.count) in all, to carry out through the project's workflow")
                Button("Copy plan") { host.copyPlan() }.controlSize(.small).disabled(unfinished.isEmpty)
                Spacer(minLength: 8)
                if finished > 0 { Button("Remove the \(finished) done") { host.removeFinishedFromPlan() }.controlSize(.small) }
            }
        }
    }

    private func row(_ number: Int, _ step: AuditPlanStep, open: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 10) {
                stepMark(number, done: open == 0)
                stepSummary(step, open: open)
                Spacer(minLength: 8)
                stepControls(step, open: open)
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
                Text(open == 0 ? "done" : "\(open) of \(step.problemKeys.count) still open").uiFont(size: 11)
                    .foregroundColor(open == 0 ? palette.green : palette.textDim)
                if open > 0, let sent = step.sent {
                    Text("being fixed by \(sent)").uiFont(size: 11).foregroundColor(palette.accent)
                }
            }
            if let why = step.rule.flatMap(AuditRule.init(rawValue:))?.why {
                Text(why).uiFont(size: 11.5).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func stepControls(_ step: AuditPlanStep, open: Int) -> some View {
        if step.record != nil { Button("Open feature") { host.openRecord(of: step) }.controlSize(.small) }
        Button(expanded.contains(step.id) ? "Hide" : "Places") {
            if expanded.contains(step.id) { expanded.remove(step.id) } else { expanded.insert(step.id) }
        }
        .controlSize(.small)
        Button(step.sent == nil ? "Fix" : "Fix again") { host.fixPlan([step.id]) }.controlSize(.small).disabled(open == 0)
            .help("Hands this batch to an assistant of this window")
        Button("Remove") { host.removeFromPlan([step.id]) }.controlSize(.small)
    }

    /// The places of an opened batch that are still open, with a link to each file.
    @ViewBuilder
    private func stepPlaces(_ step: AuditPlanStep) -> some View {
        if expanded.contains(step.id) {
            let places = zip(step.problemKeys, step.lines).filter { host.openKeys.contains($0.0) }
            ForEach(Array(places.prefix(Self.placesShown)), id: \.0) { key, line in
                Button { openPlace(key) } label: {
                    Text(line).uiFont(size: 11.5, design: .monospaced).foregroundColor(palette.text)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(.plain).padding(.leading, 32).help("Open the file")
            }
            if places.count > Self.placesShown {
                Text("and \((places.count - Self.placesShown).formatted()) more places of the same kind").uiFont(size: 11)
                    .foregroundColor(palette.textDim).padding(.leading, 32)
            }
            if places.isEmpty {
                Text("Nothing of this batch is found any more.").uiFont(size: 11).foregroundColor(palette.textDim).padding(.leading, 32)
            }
        }
    }

    /// A problem's key is `rule|path|symbol|ordinal`: the file is opened.
    private func openPlace(_ key: String) {
        let parts = key.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count > 1, !parts[1].isEmpty else { return }
        openFile(String(parts[1]), host.problems.first { $0.key == key }.flatMap { $0.line > 0 ? $0.line : nil })
    }
}
