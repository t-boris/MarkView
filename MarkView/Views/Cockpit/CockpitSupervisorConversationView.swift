import SwiftUI

/// The conversation with the run's supervisor (talk-to-the-supervisor-of-a-paused-cockpit), on the card of a pause that waits for the person
/// or beside a run that runs (cockpit-runs-to-the-end-the-supervisor-decides, REQ-004): the messages, the decisions the supervisor took in
/// the person's place, a proposed change to the remaining plan with Accept and Reject, what is decided and what is open, and the field.
struct CockpitSupervisorConversationView: View {
    @ObservedObject var session: CockpitSession
    let run: CockpitRun
    /// Accept may continue the run now: nothing else starts or revises, and no other run goes in this window.
    let canContinue: Bool
    @Environment(\.palette) private var palette
    @State private var text = ""
    @State private var notSent: String?
    @FocusState private var focused: Bool

    private var conversation: CockpitConversation { run.conversation ?? CockpitConversation() }
    private var answering: Bool { session.answeringRuns.contains(run.id) }
    /// The run runs: a change applies after the running step, and nothing stops.
    private var running: Bool { run.status == .running }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if conversation.messages.isEmpty {
                Text("Ask about this step, give your decisions, or ask to change the remaining plan. The supervisor answers from the run\u{2019}s "
                     + "plan, its reports and the project.")
                    .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            } else {
                thread
            }
            if !conversation.decided.isEmpty || !conversation.open.isEmpty { decisions }
            field
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.bgInput.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border))
    }

    private var header: some View {
        let controls = run.plan.controls
        let who = [controls.supervisorAgent ?? "The project\u{2019}s assistant", controls.supervisorModel].compactMap { $0 }.joined(separator: " \u{00B7} ")
        return HStack(spacing: 6) {
            Image(systemName: "bubble.left.and.bubble.right").foregroundColor(palette.blue).uiFont(size: 11)
            Text("Talk to the supervisor").uiFont(size: 11, weight: .semibold).foregroundColor(palette.blue)
            Text(who).uiFont(size: 10).foregroundColor(palette.textDim)
            Spacer(minLength: 8)
            Text(running ? "The run keeps going \u{00B7} a change applies after the running step"
                         : "Reads the run and the project \u{00B7} changes nothing until you accept").uiFont(size: 10).foregroundColor(palette.textDim)
        }
    }

    private var thread: some View {
        let messages = conversation.messages
        let lastProposal = messages.lastIndex { $0.proposal != nil }
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                if message.author == .person { personMessage(message, isLast: index == messages.count - 1) }
                else { supervisorMessage(message, actionable: index == lastProposal) }
            }
            if answering {
                Text((session.decidingRuns[run.id] != nil) ? "The supervisor is deciding in your place\u{2026}" : "Supervisor is answering\u{2026}")
                    .uiFont(size: 11).foregroundColor(palette.textDim)
            }
        }
    }

    private func personMessage(_ message: CockpitConversation.Message, isLast: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text("You").uiFont(size: 10).foregroundColor(palette.textDim)
            Text(message.text).uiFont(size: 12).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(palette.bgHover))
            if let reason = message.unanswered, !answering {
                unansweredLine(reason, isLast: isLast)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 80)
    }

    private func unansweredLine(_ reason: String, isLast: Bool) -> some View {
        HStack(spacing: 6) {
            Text("No answer: \(reason)").uiFont(size: 11).foregroundColor(palette.red).fixedSize(horizontal: false, vertical: true)
            if isLast { Button("Send again") { session.askSupervisorAgain(run) }.controlSize(.small) }
        }
    }

    private func supervisorMessage(_ message: CockpitConversation.Message, actionable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(message.decidedForOwner == true
                 ? "Supervisor \u{00B7} decided in your place \u{00B7} \(message.at.formatted(date: .omitted, time: .shortened))" : "Supervisor")
                .uiFont(size: 10, weight: message.decidedForOwner == true ? .semibold : .regular)
                .foregroundColor(message.decidedForOwner == true ? palette.accent : palette.textDim)
            CockpitMarkdownView(text: message.text, fontSize: 12).textSelection(.enabled)
            if let proposal = message.proposal { proposalView(proposal, messageID: message.id, actionable: actionable) }
        }
        .padding(.leading, 8)
        .overlay(alignment: .leading) { Rectangle().fill(message.decidedForOwner == true ? palette.accent : palette.blue).frame(width: 2) }
        .padding(.trailing, 80)
    }

    // MARK: The proposal

    private func proposalView(_ proposal: CockpitConversation.Proposal, messageID: UUID, actionable: Bool) -> some View {
        let applied = proposal.outcome == .accepted && proposal.withdrawn != true
        return VStack(alignment: .leading, spacing: 4) {
            Text(applied ? "Change to the remaining plan" : "Proposed change to the remaining plan").uiFont(size: 11, weight: .semibold).foregroundColor(palette.blue)
            if !proposal.summary.isEmpty {
                Text(proposal.summary).uiFont(size: 11).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            Text(proposal.from == 0 ? "Each step is listed." : "Steps before \(proposal.from + 1) stay as they are. Each remaining step is listed.")
                .uiFont(size: 10).foregroundColor(palette.textDim)
            ForEach(proposal.rows) { row in proposalRow(row) }
            outcome(proposal, messageID: messageID, actionable: actionable)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.blue.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.blue.opacity(0.55)))
        .padding(.top, 4)
    }

    private func proposalRow(_ row: CockpitConversation.Proposal.Row) -> some View {
        let number: String = {
            switch (row.number, row.was) {
            case (nil, let was?): return "was \(was)"
            case (let number?, nil): return row.change == .added ? "\(number) new" : "\(number)"
            case (let number?, let was?): return "\(number) \u{00B7} was \(was)"
            default: return ""
            }
        }()
        let tint: Color = {
            switch row.change {
            case .changed: return palette.blue
            case .added: return palette.green
            case .removed: return palette.red
            case .unchanged: return palette.textDim
            }
        }()
        return HStack(alignment: .top, spacing: 6) {
            Text(number).font(.system(size: 10, design: .monospaced)).foregroundColor(palette.textDim).frame(width: 78, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title).uiFont(size: 11).strikethrough(row.change == .removed).foregroundColor(row.change == .removed ? palette.red : palette.text)
                ForEach(Array(row.details.enumerated()), id: \.offset) { _, detail in
                    Text("+ " + detail).uiFont(size: 11).foregroundColor(palette.green).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            Spacer(minLength: 4)
            Text(row.change.rawValue).uiFont(size: 10).foregroundColor(tint).frame(width: 70, alignment: .trailing)
        }
        .padding(.vertical, 3)
        .overlay(alignment: .top) { Rectangle().fill(palette.text.opacity(0.05)).frame(height: 1) }
    }

    @ViewBuilder private func outcome(_ proposal: CockpitConversation.Proposal, messageID: UUID, actionable: Bool) -> some View {
        let at = proposal.decidedAt.map { $0.formatted(date: .omitted, time: .shortened) } ?? ""
        let byOwner = conversation.messages.first { $0.id == messageID }?.decidedForOwner != true
        switch proposal.outcome {
        case .accepted where proposal.withdrawn == true:
            Text("Accepted \(at), then withdrawn: the running step failed before it applied").uiFont(size: 11).foregroundColor(palette.orange)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
        case .accepted:
            Text("\u{2713} " + (byOwner ? "Accepted" : "Applied by the supervisor") + " \(at) \u{00B7} the run goes on from step \(proposal.from + 1) with the revised plan")
                .uiFont(size: 11).foregroundColor(palette.green).padding(.top, 4)
        case .rejected:
            Text("Rejected \(at) \u{00B7} the plan stays as it is").uiFont(size: 11).foregroundColor(palette.textDim).padding(.top, 4)
        case .open:
            openOutcome(proposal, messageID: messageID, actionable: actionable)
        }
    }

    @ViewBuilder private func openOutcome(_ proposal: CockpitConversation.Proposal, messageID: UUID, actionable: Bool) -> some View {
        if let refusal = proposal.refusal {
            Text("Cannot be accepted: \(refusal)").uiFont(size: 11).foregroundColor(palette.red)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
        } else if actionable {
            proposalButtons(proposal, messageID: messageID)
        } else {
            Text("A later answer replaced this proposal.").uiFont(size: 11).foregroundColor(palette.textDim).padding(.top, 4)
        }
    }

    private func proposalButtons(_ proposal: CockpitConversation.Proposal, messageID: UUID) -> some View {
        HStack(spacing: 8) {
            Button(running ? "Accept \u{00B7} applies after step \(proposal.from)" : "Accept and continue from step \(proposal.from + 1)") {
                session.acceptProposal(messageID, run: run)
            }
                .buttonStyle(.borderedProminent).disabled(!canContinue || answering)
            Button("Reject") { session.rejectProposal(messageID, run: run) }.disabled(answering)
        }
        .controlSize(.small).padding(.top, 4)
    }

    // MARK: Decisions and the field

    private var decisions: some View {
        HStack(alignment: .top, spacing: 12) {
            decisionColumn("Decided", conversation.decided, mark: "\u{2713}", tint: palette.green, empty: "Nothing decided yet")
            decisionColumn("Open", conversation.open, mark: "\u{2022}", tint: palette.orange, empty: "Nothing open")
        }
        .padding(.top, 8)
        .overlay(alignment: .top) { Rectangle().fill(palette.border).frame(height: 1) }
    }

    private func decisionColumn(_ title: String, _ items: [String], mark: String, tint: Color, empty: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased()).uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
            if items.isEmpty { Text(empty).uiFont(size: 11).foregroundColor(palette.textDim) }
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                (Text(mark + " ").foregroundColor(tint) + Text(item)).uiFont(size: 11).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var field: some View {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            DictationInput(text: $text, isFocused: { focused }, resetOn: run.id) { voice in
                messageEditor(voice)
            }
            HStack(spacing: 8) {
                Button("Send", action: send).buttonStyle(.borderedProminent).controlSize(.small)
                    .keyboardShortcut(.return, modifiers: .command).disabled(empty || answering)
                Text("\u{2318}\u{21A9} sends").uiFont(size: 10).foregroundColor(palette.textDim)
                Spacer(minLength: 8)
                Text("Say how a secret is provided, never its value.").uiFont(size: 10).foregroundColor(palette.textDim)
            }
            if let notSent {
                Text(notSent).uiFont(size: 11).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: text) { _ in notSent = nil }
    }

    private func messageEditor(_ voice: DictationParts) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text).uiFont(size: 12).focused($focused).frame(height: 54)
                    .accessibilityLabel("Message to the supervisor")
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.border))
                    .overlay(alignment: .bottomTrailing) { voice.mic(compact: true).padding(6) }
                if text.isEmpty { placeholder }
            }
            voice.status
        }
    }

    private var placeholder: some View {
        Text("Write to the supervisor: a decision, a question, or a change to the remaining plan\u{2026}")
            .uiFont(size: 11).foregroundColor(palette.textDim).padding(.horizontal, 6).padding(.vertical, 6)
            .allowsHitTesting(false)
    }

    private func send() {
        guard !answering, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let refusal = session.talkToSupervisor(text, run: run) {
            notSent = refusal
        } else {
            text = ""
        }
    }
}
