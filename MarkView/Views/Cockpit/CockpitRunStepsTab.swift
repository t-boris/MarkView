import SwiftUI

/// The Steps tab of the run screen: each step with its assignment, result, attempts and progress.
extension CockpitRunScreen {
    func stepsTab(_ run: CockpitRun) -> some View {
        let telemetry = CockpitRunTelemetry.build(run: run, live: activeNow, now: Date(),
                                                  eventsByAgent: CockpitRunTelemetry.liveEventsByAgent(for: run, now: Date()))
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(run.plan.steps.enumerated()), id: \.element.id) { index, plan in
                stepCard(run, index: index, plan: plan, stats: telemetry.byStep[plan.id],
                         work: telemetry.attempts.filter { $0.attempt.stepID == plan.id })
            }
        }
    }

    private func stepCard(_ run: CockpitRun, index: Int, plan: CockpitStep, stats: CockpitStepTelemetry?,
                          work: [CockpitRunTelemetry.AttemptFigures]) -> some View {
        let record = run.steps.indices.contains(index) ? run.steps[index] : nil
        // A member that ended before the rest of its group shows its result at once.
        let attempts = run.allResults.filter { $0.stepID == plan.id }
        let result = attempts.last
        return VStack(alignment: .leading, spacing: 6) {
            stepHeading(index: index, plan: plan, status: record?.status ?? .waiting, stats: stats)
            if let first = work.first, let stats {
                Text(workLine(first: first, stats: stats, runs: work.count)).uiFont(size: 11).foregroundColor(palette.textDim)
            }
            CockpitMarkdownView(text: plan.assignment, fontSize: 12)
            Label(plan.completionCondition, systemImage: "checkmark.circle").uiFont(size: 11).foregroundColor(palette.textDim)
            stepOutcome(record: record, result: result)
            if attempts.count > 1 {
                stepAttemptHistory(attempts)
            }
            if work.count > 1 { stepWorkHistory(work) }
            if let progress = record?.progress ?? result?.progress { progressBody(progress) }
        }
        .cockpitCard(outline: selectedStepID == plan.id.uuidString ? palette.accent : nil)
    }

    /// When the step's agents began and how long they have worked in all, over every time the step ran.
    private func workLine(first: CockpitRunTelemetry.AttemptFigures, stats: CockpitStepTelemetry, runs: Int) -> String {
        "Started \(CockpitFormat.moment(first.attempt.startedAt)) · worked \(CockpitFormat.duration(stats.durationSeconds))"
            + (runs > 1 ? " in \(runs) runs" : "")
    }

    /// Every time the step's agent ran, with who it was and what it used: a step that was retried, continued after a stop or
    /// given to another agent shows each part of what it cost.
    private func stepWorkHistory(_ work: [CockpitRunTelemetry.AttemptFigures]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            Text("Work on this step (\(work.count) runs)").uiFont(size: 11, weight: .semibold).foregroundColor(palette.textDim)
            ForEach(work) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: entry.attempt.endedAt == nil ? "circle.dotted" : "cpu").foregroundColor(palette.cyan).frame(width: 14)
                    Text(Self.workTitle(entry.attempt)).uiFont(size: 11, weight: .medium)
                    Text(Self.workFigures(entry)).uiFont(size: 11, design: .monospaced).foregroundColor(palette.textDim)
                }
            }
        }
        .padding(.top, 2)
    }

    static func workTitle(_ attempt: CockpitAttemptRecord) -> String {
        let who = attempt.agent + (attempt.model.map { " · \($0)" } ?? "")
        return attempt.recoveryAttempt.map { "\(who) (recovery \($0))" } ?? who
    }

    /// The time always; requests and tokens when the attempt's own sessions were counted.
    static func workFigures(_ entry: CockpitRunTelemetry.AttemptFigures) -> String {
        var parts = [CockpitFormat.moment(entry.attempt.startedAt), CockpitFormat.duration(entry.seconds)]
        if entry.usage.requests > 0 || entry.usage.tokens > 0 {
            parts.append("\(entry.usage.requests) req")
            parts.append(CockpitRunTelemetry.formatTokens(entry.usage.tokens))
        }
        return parts.joined(separator: " · ")
    }

    private func stepHeading(index: Int, plan: CockpitStep, status: CockpitRun.StepStatus, stats: CockpitStepTelemetry?) -> some View {
        let category = stats?.category ?? CockpitWorkCategory.stated(for: plan)
        return HStack(spacing: 8) {
            Image(systemName: status.icon).foregroundColor(status.tint(palette))
            Text("\(index + 1). \(plan.title)").uiFont(size: 13, weight: .semibold)
            if let category { CockpitChip(text: category.shortLabel, icon: category.icon, tint: palette.purple) }
            Spacer()
            if let stats, stats.tokens > 0 || stats.requests > 0 {
                CockpitChip(text: "\(stats.requests) req · \(CockpitRunTelemetry.formatTokens(stats.tokens))", icon: "gauge.with.dots.needle.67percent", tint: palette.cyan)
            }
            CockpitChip(text: "\(plan.agent) · \(plan.chosenModel ?? "default model")", icon: "cpu")
        }
    }

    /// The last result of the step, or what its record says while it has none.
    @ViewBuilder private func stepOutcome(record: CockpitRun.StepRecord?, result: CockpitRun.StepResult?) -> some View {
        if let result {
            resultBody(result)
        } else if let detail = record?.detail.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty {
            CockpitMarkdownView(
                text: detail,
                fontSize: 12,
                textColor: record?.status == .interrupted ? palette.orange : palette.textDim
            )
        }
    }

    private func resultBody(_ result: CockpitRun.StepResult) -> some View {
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
    }

    /// One line of a step's history of attempts.
    private struct AttemptLine {
        let label: String
        let detail: String
        let icon: String
        let tint: Color
    }

    private func attemptLines(_ attempts: [CockpitRun.StepResult]) -> [AttemptLine] {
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
            return AttemptLine(label: label, detail: CockpitText.firstLine(entry.detail), icon: icon, tint: tint)
        }
    }

    private func stepAttemptHistory(_ attempts: [CockpitRun.StepResult]) -> some View {
        let lines = attemptLines(attempts)
        return VStack(alignment: .leading, spacing: 4) {
            Divider()
            Text("Attempt & recovery history (\(attempts.count))")
                .uiFont(size: 11, weight: .semibold).foregroundColor(palette.textDim)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                attemptRow(line)
            }
        }
        .padding(.top, 2)
    }

    private func attemptRow(_ line: AttemptLine) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: line.icon).foregroundColor(line.tint).frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(line.label).uiFont(size: 11, weight: .medium)
                if !line.detail.isEmpty {
                    Text(line.detail).uiFont(size: 11).foregroundColor(palette.textDim)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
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
