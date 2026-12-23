import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The Audit tab (Project Audit, DEC-004): a watch over the project's code. Live is the main screen: what the checks
/// noticed while the code changed. Beside it: how far the architecture follows its layers, the rules and their limits,
/// the components by health, every open problem, and the plan made from the chosen ones. The scope is the whole project
/// or one pull request (`AuditChangeView`).
struct AuditView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    /// Opens a project-relative path at a 1-based line (nil for the top of the file) in an editor tab.
    let openFile: (String, Int?) -> Void
    @State private var section: Section = .live
    @State private var filter = AuditProblemFilter()
    /// The file shown with its marks instead of the section, and the line to bring into view.
    @State private var shownFile: ShownFile?
    /// The findings shown open in the assistant review.
    @State private var expandedFindings: Set<String> = []

    enum Section: String, CaseIterable {
        case live = "Live", architecture = "Architecture", rules = "Rules", components = "Components", problems = "Problems",
             plan = "Plan", review = "Assistant review"

        var icon: String {
            switch self {
            case .live: return "dot.radiowaves.left.and.right"
            case .architecture: return "square.stack.3d.up"
            case .rules: return "checklist"
            case .components: return "square.grid.2x2"
            case .problems: return "exclamationmark.triangle"
            case .plan: return "list.number"
            case .review: return "sparkles"
            }
        }
    }

    struct ShownFile: Equatable {
        let path: String
        let line: Int?
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().background(palette.border)
            VStack(spacing: 0) {
                header
                Divider().background(palette.border)
                if host.mode == .change {
                    AuditChangeView(host: host, openFile: openFile, expandedFindings: $expandedFindings)
                } else if let stage = host.stage, host.run == nil {
                    progress(stage)
                } else if let run = host.run {
                    content(run)
                } else {
                    emptyState
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.bg)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            score
            ForEach(Section.allCases, id: \.self) { item in
                Button {
                    host.show(mode: .project)
                    shownFile = nil
                    section = item
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: item.icon).uiFont(size: 12).frame(width: 18)
                        Text(item.rawValue).uiFont(size: 12.5, weight: isCurrent(item) ? .semibold : .regular)
                        Spacer(minLength: 4)
                        if let count = count(of: item) {
                            Text(count.formatted()).uiFont(size: 11).foregroundColor(palette.textDim).monospacedDigit()
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .foregroundColor(isCurrent(item) ? palette.textBright : palette.text)
                    .background(isCurrent(item) ? palette.bgActive : .clear).cornerRadius(6).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(host.isBusy && host.mode == .change)
            }
            Text("SCOPE").uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim).padding(.top, 16).padding(.horizontal, 10)
            scope("Whole project", "folder", .project)
            scope("Changes, pull request…", "arrow.triangle.pull", .change)
            Text("What a branch or the working copy adds, before a commit or a merge.")
                .uiFont(size: 10.5).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 10)
            Spacer()
        }
        .padding(10).frame(width: 196).background(palette.bgSidebar)
    }

    private func isCurrent(_ item: Section) -> Bool { host.mode == .project && section == item }

    private func scope(_ title: String, _ icon: String, _ mode: AuditHost.Mode) -> some View {
        Button { host.show(mode: mode) } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).uiFont(size: 12).frame(width: 18)
                Text(title).uiFont(size: 12.5, weight: host.mode == mode ? .semibold : .regular)
                Spacer()
                if host.mode == mode { Image(systemName: "checkmark").uiFont(size: 10) }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .foregroundColor(host.mode == mode ? palette.textBright : palette.text).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(host.isBusy)
    }

    private func count(of item: Section) -> Int? {
        switch item {
        case .problems: return host.run == nil ? nil : host.problems.count
        case .plan: return host.plan.steps.isEmpty ? nil : host.plan.steps.count
        case .review:
            let count = host.findings.findings.filter { !$0.gone }.count
            return count == 0 ? nil : count
        case .live, .architecture, .rules, .components: return nil
        }
    }

    /// The verdict at the top: how far the dependencies follow the layers, or, while that cannot be judged, how many
    /// serious problems are open.
    private var score: some View {
        let serious = host.problems.filter { $0.level == .high }.count
        return VStack(alignment: .leading, spacing: 2) {
            if host.run == nil {
                Text("–").uiFont(size: 24, weight: .semibold).foregroundColor(palette.textDim)
                Text("not checked yet").uiFont(size: 11).foregroundColor(palette.textDim)
            } else if let conformance = host.run?.architecture?.conformance {
                Text("\(conformance) %").uiFont(size: 24, weight: .semibold).monospacedDigit()
                    .foregroundColor(conformance == 100 ? palette.green : conformance >= 90 ? palette.yellow : palette.red)
                Text("clean architecture").uiFont(size: 11).foregroundColor(palette.textDim)
                Text("\(serious.formatted()) serious of \(host.problems.count.formatted()) open").uiFont(size: 11).foregroundColor(palette.textDim)
            } else {
                Text(serious.formatted()).uiFont(size: 24, weight: .semibold).monospacedDigit()
                    .foregroundColor(serious == 0 ? palette.green : palette.red)
                Text("serious of \(host.problems.count.formatted()) open problems").uiFont(size: 11).foregroundColor(palette.textDim)
                Text("layers not declared").uiFont(size: 11).foregroundColor(palette.textDim)
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bgInput).cornerRadius(8).padding(.bottom, 8)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            if host.mode == .change {
                Text("Changes").uiFont(size: 14, weight: .semibold).foregroundColor(palette.textBright)
                AuditChangePicker(host: host)
            } else {
                Text(shownFile == nil ? section.rawValue : "File").uiFont(size: 14, weight: .semibold).foregroundColor(palette.textBright)
                TimelineView(.periodic(from: .now, by: 20)) { _ in
                    HStack(spacing: 5) {
                        Circle().fill(host.watching ? palette.green : palette.textDim).frame(width: 7, height: 7)
                        Text(statusLine).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 8)
            if let problem = host.mode == .change ? host.changeProblem : host.problem {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(palette.orange).help(problem)
            }
            if let stage = host.stage {
                if host.mode == .change ? host.change != nil : host.run != nil {
                    ProgressView().controlSize(.small)
                    Text(stageTitle(stage)).uiFont(size: 11).foregroundColor(palette.textDim)
                }
                Button("Cancel") { host.cancel() }.controlSize(.small)
            } else if host.mode == .change {
                if host.change != nil {
                    Button("Audit change") { host.startChange() }.controlSize(.small).keyboardShortcut(.defaultAction).disabled(host.isBusy)
                }
            } else if host.run != nil {
                if let notice = host.reportNotice {
                    Text(notice).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1).truncationMode(.middle)
                }
                Toggle("Watch continuously", isOn: Binding(get: { host.watching }, set: { host.setWatching($0) }))
                    .toggleStyle(.switch).controlSize(.small).uiFont(size: 12)
                    .help("Check every saved file a moment after it changes. No assistant is called.")
                Button("Export report…") { host.exportReport() }.controlSize(.small).disabled(host.isBusy)
                Button("Check everything now") { host.start() }.controlSize(.small).disabled(host.isBusy)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var statusLine: String {
        var parts = [host.watching ? "Watching" : "Not watching"]
        if let checked = host.lastCheck ?? host.run?.date {
            let seconds = Int(Date().timeIntervalSince(checked))
            parts.append(seconds < 60 ? "checked just now" : "checked " + checked.formatted(.relative(presentation: .named)))
        }
        if let run = host.run {
            parts.append("\(run.files.count.formatted()) files")
            if let commit = run.commit { parts.append("commit \(commit)") }
        }
        return parts.joined(separator: " · ")
    }

    // MARK: States without a run

    private var emptyState: some View {
        VStack(spacing: 12) {
            Text("This project has not been audited").uiFont(size: 16, weight: .semibold).foregroundColor(palette.textBright)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(["Looks for swallowed errors, forced unwraps, functions and files past their limits, repeated code",
                         "Checks that the layers depend on each other in one direction only",
                         "Can keep watching: every saved file is checked and what changed is listed",
                         "Runs on this Mac only; reads the project, changes nothing"], id: \.self) { line in
                    Label(line, systemImage: "checkmark").uiFont(size: 12).foregroundColor(palette.text)
                }
            }
            Button("Check everything now") { host.start() }.controlSize(.large).keyboardShortcut(.defaultAction)
            Text("No assistant is called.").uiFont(size: 11).foregroundColor(palette.textDim)
            if let problem = host.problem {
                Text(problem).uiFont(size: 11).foregroundColor(palette.orange).multilineTextAlignment(.center).frame(maxWidth: 460)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func progress(_ stage: AuditHost.Stage) -> some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(stageTitle(stage)).uiFont(size: 14, weight: .semibold).foregroundColor(palette.textBright)
            Text("The previous result stays until this check is finished.").uiFont(size: 11).foregroundColor(palette.textDim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func stageTitle(_ stage: AuditHost.Stage) -> String {
        switch stage {
        case .change: return "Reading the change"
        case .listing: return "Listing files"
        case .measuring(let files): return "Measuring \(files.formatted()) files"
        case .history: return "Reading change history"
        case .components: return "Working out the components"
        case .layers: return "Checking the layers and the rules"
        case .tool(let name): return "Running \(name)"
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ run: AuditRun) -> some View {
        if run.files.isEmpty {
            Text("No source files in a language MarkView measures were found in this folder.")
                .uiFont(size: 12).foregroundColor(palette.textDim).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let shown = shownFile {
                        AuditFileView(host: host, path: shown.path, line: shown.line, back: { shownFile = nil }, openInEditor: openFile)
                    } else {
                        switch section {
                        case .live: AuditLiveView(host: host, show: show, seeAll: { see(group: $0) })
                        case .architecture:
                            AuditArchitectureView(host: host, run: run, show: show, seeRule: see(rule:), seeComponent: { see(component: $0, group: nil) })
                        case .rules: AuditRulesView(host: host, run: run, seeRule: see(rule:), openFile: openFile, review: { section = .review })
                        case .components: AuditComponentsView(host: host, run: run, seeComponent: see(component:group:))
                        case .problems: AuditProblemsView(host: host, filter: $filter, show: show, openPlan: { section = .plan })
                        case .plan: AuditPlanView(host: host, openFile: openFile, seeProblems: { section = .problems })
                        case .review: AuditFindingsView(host: host, openFile: openFile, expanded: $expandedFindings)
                        }
                    }
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// A problem is shown in its file, on its line; one without a file (a cycle between layers) has nothing to show.
    private func show(_ problem: AuditProblem) {
        guard !problem.path.isEmpty else { return }
        shownFile = ShownFile(path: problem.path, line: problem.line > 0 ? problem.line : nil)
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
