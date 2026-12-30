import SwiftUI

/// Where a run stands, in words the person acts on.
enum CockpitRunPhase: Equatable {
    case running, needsYou, paused, interrupted, stopped, finished
    /// Finished, but some steps failed and the run went on past them (BUG-130): not a success.
    case finishedWithFailures
    /// Finished with nothing failed, and what the supervisor left to the owner waits for them (BUG-196).
    case finishedWaiting
    /// Stopped on a step, and the supervisor decides it in the owner's place now (`CockpitAutopilot`): the run is not waiting for them.
    case deciding

    /// `coordinator` is the live runtime's status when this run is the one running now; `deciding`, whether its supervisor decides
    /// its stop now.
    init(run: CockpitRun, coordinator: String?, deciding: Bool = false) {
        if deciding, run.status == .paused || coordinator == "paused" { self = .deciding; return }
        switch coordinator ?? run.status.rawValue {
        case "running": self = .running
        case "finished": self = Self.afterFinish(run)
        case "stopped": self = Self.hasInterruptedStep(run) ? .interrupted : .stopped
        case "interrupted": self = .interrupted
        case "paused": self = Self.whilePaused(run)
        default: self = .paused
        }
    }

    private static func hasInterruptedStep(_ run: CockpitRun) -> Bool {
        run.steps.contains { $0.status == .interrupted }
    }

    /// A finished run is a success only when nothing is left unresolved.
    private static func afterFinish(_ run: CockpitRun) -> CockpitRunPhase {
        let verdict = run.completionVerdict
        let hasFailure = !verdict.unresolvedFailures.isEmpty || !verdict.unmetCriteria.isEmpty || !verdict.incompleteDelivery.isEmpty
        // What a step left to the owner was to meet stays unmet until they do it: that is no failure of the run (as its notice says).
        let waits = !(run.conversation?.waiting ?? []).isEmpty
        if waits, verdict.unresolvedFailures.isEmpty { return .finishedWaiting }
        return hasFailure ? .finishedWithFailures : .finished
    }

    private static func whilePaused(_ run: CockpitRun) -> CockpitRunPhase {
        if run.currentMembers.contains(where: { run.steps[$0].status == .failed }) { return .needsYou }
        return hasInterruptedStep(run) ? .interrupted : .paused
    }

    var title: String {
        switch self {
        case .running: return "Running"
        case .needsYou: return "Needs you"
        case .paused: return "Paused"
        case .interrupted: return "Interrupted"
        case .stopped: return "Stopped"
        case .finished: return "Finished"
        case .finishedWithFailures: return "Finished with failures"
        case .finishedWaiting: return "Finished \u{00B7} waits for you"
        case .deciding: return "Supervisor deciding"
        }
    }

    var icon: String {
        switch self {
        case .running: return "play.circle.fill"
        case .needsYou: return "exclamationmark.circle.fill"
        case .paused: return "pause.circle.fill"
        case .interrupted: return "bolt.circle.fill"
        case .stopped: return "stop.circle.fill"
        case .finished: return "checkmark.circle.fill"
        case .finishedWithFailures: return "exclamationmark.triangle.fill"
        case .finishedWaiting: return "person.fill.checkmark"
        case .deciding: return "scalemass.fill"
        }
    }

    func tint(_ palette: AppPalette) -> Color {
        switch self {
        case .running, .deciding, .finishedWaiting: return palette.accent
        case .needsYou: return palette.red
        case .paused, .interrupted, .finishedWithFailures: return palette.orange
        case .stopped: return palette.textDim
        case .finished: return palette.green
        }
    }

    /// A run that waits for the person comes before one that is only history.
    var needsAttention: Bool { self == .needsYou || self == .paused || self == .interrupted }
    var isFinished: Bool { self == .finished || self == .finishedWithFailures || self == .finishedWaiting }
    /// The run goes on: a step runs, or the supervisor decides how it goes on.
    var isGoing: Bool { self == .running || self == .deciding }
}

/// The left column of the Cockpit: a new plan, and the runs of this project.
struct CockpitRunList: View {
    @ObservedObject var session: CockpitSession
    @Environment(\.palette) private var palette

    private var live: CockpitRun? { session.execution?.record }

    /// The live run, then runs that wait for the person, then the rest; newest first inside each group.
    private var entries: [CockpitRun] {
        let saved = session.savedRuns.filter { $0.id != live?.id }
        let waiting = saved.filter { CockpitRunPhase(run: $0, coordinator: nil).needsAttention }
        let rest = saved.filter { !CockpitRunPhase(run: $0, coordinator: nil).needsAttention }
        return (live.map { [$0] } ?? []) + waiting + rest
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            newPlanButton
            Divider()
            ScrollView {
                runColumn
            }
        }
        .background(palette.bgSidebar)
    }

    private var newPlanButton: some View {
        Button { session.leaveDraft() } label: {
            Label("New plan", systemImage: "plus").uiFont(size: 12, weight: .semibold).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain).padding(10).background(session.screen == .plan && session.draft == nil ? palette.bgActive : Color.clear)
    }

    private var runColumn: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if !session.drafts.isEmpty { drafts }
            if entries.isEmpty { Text("Runs appear here after you approve a plan.").uiFont(size: 11).foregroundColor(palette.textDim).padding(10) }
            ForEach(entries, id: \.id) { run in row(run) }
            if !session.savedQAResults.isEmpty { evidence }
        }
    }

    /// One draft per feature prepared from Build (REQ-001): opening one keeps the others and their runs.
    private var drafts: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("FEATURES").uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim).padding(.horizontal, 10).padding(.top, 8)
            ForEach(session.drafts.sorted { $0.updated > $1.updated }) { draft in
                draftButton(draft)
            }
            Divider()
        }
    }

    private func draftButton(_ draft: CockpitDraft) -> some View {
        let selected = session.screen == .plan && session.draft?.slug == draft.slug
        return Button { session.openDraft(draft.slug) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(draft.feature.title).uiFont(size: 12, weight: .medium).lineLimit(2).multilineTextAlignment(.leading)
                Text(draftState(draft)).uiFont(size: 10).foregroundColor(draft.preparation == .blocked ? palette.red : palette.textDim).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(10).contentShape(Rectangle())
            .background(selected ? palette.bgActive : Color.clear)
        }.buttonStyle(.plain)
    }

    private func draftState(_ draft: CockpitDraft) -> String {
        if let id = draft.runID, let run = (session.execution?.record.map { [$0] } ?? []).first(where: { $0.id == id }) ?? session.savedRuns.first(where: { $0.id == id }) {
            return "Run: " + CockpitRunPhase(run: run, coordinator: session.execution?.runID == id ? session.execution?.state?.status : nil,
                                             deciding: (session.decidingRuns[id] != nil)).title
        }
        switch draft.preparation {
        case .preparing: return "Preparing the plan…"
        case .blocked: return "Blocked: " + CockpitText.firstLine(draft.blocker ?? "")
        case .ready: return draft.approved != nil ? "Approved — ready to start" : "Ready to review"
        }
    }

    private func isSelected(_ run: CockpitRun) -> Bool {
        switch session.screen {
        case .plan: return false
        case .live: return run.id == live?.id
        case .saved(let id): return run.id == id
        }
    }

    private func row(_ run: CockpitRun) -> some View {
        let isLive = run.id == live?.id
        let phase = CockpitRunPhase(run: run, coordinator: isLive ? session.execution?.state?.status : nil, deciding: (session.decidingRuns[run.id] != nil))
        return Button { session.screen = isLive ? .live : .saved(run.id) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: phase.icon).foregroundColor(phase.tint(palette)).font(.system(size: 12))
                    Text(phase.title).uiFont(size: 11, weight: .semibold).foregroundColor(phase.tint(palette))
                }
                Text(run.plan.displayTitle).uiFont(size: 12, weight: .medium).lineLimit(2).multilineTextAlignment(.leading)
                Text(detail(run, phase: phase)).uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(10).contentShape(Rectangle())
            .background(isSelected(run) ? palette.bgActive : Color.clear)
        }.buttonStyle(.plain)
    }

    private func detail(_ run: CockpitRun, phase: CockpitRunPhase) -> String {
        let total = run.steps.count
        // A group's members are all where the run stands (REQ-004).
        let members = run.currentMembers
        let position = run.currentIndex.map { index in
            members.count > 1 ? "Steps \(members.lowerBound + 1)–\(members.upperBound) of \(total), together" : "Step \(index + 1) of \(total)"
        } ?? (phase.isFinished ? "\(total) of \(total) steps" : "\(total) steps")
        guard let began = run.began else { return position }
        let end = phase.isGoing ? Date() : (run.lastKnownActivity ?? began)
        return position + " · " + CockpitFormat.duration(end.timeIntervalSince(began))
    }

    private var evidence: some View {
        DisclosureGroup("QA evidence (\(session.savedQAResults.count))") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(session.savedQAResults) { item in
                    evidenceRow(item)
                }
            }.padding(.top, 4)
        }.uiFont(size: 11).padding(10)
    }

    private func evidenceRow(_ item: CockpitLinkedResult) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(item.result.outcome) · \(item.result.plan.displayTitle)").uiFont(size: 10).lineLimit(2)
            if item.detailsDeleted { Text("Details deleted").uiFont(size: 10).foregroundColor(palette.orange) }
            else if let scenario = item.result.scenarioID, let id = item.result.qaRunID {
                Button("Open QA result") { session.openQAResult(scenarioID: scenario, runID: id) }.buttonStyle(.borderless).uiFont(size: 10)
            }
        }
    }
}
