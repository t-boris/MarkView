import SwiftUI
#if canImport(MarkViewCore)
#endif

/// The Audit tab (Project Audit, DEC-004): a watch over the project's code. Live is the main screen: what the checks
/// noticed while the code changed. Beside it: how far the architecture follows its layers, the rules and their limits,
/// the components by health, every open problem, the files that are hard for an AI assistant, and the plan made from the
/// chosen problems. The scope is the whole project or one pull request (`AuditChangeView`).
struct AuditView: View {
    @Environment(\.palette) var palette
    @ObservedObject var host: AuditHost
    /// Opens a project-relative path at a 1-based line (nil for the top of the file) in an editor tab.
    let openFile: (String, Int?) -> Void
    @State var section: Section = .live
    @State var filter = AuditProblemFilter()
    @State var readinessFilter = AuditReadinessFilter()
    /// The file shown with its marks instead of the section, and the line to bring into view.
    @State var shownFile: ShownFile?
    /// The findings shown open in the assistant review.
    @State var expandedFindings: Set<String> = []

    enum Section: String, CaseIterable {
        case live = "Live", architecture = "Architecture", rules = "Rules", components = "Components", problems = "Problems",
             readiness = "AI readiness", plan = "Plan", review = "Assistant review"

        var icon: String {
            switch self {
            case .live: return "dot.radiowaves.left.and.right"
            case .architecture: return "square.stack.3d.up"
            case .rules: return "checklist"
            case .components: return "square.grid.2x2"
            case .problems: return "exclamationmark.triangle"
            case .readiness: return "cpu"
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
                } else if let run = host.checked {
                    content(run)
                } else if host.isLoading {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Reading the last check").uiFont(size: 13).foregroundColor(palette.textDim)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                sectionButton(item)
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

    private func sectionButton(_ item: Section) -> some View {
        Button {
            host.show(mode: .project)
            shownFile = nil
            section = item
        } label: {
            sectionLabel(item)
        }
        .buttonStyle(.plain).disabled(host.isBusy && host.mode == .change)
    }

    private func sectionLabel(_ item: Section) -> some View {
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
        case .readiness: return host.hardFiles
        case .plan:
            let batches = host.planSteps.count
            return batches == 0 ? nil : batches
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
        let coverage = host.checked?.layers?.coverage
        return VStack(alignment: .leading, spacing: 2) {
            if host.run == nil {
                Text("–").uiFont(size: 24, weight: .semibold).foregroundColor(palette.textDim)
                Text("not checked yet").uiFont(size: 11).foregroundColor(palette.textDim)
            } else if let conformance = host.checked.flatMap(host.settings.conformance) {
                Text("\(conformance) %").uiFont(size: 24, weight: .semibold).monospacedDigit()
                    .foregroundColor(conformance < 90 ? palette.red : conformance == 100 && coverage?.isComplete == true ? palette.green : palette.yellow)
                Text("clean architecture").uiFont(size: 11).foregroundColor(palette.textDim)
                if let coverage, !coverage.isComplete {
                    Text("checked on \(coverage.text)").uiFont(size: 11).foregroundColor(palette.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
}
