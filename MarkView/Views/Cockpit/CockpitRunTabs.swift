import SwiftUI

/// The tabs under the instruments of the run screen: timeline, steps, questions and findings.
extension CockpitRunScreen {
    // MARK: Tabs

    func tabs(_ run: CockpitRun) -> some View {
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

    private func questionsTab(_ run: CockpitRun) -> some View {
        let log = run.exchanges ?? []
        return VStack(alignment: .leading, spacing: 8) {
            if log.isEmpty {
                Text("No agent has asked a question yet.").uiFont(size: 12).foregroundColor(palette.textDim)
            }
            ForEach(Array(log.reversed().enumerated()), id: \.offset) { _, item in
                exchangeCard(item, run: run)
            }
        }
    }

    private func exchangeCard(_ item: CockpitSupervisorExchange, run: CockpitRun) -> some View {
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
            if let person = item.person { CockpitChip(text: person.label, tint: palette.blue) }
            if item.outOfScope { CockpitChip(text: "Outside the plan", tint: palette.orange) }
            if item.failed { CockpitChip(text: "Could not be answered", tint: palette.orange) }
        }.cockpitCard(padding: 10)
    }

    private func findingsTab(_ run: CockpitRun) -> some View {
        let latest = run.results.last?.progress ?? run.steps.compactMap(\.progress).last
        let bugs = Array(Set(run.steps.compactMap(\.progress).flatMap(\.bugs) + run.results.compactMap(\.progress).flatMap(\.bugs))).sorted()
        return VStack(alignment: .leading, spacing: 12) {
            if run.plan.feature != nil { CockpitReviewFindingsCard(session: session, run: run, live: activeNow) }
            successCriteriaCard(run.plan.successCriteria, latest: latest)
            filedBugsCard(bugs, latest: latest)
        }
    }

    private func successCriteriaCard(_ criteria: [String], latest: CockpitProgress?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            CockpitSectionTitle(title: "Success criteria", detail: "Judged against the evidence the agent reported.")
            ForEach(criteria, id: \.self) { criterion in
                criterionRow(criterion, result: latest?.criteriaResults?.first { $0.criterion == criterion })
            }
        }.cockpitCard()
    }

    private func criterionRow(_ criterion: String, result: CockpitCriterionResult?) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: result.map { $0.met ? "checkmark.circle.fill" : "xmark.circle.fill" } ?? "circle").foregroundColor(result.map { $0.met ? palette.green : palette.red } ?? palette.textDim)
            VStack(alignment: .leading, spacing: 1) {
                Text(criterion).uiFont(size: 12)
                if let result { Text(result.evidence).uiFont(size: 11).foregroundColor(palette.textDim).textSelection(.enabled) }
                else { Text("No evidence yet").uiFont(size: 11).foregroundColor(palette.textDim) }
            }
        }
    }

    private func filedBugsCard(_ bugs: [String], latest: CockpitProgress?) -> some View {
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
