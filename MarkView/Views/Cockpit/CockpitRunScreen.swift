import SwiftUI

/// Screen two of the Cockpit: one run, read as a control room. Who does what right now, how far it is, what happened, what needs the person.
struct CockpitRunScreen: View {
    @ObservedObject var session: CockpitSession
    @Environment(\.palette) var palette
    /// nil: the run of this window (live); otherwise a saved run.
    let runID: UUID?
    @State var tab: Tab = .timeline
    @State var selectedStepID: String?
    /// When the usage ledger changed, what the screen shows of it is read again.
    @ObservedObject private var ledgerChanges = UsageLedgerChanges.shared
    /// What the usage ledger holds of the run beyond the figures saved in it.
    @State var ledgerFigures = CockpitLedgerFigures()

    enum Tab: String, CaseIterable, Identifiable {
        case timeline = "Timeline", steps = "Steps", questions = "Questions", findings = "Findings"
        var id: String { rawValue }
    }

    var execution: CockpitExecution? { session.execution }
    var isLive: Bool { runID == nil || execution?.runID == runID }

    private var run: CockpitRun? {
        if isLive, let record = execution?.record { return record }
        if let runID { return session.savedRuns.first { $0.id == runID } }
        return nil
    }

    var body: some View {
        if let run {
            controlRoom(run)
        } else {
            unavailable
        }
    }

    private func controlRoom(_ run: CockpitRun) -> some View {
        let question = CockpitLedgerQuestion(run: run, project: AssistantUsage.project(session.root), version: ledgerChanges.version)
        // The clock runs between publishes of the run's state, so the screen refreshes on its own.
        return TimelineView(.periodic(from: .now, by: 15)) { context in
            ScrollView {
                sections(run, now: context.date)
            }
        }
        .task(id: question) { ledgerFigures = await question.read() }
    }

    private func sections(_ run: CockpitRun, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            header(run, now: now)
            attention(run, now: now)
            cockpit(run, now: now)
            if run.plan.feature != nil { CockpitDeliveryCard(run: run) }
            if let substitutions = run.substitutions, !substitutions.isEmpty {
                delegatedSubstitutionsCard(substitutions)
            }
            tabs(run)
        }.padding(20).frame(maxWidth: 1000, alignment: .leading).frame(maxWidth: .infinity)
    }

    private var unavailable: some View {
        VStack(spacing: 8) {
            if session.startingExecution { ProgressView("Starting local runtime…"); Button("Cancel startup") { session.cancelExecutionStartup() } }
            else { Text("This run is no longer available.").foregroundColor(palette.textDim) }
            if let error = session.error ?? execution?.error { Text(error).foregroundColor(palette.red).textSelection(.enabled) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Derived

    func phase(_ run: CockpitRun) -> CockpitRunPhase {
        CockpitRunPhase(run: run, coordinator: isLive ? execution?.state?.status : nil, deciding: (session.decidingRuns[run.id] != nil))
    }
    func step(_ run: CockpitRun, _ stepID: String) -> (index: Int, step: CockpitStep)? {
        run.plan.steps.enumerated().first { $0.element.id.uuidString == stepID }.map { ($0.offset, $0.element) }
    }
    var activeNow: Bool { isLive && execution?.isActive == true }

    // MARK: Header

    private func header(_ run: CockpitRun, now: Date) -> some View {
        let phase = phase(run)
        let done = run.steps.filter { $0.status == .passed || $0.status == .skipped }.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Text(run.plan.displayTitle).uiFont(size: 18, weight: .semibold).fixedSize(horizontal: false, vertical: true)
                    .help("Your goal: " + CockpitText.firstLine(run.plan.goal))
                Spacer(minLength: 8)
                CockpitChip(text: phase.title, icon: phase.icon, tint: phase.tint(palette))
            }
            Text(clockLine(run, phase: phase, now: now)).uiFont(size: 12).foregroundColor(palette.textDim)
            ProgressView(value: Double(done), total: Double(max(1, run.steps.count))).tint(phase.tint(palette))
            Text(usageLine(run)).uiFont(size: 11).foregroundColor(palette.textDim)
        }
    }

    private func clockLine(_ run: CockpitRun, phase: CockpitRunPhase, now: Date) -> String {
        guard let began = run.began else { return "\(position(run)) of \(run.steps.count)" }
        let end = phase.isGoing ? now : (run.lastKnownActivity ?? began)
        let state = phase.isGoing ? "running for" : "ran for"
        return "\(position(run)) of \(run.steps.count) · started \(CockpitFormat.moment(began, now: now)) · \(state) \(CockpitFormat.duration(end.timeIntervalSince(began)))"
    }

    /// Where the run stands: its step, or the steps of the group that runs now (REQ-004).
    private func position(_ run: CockpitRun) -> String {
        let members = run.currentMembers
        if members.count > 1 { return "Steps \(members.lowerBound + 1)–\(members.upperBound)" }
        return "Step \((run.currentIndex ?? max(0, run.steps.count - 1)) + 1)"
    }

    private func usageLine(_ run: CockpitRun) -> String {
        let seconds = isLive ? (execution?.usedSeconds ?? run.activeSeconds ?? 0) : (run.activeSeconds ?? 0)
        let cycles = isLive ? (execution?.usedFixCycles ?? run.fixCyclesUsed ?? 0) : (run.fixCyclesUsed ?? 0)
        var parts = ["Agents worked \(CockpitFormat.duration(seconds))" + (run.plan.controls.timeLimitMinutes.map { " of \(CockpitFormat.duration(Double($0) * 60))" } ?? "")]
        parts.append("Fix cycles \(cycles)" + (run.plan.controls.fixCycleLimit.map { " of \($0)" } ?? ""))
        let decided = CockpitAutopilot.decisions(in: run.conversation)
        if decided > 0 { parts.append("Supervisor decided \(decided) \(decided == 1 ? "time" : "times")") }
        return parts.joined(separator: " · ")
    }

    // MARK: Cockpit

    /// The instrument panel, the route, who is flying the step, the switches and the radio to the supervisor (DEC-028, REQ-009).
    private func cockpit(_ run: CockpitRun, now: Date) -> some View {
        let phase = phase(run)
        let cuts = (isLive ? execution?.liveCuts : nil) ?? run.switches ?? CockpitLiveSwitches()
        let ahead = CockpitReadings.LiveValues(usedSeconds: isLive ? execution?.usedSeconds : nil,
                                               usedFixCycles: isLive ? execution?.usedFixCycles : nil, cuts: cuts,
                                               activity: isLive ? execution?.lastSignal : nil,
                                               stepActivity: isLive ? execution?.stepActivity ?? [:] : [:])
        let readings = CockpitReadings(run: run, live: activeNow, now: now, ahead: ahead)
        let notes = isLive ? (execution?.liveNotes ?? run.notes ?? []) : (run.notes ?? [])
        let signal = isLive ? (execution?.lastSignal ?? run.lastSignal) : run.lastSignal
        return VStack(alignment: .leading, spacing: 12) {
            CockpitSectionTitle(title: "Cockpit", detail: "Real readings and live telemetry of this run. Hover a dial to see what it measures.")
            CockpitInstrumentPanel(readings: readings, live: activeNow)
            CockpitTelemetryPanel(run: run, live: activeNow, now: now, ledger: ledgerFigures)
            CockpitFlightPath(run: run, tint: phase.tint(palette), selectedStepID: $selectedStepID)
            CockpitFlightStrip(run: run, now: now, lastSignal: signal, activeNow: activeNow) { session.showAgentTerminal() }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                CockpitLeverPanel(session: session, run: run, live: activeNow, cuts: cuts,
                                  coordinatorLine: coordinatorText(run, status: execution?.state?.status), canPause: execution?.state?.status == "running")
                CockpitRadioPanel(session: session, run: run, live: activeNow, cuts: cuts, notes: notes)
            }
        }
    }

    private func coordinatorText(_ run: CockpitRun, status: String?) -> String {
        switch status ?? (isLive ? nil : run.status.rawValue) {
        case "running": return "Advancing through the plan. It starts the next step only after the previous one passed and was saved."
        case "paused": return "Waiting for you. It starts no step until the run is continued."
        case "interrupted": return "A step was interrupted. It waits for you to stop the run and choose how to continue."
        case "stopped": return "The run was stopped."
        case "finished": return "Every step has run."
        default: return activeNow ? "Starting." : "Not running. The runtime stops when MarkView quits; a run continues only when you choose to."
        }
    }
}
