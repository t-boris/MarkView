import SwiftUI

/// The supervisor deciding in the owner's place on the run screen (cockpit-runs-to-the-end-the-supervisor-decides): the stop it decides
/// now, its latest decision with the conversation behind it, and what waits for the owner.

/// A step stopped for the owner, and the supervisor decides it now: the run is not waiting for them.
struct CockpitSupervisorDecidingCard: View {
    @ObservedObject var session: CockpitSession
    let run: CockpitRun
    @Environment(\.palette) private var palette

    var body: some View {
        let handoff = run.effectivePauseHandoff
        let step = handoff.stepNumber.map { "Step \($0) \u{2014} \(handoff.stepTitle)" } ?? handoff.stepTitle
        let needed = CockpitText.firstLine(run.failedStepNeededInput ?? handoff.neededAction)
        HStack(alignment: .top, spacing: 10) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(step) waits for a decision: the supervisor decides").uiFont(size: 12, weight: .semibold)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Text((needed.isEmpty ? "" : "The step reported: \u{201C}\(needed)\u{201D}. ")
                     + "The supervisor reads the run and the project and decides in your place, inside the controls you approved. "
                     + "Real personal data, money and outside logins stay yours.")
                    .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            Spacer(minLength: 8)
            Button("Decide it myself") { session.decideMyself(run) }.buttonStyle(.bordered).controlSize(.small)
                .help("Stops the supervisor's decision: the run waits for you on this step.")
        }.cockpitCard(outline: palette.accent)
    }
}

/// The supervisor's latest decision in the owner's place, and the conversation behind it; while the run runs, the conversation the
/// owner may open at any time (REQ-004).
struct CockpitSupervisorDecidedCard: View {
    @ObservedObject var session: CockpitSession
    let run: CockpitRun
    /// This window runs the run now.
    let live: Bool
    let phase: CockpitRunPhase
    @Environment(\.palette) private var palette
    @State private var showsConversation = false

    private var latest: CockpitConversation.Message? { run.conversation?.messages.last { $0.decidedForOwner == true } }
    /// The conversation opens here while this window runs the run, and on a run that ended; a run interrupted or paused at its limits
    /// goes on by the owner's own action, not by accepting a change here.
    private var talks: Bool { (live && phase == .running) || !run.isUnfinished }

    var body: some View {
        // A pause that waits for the owner shows the conversation on its own card.
        if phase != .deciding, !CockpitConversation.isOffered(for: run), latest != nil || (live && phase == .running) {
            VStack(alignment: .leading, spacing: 8) {
                if let latest { decision(latest) } else { talkHeader }
                if showsConversation {
                    CockpitSupervisorConversationView(session: session, run: run,
                                                      canContinue: !session.startingExecution && !session.revisingExecution)
                }
            }.cockpitCard(outline: latest == nil ? palette.border : palette.accent)
        }
    }

    private var talkHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "bubble.left.and.bubble.right").foregroundColor(palette.blue)
            Text("The supervisor watches the run").uiFont(size: 12, weight: .semibold)
            Text("Ask it something, or change the steps after the running one; the run keeps going.")
                .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            toggle(open: "Talk to the supervisor")
        }
    }

    private func decision(_ message: CockpitConversation.Message) -> some View {
        let index = message.stepID.flatMap { id in run.plan.steps.firstIndex { $0.id == id } }
        let step = index.map { "step \($0 + 1) \u{2014} \(run.plan.steps[$0].title)" } ?? "a step it parked"
        // Its place among the decisions on its step; the one after the last allowed parks the step.
        let place = (run.conversation?.messages ?? []).prefix { $0.id != message.id }
            .filter { $0.decidedForOwner == true && $0.stepID == message.stepID }.count + 1
        let bound = place <= CockpitAutopilot.decisionsPerStep
            ? " Decision \(place) of \(CockpitAutopilot.decisionsPerStep) for this step."
            : " The step stopped again after \(CockpitAutopilot.decisionsPerStep) decisions, so it had to be parked."
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: "scalemass.fill").foregroundColor(palette.accent)
            VStack(alignment: .leading, spacing: 6) {
                Text("The supervisor decided for \(step) \u{00B7} \(message.at.formatted(date: .omitted, time: .shortened))")
                    .uiFont(size: 12, weight: .semibold).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                CockpitMarkdownView(text: message.text, fontSize: 12).textSelection(.enabled)
                Text(outcome(message) + bound)
                    .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                decisionActions
            }
            Spacer(minLength: 0)
        }
    }

    private var decisionActions: some View {
        HStack(spacing: 8) {
            if talks { toggle(open: "Show the conversation") }
            if run.isUnfinished, !phase.isFinished {
                Button("Open remaining plan") { session.openPlanForRun(run) }.buttonStyle(.bordered).controlSize(.small)
            }
        }
    }

    private func toggle(open: String) -> some View {
        Button(showsConversation ? "Hide the conversation" : open) { showsConversation.toggle() }.buttonStyle(.bordered).controlSize(.small)
    }

    /// What MarkView did with the decision.
    private func outcome(_ message: CockpitConversation.Message) -> String {
        guard let proposal = message.proposal else { return "The step was retried with these decisions." }
        if proposal.withdrawn == true { return "Its change was withdrawn: the step before it failed first." }
        guard proposal.outcome == .accepted else { return proposal.refusal.map { "Its change could not be applied: \($0)" } ?? "Its change was not applied." }
        let rows = proposal.rows
        let parts = [(CockpitConversation.Proposal.Row.Change.removed, "removed"), (.changed, "changed"), (.added, "added")].compactMap { change, word -> String? in
            let count = rows.filter { $0.change == change }.count
            return count == 0 ? nil : "\(count) \(word)"
        }
        return "Remaining plan changed" + (parts.isEmpty ? "." : ": " + parts.joined(separator: ", ") + ".")
    }
}

/// What the supervisor may not decide, parked for the owner: the run goes on without it (REQ-002, REQ-006).
struct CockpitWaitingForOwnerCard: View {
    @ObservedObject var session: CockpitSession
    let run: CockpitRun
    let waiting: [CockpitConversation.Waiting]
    let phase: CockpitRunPhase
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "hand.raised.fill").foregroundColor(palette.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text("Waiting for you (\(waiting.count))").uiFont(size: 12, weight: .semibold)
                Text("The supervisor may not decide these. The run goes on without them; each one names what you do.")
                    .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                ForEach(waiting) { item in
                    waitingRow(item)
                }
                openAsPlan
            }
            Spacer(minLength: 0)
        }.cockpitCard(outline: palette.orange)
    }

    private func waitingRow(_ item: CockpitConversation.Waiting) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(item.title).uiFont(size: 12, weight: .semibold).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                CockpitChip(text: item.kind.label, icon: icon(item.kind), tint: palette.orange)
            }
            Text(item.need).uiFont(size: 11).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .padding(.vertical, 4)
        .overlay(alignment: .top) { Rectangle().fill(palette.text.opacity(0.05)).frame(height: 1) }
    }

    /// Offered once the run no longer goes on and a plan can be made of what is parked.
    @ViewBuilder
    private var openAsPlan: some View {
        if phase.isFinished || !run.isUnfinished, CockpitAutopilot.waitingPlan(for: run) != nil {
            Button("Open the waiting steps as a new plan") { session.openWaitingAsPlan(run) }
                .buttonStyle(.bordered).controlSize(.small)
                .help("A new plan of the parked steps, to run once you have done what they need.")
        }
    }

    private func icon(_ kind: CockpitConversation.Waiting.Kind) -> String {
        switch kind {
        case .money: return "creditcard"
        case .realData: return "person.text.rectangle"
        case .outsideLogin: return "lock.shield"
        case .other: return "person.fill.questionmark"
        }
    }
}
