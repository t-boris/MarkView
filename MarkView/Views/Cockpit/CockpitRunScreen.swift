import SwiftUI

/// Screen two of the Cockpit: one run, read as a control room. Who does what right now, how far it is, what happened, what needs the person.
struct CockpitRunScreen: View {
    @ObservedObject var session: CockpitSession
    @Environment(\.palette) private var palette
    /// nil: the run of this window (live); otherwise a saved run.
    let runID: UUID?
    @State private var tab: Tab = .timeline
    @State private var selectedStepID: String?

    enum Tab: String, CaseIterable, Identifiable {
        case timeline = "Timeline", steps = "Steps", questions = "Questions", findings = "Findings"
        var id: String { rawValue }
    }

    private var execution: CockpitExecution? { session.execution }
    private var isLive: Bool { runID == nil || execution?.runID == runID }

    private var run: CockpitRun? {
        if isLive, let record = execution?.record { return record }
        if let runID { return session.savedRuns.first { $0.id == runID } }
        return nil
    }

    var body: some View {
        if let run {
            // The clock runs between publishes of the run's state, so the screen refreshes on its own.
            TimelineView(.periodic(from: .now, by: 15)) { context in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        header(run, now: context.date)
                        attention(run, now: context.date)
                        cockpit(run, now: context.date)
                        if run.plan.feature != nil { CockpitDeliveryCard(run: run) }
                        if let substitutions = run.substitutions, !substitutions.isEmpty {
                            delegatedSubstitutionsCard(substitutions)
                        }
                        tabs(run)
                    }.padding(20).frame(maxWidth: 1000, alignment: .leading).frame(maxWidth: .infinity)
                }
            }
        } else {
            VStack(spacing: 8) {
                if session.startingExecution { ProgressView("Starting local runtime…"); Button("Cancel startup") { session.cancelExecutionStartup() } }
                else { Text("This run is no longer available.").foregroundColor(palette.textDim) }
                if let error = session.error ?? execution?.error { Text(error).foregroundColor(palette.red).textSelection(.enabled) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Derived

    private func phase(_ run: CockpitRun) -> CockpitRunPhase {
        CockpitRunPhase(run: run, coordinator: isLive ? execution?.state?.status : nil, deciding: (session.decidingRuns[run.id] != nil))
    }
    private func step(_ run: CockpitRun, _ stepID: String) -> (index: Int, step: CockpitStep)? {
        run.plan.steps.enumerated().first { $0.element.id.uuidString == stepID }.map { ($0.offset, $0.element) }
    }
    private var activeNow: Bool { isLive && execution?.isActive == true }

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

    // MARK: Attention

    @ViewBuilder private func attention(_ run: CockpitRun, now: Date) -> some View {
        let phase = phase(run)
        VStack(spacing: 8) {
            if let error = session.error ?? execution?.error { banner(icon: "xmark.octagon.fill", tint: palette.red, title: error) {} }
            if isLive, let notice = execution?.limitNotice { banner(icon: "hourglass", tint: palette.orange, title: notice) {} }
            if phase == .deciding {
                CockpitSupervisorDecidingCard(session: session, run: run)
            } else if run.plan.feature != nil {
                CockpitManagedAttention(session: session, run: run, live: activeNow, phase: phase)
            } else {
                if let blocker = session.startBlocker, !activeNow { banner(icon: "hand.raised.fill", tint: palette.orange, title: blocker) {} }
                if phase == .needsYou || phase == .interrupted || phase == .paused {
                    CockpitPauseHandoffCard(session: session, run: run, live: activeNow, phase: phase,
                                            canAct: activeNow && execution?.state?.status == "paused",
                                            liveNeededInput: isLive ? execution?.state?.neededInput : nil)
                }
            }
            if let explanation = run.continuationExplanation?.trimmingCharacters(in: .whitespacesAndNewlines), !explanation.isEmpty {
                banner(icon: "arrow.uturn.forward.circle", tint: palette.blue, title: "Continuation point", detail: explanation) {}
            }
            if activeNow, phase == .running, let quiet = run.quietSeconds(now: now, activity: execution?.lastSignal, stepActivity: execution?.stepActivity ?? [:]),
               run.isSilent(now: now, activity: execution?.lastSignal, stepActivity: execution?.stepActivity ?? [:]) {
                banner(icon: "moon.zzz.fill", tint: palette.orange, title: "No report for \(CockpitFormat.duration(quiet))",
                       detail: "The agent may be waiting for an answer or a permission in its terminal, which MarkView cannot see.") {
                    Button("Show agent terminal") { session.showAgentTerminal() }
                    Button("Stop") { session.control("stop") }
                }
            }
            if phase.isFinished { outcomeBanner(run) }
            CockpitSupervisorDecidedCard(session: session, run: run, live: activeNow, phase: phase)
            if let waiting = run.conversation?.waiting, !waiting.isEmpty {
                CockpitWaitingForOwnerCard(session: session, run: run, waiting: waiting, phase: phase)
            }
            if let pending = session.pendingPlan, isLive, execution?.isActive == true {
                let fingerprint = try? CockpitTemporalPlan(pending).fingerprint
                banner(icon: "arrow.triangle.2.circlepath", tint: palette.orange,
                       title: fingerprint == execution?.state?.pendingFingerprint ? "Approved changes will apply after the current step." : "Waiting for the coordinator to confirm the approved changes.") {}
            }
        }
    }

    private func banner<Actions: View>(icon: String, tint: Color, title: String, detail: String = "", @ViewBuilder _ actions: () -> Actions) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundColor(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).uiFont(size: 12, weight: .semibold).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if !detail.isEmpty { Text(detail).uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) { actions() }.buttonStyle(.bordered).controlSize(.small)
        }.cockpitCard(outline: tint)
    }

    @ViewBuilder private func outcomeBanner(_ run: CockpitRun) -> some View {
        let verdict = run.completionVerdict
        switch verdict.status {
        case .succeeded:
            let detail = successOutcomeNotes(verdict)
            banner(icon: "checkmark.seal.fill", tint: palette.green, title: verdict.summary, detail: detail) {}
        case .failed, .incomplete:
            let tint = verdict.status == .failed ? palette.red : palette.orange
            let icon = verdict.status == .failed ? "xmark.octagon.fill" : "exclamationmark.triangle.fill"
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon).foregroundColor(tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verdict.summary).uiFont(size: 12, weight: .semibold).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    if !verdict.remainingItems.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(verdict.remainingItems.enumerated()), id: \.offset) { _, item in
                                HStack(alignment: .top, spacing: 6) {
                                    Text("•").uiFont(size: 11).foregroundColor(tint)
                                    Text(item).uiFont(size: 11).foregroundColor(palette.textDim)
                                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                }
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }.cockpitCard(outline: tint)
        }
    }

    private func successOutcomeNotes(_ verdict: CockpitCompletionVerdict) -> String {
        var notes: [String] = []
        if !verdict.resolvedFailures.isEmpty {
            let items = verdict.resolvedFailures.map { failure -> String in
                let prefix = failure.stepNumber.map { "Step \($0) (\(failure.stepTitle))" } ?? failure.stepTitle
                let ev = failure.resolutionEvidence.map { " — \($0)" } ?? ""
                return "\(prefix)\(ev)"
            }
            notes.append("Recovered & verified failures: " + items.joined(separator: "; "))
        }
        if verdict.delegatedSubstitutionCount > 0 {
            let count = verdict.delegatedSubstitutionCount
            notes.append("\(count) delegated \(count == 1 ? "substitution" : "substitutions") applied within approved limits.")
        }
        return notes.joined(separator: "\n")
    }

    /// Audit trail of equivalent step substitutions applied automatically under explicit plan-approval delegation (REQ-002, REQ-004).
    private func delegatedSubstitutionsCard(_ substitutions: [CockpitSubstitutionRecord]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CockpitSectionTitle(
                title: "Delegated substitutions (\(substitutions.count))",
                detail: "Equivalent remaining-step substitutions applied within the approved goal, criteria, permissions, and limits."
            )
            ForEach(substitutions) { sub in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.swap").foregroundColor(palette.purple)
                        Text("Applied from step \(sub.fromStepIndex + 1)").uiFont(size: 12, weight: .semibold)
                        Spacer()
                        Text(CockpitFormat.moment(sub.at)).uiFont(size: 10).foregroundColor(palette.textDim)
                    }
                    if !sub.replacedStepTitles.isEmpty {
                        Text("Replaced: " + sub.replacedStepTitles.joined(separator: ", "))
                            .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    if !sub.newStepTitles.isEmpty {
                        Text("Replaced with: " + sub.newStepTitles.joined(separator: ", "))
                            .uiFont(size: 11).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    Text("Reason: \(sub.reason)")
                        .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Text("Evidence: \(sub.evidence)")
                        .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }.cockpitCard(padding: 10)
            }
        }.cockpitCard(outline: palette.purple)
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
            CockpitTelemetryPanel(run: run, live: activeNow, now: now)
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

    // MARK: Tabs

    private func tabs(_ run: CockpitRun) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $tab) { ForEach(Tab.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 420)
            switch tab {
            case .timeline: CockpitRunTimeline(session: session, run: run, selectedStepID: $selectedStepID)
            case .steps: stepsTab(run)
            case .questions: questionsTab(run)
            case .findings: findingsTab(run)
            }
        }
    }

    private func stepsTab(_ run: CockpitRun) -> some View {
        let telemetry = CockpitRunTelemetry.build(run: run, live: activeNow, now: Date(),
                                                  eventsByAgent: CockpitRunTelemetry.liveEventsByAgent(for: run, now: Date()))
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(run.plan.steps.enumerated()), id: \.element.id) { index, plan in
                let record = run.steps.indices.contains(index) ? run.steps[index] : nil
                let stepStats = telemetry.byStep[plan.id]
                let category = stepStats?.category ?? CockpitWorkCategory.classify(plan)
                // A member that ended before the rest of its group shows its result at once.
                let attempts = run.allResults.filter { $0.stepID == plan.id }
                let result = attempts.last
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: (record?.status ?? .waiting).icon).foregroundColor((record?.status ?? .waiting).tint(palette))
                        Text("\(index + 1). \(plan.title)").uiFont(size: 13, weight: .semibold)
                        CockpitChip(text: category.shortLabel, icon: category.icon, tint: palette.purple)
                        Spacer()
                        if let stepStats, stepStats.tokens > 0 || stepStats.requests > 0 {
                            CockpitChip(text: "\(stepStats.requests) req · \(CockpitRunTelemetry.formatTokens(stepStats.tokens))", icon: "gauge.with.dots.needle.67percent", tint: palette.cyan)
                        }
                        CockpitChip(text: "\(plan.agent) · \(plan.chosenModel ?? "default model")", icon: "cpu")
                    }
                    if let started = record?.startedAt {
                        Text("Started \(CockpitFormat.moment(started))" + (record?.endedAt.map { " · \(CockpitFormat.duration($0.timeIntervalSince(started)))" } ?? "")).uiFont(size: 11).foregroundColor(palette.textDim)
                    }
                    CockpitMarkdownView(text: plan.assignment, fontSize: 12)
                    Label(plan.completionCondition, systemImage: "checkmark.circle").uiFont(size: 11).foregroundColor(palette.textDim)
                    if let result {
                        VStack(alignment: .leading, spacing: 6) {
                            Divider()
                            HStack(spacing: 8) {
                                CockpitChip(
                                    text: result.passed ? "Passed" : "Failed",
                                    icon: result.passed ? "checkmark.circle.fill" : "xmark.circle.fill",
                                    tint: result.passed ? palette.green : palette.red
                                )
                                if let scenario = result.scenarioID, let id = result.qaRunID { qaButton(scenario, id) }
                                Spacer(minLength: 0)
                            }
                            if !result.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                CockpitMarkdownView(text: result.detail, fontSize: 12)
                            }
                        }
                        .padding(.top, 2)
                    } else if let detail = record?.detail.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty {
                        CockpitMarkdownView(
                            text: detail,
                            fontSize: 12,
                            textColor: record?.status == .interrupted ? palette.orange : palette.textDim
                        )
                    }
                    if attempts.count > 1 {
                        stepAttemptHistory(attempts)
                    }
                    if let progress = record?.progress ?? result?.progress { progressBody(progress) }
                }
                .cockpitCard(outline: selectedStepID == plan.id.uuidString ? palette.accent : nil)
            }
        }
    }

    private func stepAttemptHistory(_ attempts: [CockpitRun.StepResult]) -> some View {
        let labeled: [(label: String, detail: String, icon: String, tint: Color)] = {
            var mainAttempt = 0
            return attempts.map { entry in
                let label: String
                if let rec = entry.recoveryAttempt {
                    label = "Recovery attempt \(rec) (\(entry.passed ? "passed" : "failed"))"
                } else if entry.interrupted == true {
                    label = "Interrupted attempt"
                } else {
                    mainAttempt += 1
                    let cont = entry.continuedAfterFailure == true ? " · continued" : ""
                    label = "Attempt \(mainAttempt) (\(entry.passed ? "passed" : "failed"))\(cont)"
                }
                let icon = entry.interrupted == true ? "bolt.circle.fill" : (entry.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                let tint = entry.interrupted == true ? palette.orange : (entry.passed ? palette.green : palette.red)
                return (label: label, detail: CockpitText.firstLine(entry.detail), icon: icon, tint: tint)
            }
        }()
        return VStack(alignment: .leading, spacing: 4) {
            Divider()
            Text("Attempt & recovery history (\(attempts.count))")
                .uiFont(size: 11, weight: .semibold).foregroundColor(palette.textDim)
            ForEach(Array(labeled.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: item.icon).foregroundColor(item.tint).frame(width: 14)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.label).uiFont(size: 11, weight: .medium)
                        if !item.detail.isEmpty {
                            Text(item.detail).uiFont(size: 11).foregroundColor(palette.textDim)
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .padding(.top, 2)
    }

    private func questionsTab(_ run: CockpitRun) -> some View {
        let log = run.exchanges ?? []
        return VStack(alignment: .leading, spacing: 8) {
            if log.isEmpty {
                Text(run.plan.controls.supervisor ? "No agent has asked a question yet." : "The supervisor is off, so agents cannot ask.").uiFont(size: 12).foregroundColor(palette.textDim)
            }
            ForEach(Array(log.reversed().enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(step(run, item.stepID).map { "Step \($0.index + 1): \($0.step.title)" } ?? "Step").uiFont(size: 11, weight: .semibold).foregroundColor(palette.textDim)
                        Spacer()
                        Text(CockpitFormat.moment(item.asked)).uiFont(size: 10).foregroundColor(palette.textDim)
                    }
                    CockpitMarkdownView(text: "**Q:** " + item.question, fontSize: 12)
                    CockpitMarkdownView(
                        text: "**A:** " + item.answer,
                        fontSize: 12,
                        textColor: item.outOfScope || item.failed ? palette.orange : palette.text
                    )
                    if item.outOfScope { CockpitChip(text: "Outside the plan", tint: palette.orange) }
                    if item.failed { CockpitChip(text: "Could not be answered", tint: palette.orange) }
                }.cockpitCard(padding: 10)
            }
        }
    }

    private func findingsTab(_ run: CockpitRun) -> some View {
        let latest = run.results.last?.progress ?? run.steps.compactMap(\.progress).last
        let bugs = Array(Set(run.steps.compactMap(\.progress).flatMap(\.bugs) + run.results.compactMap(\.progress).flatMap(\.bugs))).sorted()
        return VStack(alignment: .leading, spacing: 12) {
            if run.plan.feature != nil { CockpitReviewFindingsCard(session: session, run: run, live: activeNow) }
            VStack(alignment: .leading, spacing: 6) {
                CockpitSectionTitle(title: "Success criteria", detail: "Judged against the evidence the agent reported.")
                ForEach(run.plan.successCriteria, id: \.self) { criterion in
                    let result = latest?.criteriaResults?.first { $0.criterion == criterion }
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: result.map { $0.met ? "checkmark.circle.fill" : "xmark.circle.fill" } ?? "circle").foregroundColor(result.map { $0.met ? palette.green : palette.red } ?? palette.textDim)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(criterion).uiFont(size: 12)
                            if let result { Text(result.evidence).uiFont(size: 11).foregroundColor(palette.textDim).textSelection(.enabled) }
                            else { Text("No evidence yet").uiFont(size: 11).foregroundColor(palette.textDim) }
                        }
                    }
                }
            }.cockpitCard()
            VStack(alignment: .leading, spacing: 6) {
                CockpitSectionTitle(title: "Bugs filed")
                if bugs.isEmpty { Text("None.").uiFont(size: 12).foregroundColor(palette.textDim) }
                ForEach(bugs, id: \.self) { bug in Button("Open \(bug)") { session.openBug(bug) }.buttonStyle(.borderless).uiFont(size: 12) }
                if let fixes = latest?.fixes, !fixes.isEmpty { Text("Confirmed fixes: " + fixes.joined(separator: ", ")).uiFont(size: 12) }
                if let blockers = latest?.blockers, !blockers.isEmpty {
                    ForEach(blockers, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").uiFont(size: 12).foregroundColor(palette.orange) }
                }
            }.cockpitCard()
        }
    }

    private func qaButton(_ scenario: String, _ id: String) -> some View {
        Group {
            if session.deletedQARuns.contains(id) { Text("QA run details deleted").uiFont(size: 11).foregroundColor(palette.orange) }
            else { Button("Open QA result") { session.openQAResult(scenarioID: scenario, runID: id) }.buttonStyle(.borderless).uiFont(size: 11) }
        }
    }

    private func progressBody(_ progress: CockpitProgress) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Pass \(progress.passNumber) · \(progress.activity)").uiFont(size: 11, weight: .semibold)
            if !progress.scenarioCoverage.isEmpty { Text("Scenario coverage: " + progress.scenarioCoverage.joined(separator: ", ")).uiFont(size: 11) }
            if !progress.latestChange.isEmpty { Text("Latest change: " + progress.latestChange).uiFont(size: 11) }
            if !progress.blockers.isEmpty { Text("Blockers: " + progress.blockers.joined(separator: ", ")).uiFont(size: 11).foregroundColor(palette.orange) }
            if let path = progress.buildLogPath, !path.isEmpty { Button("Open build log") { session.openBuildLog(path) }.buttonStyle(.borderless).uiFont(size: 11) }
        }.foregroundColor(palette.textDim).textSelection(.enabled)
    }
}
