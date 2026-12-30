import SwiftUI

/// The Steps tab of the run screen: each step with its assignment, result, attempts and progress.
extension CockpitRunScreen {
    func stepsTab(_ run: CockpitRun) -> some View {
        let telemetry = CockpitRunTelemetry.build(run: run, live: activeNow, now: Date(),
                                                  eventsByAgent: CockpitRunTelemetry.liveEventsByAgent(for: run, now: Date()))
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(run.plan.steps.enumerated()), id: \.element.id) { index, plan in
                stepCard(run, index: index, plan: plan, stats: telemetry.byStep[plan.id])
            }
        }
    }

    private func stepCard(_ run: CockpitRun, index: Int, plan: CockpitStep, stats: CockpitStepTelemetry?) -> some View {
        let record = run.steps.indices.contains(index) ? run.steps[index] : nil
        // A member that ended before the rest of its group shows its result at once.
        let attempts = run.allResults.filter { $0.stepID == plan.id }
        let result = attempts.last
        return VStack(alignment: .leading, spacing: 6) {
            stepHeading(index: index, plan: plan, status: record?.status ?? .waiting, stats: stats)
            if let started = record?.startedAt {
                Text("Started \(CockpitFormat.moment(started))" + (record?.endedAt.map { " · \(CockpitFormat.duration($0.timeIntervalSince(started)))" } ?? "")).uiFont(size: 11).foregroundColor(palette.textDim)
            }
            CockpitMarkdownView(text: plan.assignment, fontSize: 12)
            Label(plan.completionCondition, systemImage: "checkmark.circle").uiFont(size: 11).foregroundColor(palette.textDim)
            stepOutcome(record: record, result: result)
            if attempts.count > 1 {
                stepAttemptHistory(attempts)
            }
            if let progress = record?.progress ?? result?.progress { progressBody(progress) }
        }
        .cockpitCard(outline: selectedStepID == plan.id.uuidString ? palette.accent : nil)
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
