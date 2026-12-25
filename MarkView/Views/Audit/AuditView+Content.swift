import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the chosen section shows of a run, and the moves from one section to another.
extension AuditView {
    // MARK: Content

    @ViewBuilder
    func content(_ run: AuditRun) -> some View {
        if run.files.isEmpty {
            Text("No source files in a language MarkView measures were found in this folder.")
                .uiFont(size: 12).foregroundColor(palette.textDim).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    fileOrSection(run)
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// The file a problem was opened in takes the place of the section until the person goes back.
    @ViewBuilder
    private func fileOrSection(_ run: AuditRun) -> some View {
        if let shown = shownFile {
            AuditFileView(host: host, path: shown.path, line: shown.line, back: { shownFile = nil },
                          openPlan: {
                              shownFile = nil
                              section = .plan
                          }, openInEditor: openFile)
        } else {
            sectionView(run)
        }
    }

    @ViewBuilder
    private func sectionView(_ run: AuditRun) -> some View {
        switch section {
        case .live: AuditLiveView(host: host, show: show, seeAll: { see(group: $0) }, openPlan: { section = .plan })
        case .architecture:
            AuditArchitectureView(host: host, run: run, show: show, seeRule: see(rule:), seeComponent: { see(component: $0, group: nil) },
                                  openSource: openFile, openPlan: { section = .plan })
        case .rules: AuditRulesView(host: host, run: run, seeRule: see(rule:), openFile: openFile, review: { section = .review })
        case .components: AuditComponentsView(host: host, run: run, seeComponent: see(component:group:), seeHardFiles: seeHardFiles(of:))
        case .problems: AuditProblemsView(host: host, filter: $filter, show: show, openPlan: { section = .plan })
        case .readiness:
            AuditReadinessView(host: host, run: run, filter: $readinessFilter, openFile: openFile, showFinding: showFinding)
        case .plan: AuditPlanView(host: host, openFile: openFile, seeProblems: { section = .problems })
        case .review: AuditFindingsView(host: host, openFile: openFile, expanded: $expandedFindings)
        }
    }

    /// A problem is shown in its file, on its line; one without a file (a cycle between layers) has nothing to show.
    private func show(_ problem: AuditProblem) {
        guard !problem.path.isEmpty else { return }
        shownFile = ShownFile(path: problem.path, line: problem.line > 0 ? problem.line : nil)
    }

    /// The files of one component that are hard for an assistant.
    private func seeHardFiles(of component: String) {
        readinessFilter = AuditReadinessFilter(component: component, hardOnly: true)
        section = .readiness
    }

    /// A finding made from a measured item is shown open where it takes its three choices.
    private func showFinding(_ key: String) {
        expandedFindings.insert(key)
        section = .review
    }

    private func see(group: AuditRuleGroup?) {
        filter = AuditProblemFilter(group: group)
        section = .problems
    }

    private func see(rule: AuditRule) {
        filter = AuditProblemFilter(group: rule.group, rule: rule)
        section = .problems
    }

    private func see(component: String, group: AuditRuleGroup?) {
        filter = AuditProblemFilter(group: group, component: component)
        section = .problems
    }
}
