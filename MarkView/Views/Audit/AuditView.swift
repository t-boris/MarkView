import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The Audit tab (Project Audit): the last run of the project as Summary, Hotspots, Functions, Layers, Findings and Tools, for the whole
/// project or for chosen modules, or the audit of a change (`AuditChangeView`). A row opens its file at the line through `openFile`.
struct AuditView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    /// Opens a project-relative path at a 1-based line (nil for the top of the file).
    let openFile: (String, Int?) -> Void
    @State private var section: Section = .summary
    @State private var showTests = false
    @State private var choosingModules = false
    /// The findings shown open in the Findings section.
    @State private var expandedFindings: Set<String> = []

    enum Section: String, CaseIterable {
        case summary = "Summary", hotspots = "Hotspots", functions = "Functions", layers = "Layers", findings = "Findings", tools = "Tools"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().background(palette.border)
            if host.mode == .change {
                AuditChangeView(host: host, openFile: openFile, expandedFindings: $expandedFindings)
            } else if let stage = host.stage, host.run == nil {
                progress(stage)
            } else if let run = host.run {
                sections(run)
                Divider().background(palette.border)
                content(run)
            } else {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.bg)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Text("Audit").uiFont(size: 14, weight: .semibold).foregroundColor(palette.textBright)
            scopeControl
            if host.mode == .change {
                AuditChangePicker(host: host)
            } else if let run = host.run {
                Text(runLine(run)).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1)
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
                Button("Export report…") { host.exportReport() }.controlSize(.small).disabled(host.isBusy)
                Button("Run audit") { host.start() }.controlSize(.small).keyboardShortcut(.defaultAction).disabled(host.isBusy)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func runLine(_ run: AuditRun) -> String {
        var parts = [run.date.formatted(date: .abbreviated, time: .shortened)]
        if let commit = run.commit { parts.append("commit \(commit)") }
        if run.uncommittedFiles > 0 { parts.append("\(run.uncommittedFiles) uncommitted \(run.uncommittedFiles == 1 ? "file" : "files")") }
        return parts.joined(separator: " · ")
    }

    /// What is audited: the whole project, chosen modules of it, or a change (REQ-010). It does not switch during a run or a pass.
    private var scopeControl: some View {
        HStack(spacing: 6) {
            Picker("", selection: Binding(get: { host.mode == .change ? 2 : host.scope.isEmpty ? 0 : 1 }, set: { chosen in
                host.show(mode: chosen == 2 ? .change : .project)
                guard chosen != 2, host.mode == .project else { return }
                if chosen == 0 { host.show(module: nil) } else if host.run != nil { choosingModules = true }
            })) {
                Text("Whole project").tag(0)
                Text("Module").tag(1)
                Text("Pull request").tag(2)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize().disabled(host.isBusy)
            if host.mode == .project, let run = host.run, !host.scope.isEmpty || choosingModules {
                Button { choosingModules.toggle() } label: {
                    HStack(spacing: 3) {
                        Text(scopeTitle).uiFont(size: 11).lineLimit(1)
                        Image(systemName: "chevron.down").uiFont(size: 8)
                    }
                    .padding(.horizontal, 7).padding(.vertical, 3).background(palette.bgInput).cornerRadius(4)
                }
                .buttonStyle(.plain).foregroundColor(palette.text)
                .popover(isPresented: $choosingModules, arrowEdge: .bottom) { modulePicker(run) }
            }
        }
    }

    private var scopeTitle: String {
        let chosen = host.scope.sorted().map(moduleTitle)
        return chosen.isEmpty ? "Choose modules" : chosen.count > 2 ? "\(chosen.count) modules" : chosen.joined(separator: ", ")
    }

    private func moduleTitle(_ module: String) -> String { module.isEmpty ? "(project root)" : module }

    private func modulePicker(_ run: AuditRun) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(run.modules, id: \.self) { module in
                    Toggle(isOn: Binding(get: { host.scope.contains(module) }, set: { _ in host.toggle(module: module) })) {
                        Text(moduleTitle(module)).uiFont(size: 12).foregroundColor(palette.text)
                    }
                    .toggleStyle(.checkbox)
                }
            }
            .padding(12).frame(minWidth: 240, alignment: .leading)
        }
        .frame(maxHeight: 360)
    }

    // MARK: States without a run

    private var emptyState: some View {
        VStack(spacing: 12) {
            Text("This project has not been audited").uiFont(size: 16, weight: .semibold).foregroundColor(palette.textBright)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(["Measures every function: length, complexity, parameters",
                         "Finds files and types that grew too large",
                         "Ranks hotspots: complex code that changes often",
                         "Runs on this Mac only; reads the project, changes nothing"], id: \.self) { line in
                    Label(line, systemImage: "checkmark").uiFont(size: 12).foregroundColor(palette.text)
                }
            }
            Button("Run audit") { host.start() }.controlSize(.large).keyboardShortcut(.defaultAction)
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
            Text("The previous result stays until this run is finished.").uiFont(size: 11).foregroundColor(palette.textDim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func stageTitle(_ stage: AuditHost.Stage) -> String {
        switch stage {
        case .change: return "Reading the change"
        case .listing: return "Listing files"
        case .measuring(let files): return "Measuring \(files.formatted()) files"
        case .history: return "Reading change history"
        case .layers: return "Checking the layers"
        case .tool(let name): return "Running \(name)"
        }
    }

    // MARK: Sections

    private func sections(_ run: AuditRun) -> some View {
        let paths = host.scopePaths
        let counts: [Section: Int?] = [
            .hotspots: run.hotspots(period: host.period, of: paths).count,
            .functions: run.functionsOverThreshold(of: paths, tests: false).count,
            .layers: run.layers.map { host.scope.isEmpty ? $0.violations.count : $0.violations(in: paths).count },
            .findings: host.findings.findings.filter { !$0.gone }.count,
        ]
        return HStack(spacing: 2) {
            ForEach(Section.allCases, id: \.self) { item in
                Button { section = item } label: {
                    HStack(spacing: 4) {
                        Text(item.rawValue).uiFont(size: 12, weight: section == item ? .semibold : .regular)
                        if let count = counts[item] ?? nil { Text(count.formatted()).uiFont(size: 11).foregroundColor(palette.textDim) }
                    }
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .foregroundColor(section == item ? palette.textBright : palette.textDim)
                    .overlay(alignment: .bottom) { Rectangle().fill(section == item ? palette.accent : .clear).frame(height: 2) }
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.top, 6)
    }

    @ViewBuilder
    private func content(_ run: AuditRun) -> some View {
        let paths = host.scopePaths
        if run.files.isEmpty {
            notice("No source files in a language MarkView measures were found in this folder.")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch section {
                    case .summary: summary(run, paths: paths)
                    case .hotspots: hotspots(run, paths: paths)
                    case .functions: functions(run, paths: paths)
                    case .layers:
                        AuditLayersView(host: host, run: run, paths: host.scope.isEmpty ? nil : paths, openFile: openFile,
                                        made: { show(finding: $0) })
                    case .tools: AuditToolsView(host: host, run: run, openFile: openFile)
                    case .findings: AuditFindingsView(host: host, openFile: openFile, expanded: $expandedFindings)
                    }
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text).uiFont(size: 12).foregroundColor(palette.textDim).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Summary

    @ViewBuilder
    private func summary(_ run: AuditRun, paths: Set<String>) -> some View {
        let now = run.controlNumbers(findings: host.findings.findings, modules: host.scope)
        let before = run.previousNumbers(modules: host.scope)
        let totals = now.totals, was = before?.totals
        HStack(spacing: 10) {
            card("Functions over complexity \(AuditThresholds.complexity.warning)", totals.complexityWarning,
                 "\(totals.complexityHigh.formatted()) over \(AuditThresholds.complexity.high)", was: was?.complexityWarning, since: run.previous?.date)
            card("Functions over \(AuditThresholds.functionLength.warning) lines", totals.lengthWarning,
                 "\(totals.lengthHigh.formatted()) over \(AuditThresholds.functionLength.high)", was: was?.lengthWarning)
            card("Functions with over \(AuditThresholds.parameters.warning) parameters", totals.parametersWarning,
                 "\(totals.parametersHigh.formatted()) over \(AuditThresholds.parameters.high)", was: was?.parametersWarning)
            card("Files over \(AuditThresholds.fileLines.warning) lines", totals.filesWarning,
                 "\(totals.filesHigh.formatted()) over \(AuditThresholds.fileLines.high.formatted())", was: was?.filesWarning)
            card("Types over \(AuditThresholds.typeLines.warning) lines", totals.typesWarning,
                 "\(totals.typesHigh.formatted()) over \(AuditThresholds.typeLines.high)", was: was?.typesWarning)
            if let violations = now.violations {
                let cycles = run.layers?.cycles.count ?? 0
                card("Layer violations", violations, "\(cycles) \(cycles == 1 ? "cycle" : "cycles") between layers", was: before?.violations)
            }
            let worst = (now.findings[.critical] ?? 0) + (now.findings[.high] ?? 0)
            card("Open findings", now.openFindings, "\(worst.formatted()) critical or high", was: before?.openFindings)
        }
        // The cards are as tall as the tallest of them.
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 6)
        if run.previous != nil, !host.scope.isEmpty {
            Text("Compared with the same \(host.scope.count == 1 ? "module" : "modules") in the previous run.").uiFont(size: 11).foregroundColor(palette.textDim)
        }

        heading("By language (production code)")
        AuditTable(columns: Self.totalsColumns(first: "Language"), rows: run.languages(of: paths).map { row in
            AuditTable.Row(id: row.language, cells: [row.language] + Self.totalsCells(row.totals))
        })

        if host.scope.isEmpty {
            heading("By module (a row shows that module)")
            AuditTable(columns: Self.totalsColumns(first: "Module") + [.number("Hotspot score")] + (run.layers == nil ? [] : [.number("Violations")]),
                       rows: run.moduleRows(period: host.period).map { row in
                AuditTable.Row(id: row.module, cells: [moduleTitle(row.module)] + Self.totalsCells(row.totals) + [row.hotspotScore.formatted()]
                               + (run.layers == nil ? [] : [row.violations.formatted()]))
            }, monospacedFirst: true, open: { id in host.show(module: id) })
        }

        let tests = run.totals(of: paths, tests: true)
        heading("Tests (shown separately)")
        fact("\(tests.files.formatted()) \(tests.files == 1 ? "file" : "files") · \(tests.functions.formatted()) functions · \(tests.complexityWarning.formatted()) over complexity "
             + "\(AuditThresholds.complexity.warning) · \(tests.lengthWarning.formatted()) over \(AuditThresholds.functionLength.warning) lines")

        heading("Not measured")
        if host.scope.isEmpty {
            let skipped = AuditSkipReason.allCases.compactMap { reason -> String? in
                let count = run.skippedCount(reason)
                return count > 0 ? "\(count.formatted()) \(reason.title)" : nil
            }
            fact(skipped.isEmpty ? "No file of the project was skipped." : "Skipped: " + skipped.joined(separator: ", ") + ".")
        }
        let sizeOnly = run.sizeOnlyLanguages(of: paths)
        if !sizeOnly.isEmpty {
            fact("Size only, no function reader: " + sizeOnly.map { "\($0.language) (\($0.files.formatted()) files)" }.joined(separator: ", ") + ".")
        }
        fact("Length counts lines that hold code. Nested functions and closures count toward the function that contains them.")
    }

    private static func totalsColumns(first: String) -> [AuditTable.Column] {
        [.text(first), .number("Files"), .number("Functions"),
         .number("Complexity >\(AuditThresholds.complexity.warning)"), .number(">\(AuditThresholds.complexity.high)"),
         .number("Length >\(AuditThresholds.functionLength.warning)"), .number(">\(AuditThresholds.functionLength.high)"),
         .number("Params >\(AuditThresholds.parameters.warning)"),
         .number("Files >\(AuditThresholds.fileLines.warning)"), .number(">\(AuditThresholds.fileLines.high.formatted())")]
    }

    private static func totalsCells(_ totals: AuditTotals) -> [String] {
        [totals.files, totals.functions, totals.complexityWarning, totals.complexityHigh, totals.lengthWarning, totals.lengthHigh,
         totals.parametersWarning, totals.filesWarning, totals.filesHigh].map { $0.formatted() }
    }

    /// A control number. `was` is the same number in the previous run: fewer is better (green), more is worse (red).
    private func card(_ title: String, _ value: Int, _ detail: String, was: Int? = nil, since: Date? = nil) -> some View {
        let move = AuditMove(now: value, before: was)
        return VStack(alignment: .leading, spacing: 3) {
            Text(title).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Text(value.formatted()).uiFont(size: 22, weight: .semibold).foregroundColor(palette.textBright).monospacedDigit()
            Text(detail).uiFont(size: 11).foregroundColor(palette.textDim)
            if let text = move.text {
                Text(text + (since.map { " since " + $0.formatted(.dateTime.day().month(.abbreviated)) } ?? ""))
                    .uiFont(size: 11, weight: move == .same ? .regular : .semibold)
                    .foregroundColor(Self.moveColor(move, palette))
                    .accessibilityLabel("\(title): \(Self.moveWord(move))")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.bgSidebar)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
        .cornerRadius(6)
    }

    private static func moveColor(_ move: AuditMove, _ palette: AppPalette) -> Color {
        switch move {
        case .better: return palette.green
        case .worse: return palette.red
        case .same, .unknown: return palette.textDim
        }
    }

    private static func moveWord(_ move: AuditMove) -> String {
        switch move {
        case .better: return "\(move.text ?? "") since the previous run, better"
        case .worse: return "\(move.text ?? "") since the previous run, worse"
        case .same, .unknown: return "no change since the previous run"
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text.uppercased()).uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim).padding(.top, 16).padding(.bottom, 6)
    }

    private func fact(_ text: String) -> some View {
        Text(text).uiFont(size: 12).foregroundColor(palette.text).padding(.vertical, 3).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Hotspots

    @ViewBuilder
    private func hotspots(_ run: AuditRun, paths: Set<String>) -> some View {
        switch run.history {
        case .notARepository:
            fact("History is unavailable: this folder is not a git repository. Hotspots need the number of commits per file.")
            fact("The measurements in Summary and Functions are complete.")
        case .timedOut:
            fact("Reading the change history took longer than two minutes and was stopped. Run the audit again to retry.")
        case .failed:
            fact("git could not read the change history of this folder.")
        case .available:
            HStack(spacing: 8) {
                Text("Period").uiFont(size: 12).foregroundColor(palette.textDim)
                Picker("", selection: $host.period) {
                    ForEach(AuditPeriod.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Text("\(run.commitsInPeriod[host.period.rawValue].formatted()) commits in the period").uiFont(size: 11).foregroundColor(palette.textDim)
            }
            .padding(.bottom, 8)
            let rows = run.hotspots(period: host.period, of: paths)
            if rows.isEmpty {
                fact("No measured file changed in this period.")
            } else {
                AuditTable(columns: [.text("File"), .number("Commits"), .number("Bug fixes"), .number("Summed complexity"),
                                     .number("Lines"), .number("Score")],
                           rows: rows.prefix(200).map { spot in
                    AuditTable.Row(id: spot.id, cells: [spot.file.path, spot.commits.formatted(), spot.bugFixes.formatted(),
                                                        spot.file.complexity.formatted(), spot.file.lines.formatted(), spot.score.formatted()])
                }, monospacedFirst: true, mark: { path in
                    guard let spot = rows.first(where: { $0.id == path }) else { return }
                    show(finding: host.makeFinding(hotspot: spot))
                }) { path in openFile(path, nil) }
                fact("Score = commits in the period × summed complexity of the file's functions.").opacity(0.7)
            }
        }
    }

    /// A measured item became a finding: it is shown, open, with its three choices.
    private func show(finding key: String) {
        expandedFindings.insert(key)
        section = .findings
    }

    // MARK: Functions

    @ViewBuilder
    private func functions(_ run: AuditRun, paths: Set<String>) -> some View {
        Picker("", selection: $showTests) {
            Text("Production").tag(false)
            Text("Tests").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize().padding(.bottom, 8)
        let rows = run.functionsOverThreshold(of: paths, tests: showTests)
        if rows.isEmpty {
            fact("No function is over a threshold.")
        } else {
            AuditTable(columns: [.text("File"), .text("Function"), .number("Line"), .number("Length"), .number("Complexity"), .number("Parameters")],
                       rows: rows.prefix(500).map { function in
                AuditTable.Row(id: "\(function.path):\(function.line)",
                               cells: [function.path, function.name, "\(function.line)", function.length.formatted(),
                                       function.complexity.formatted(), "\(function.parameters)"],
                               levels: [3: AuditThresholds.functionLength.level(of: function.length),
                                        4: AuditThresholds.complexity.level(of: function.complexity),
                                        5: AuditThresholds.parameters.level(of: function.parameters)])
            }, monospacedFirst: true, mark: { id in
                guard let function = rows.first(where: { "\($0.path):\($0.line)" == id }) else { return }
                show(finding: host.makeFinding(function: function))
            }) { id in
                guard let colon = id.lastIndex(of: ":") else { return }
                openFile(String(id[..<colon]), Int(id[id.index(after: colon)...]))
            }
            if rows.count > 500 { fact("The 500 worst of \(rows.count.formatted()) are shown.").opacity(0.7) }
            fact("Thresholds: complexity \(AuditThresholds.complexity.warning) / \(AuditThresholds.complexity.high) · length "
                 + "\(AuditThresholds.functionLength.warning) / \(AuditThresholds.functionLength.high) lines · parameters "
                 + "\(AuditThresholds.parameters.warning) / \(AuditThresholds.parameters.high).").opacity(0.7)
        }
    }
}

/// A plain table of the Audit tab: a text column that takes the free width, then right-aligned number columns.
struct AuditTable: View {
    enum Column {
        case text(String), number(String)

        var title: String {
            switch self {
            case .text(let title), .number(let title): return title
            }
        }

        var isNumber: Bool {
            if case .number = self { return true }
            return false
        }
    }

    struct Row: Identifiable {
        let id: String
        let cells: [String]
        /// Column index -> how far its number is past the threshold.
        var levels: [Int: AuditLevel] = [:]
    }

    @Environment(\.palette) private var palette
    let columns: [Column]
    let rows: [Row]
    var monospacedFirst = false
    /// "Make a finding" at the end of a row.
    var mark: ((String) -> Void)?
    var open: ((String) -> Void)?

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            line(columns.map(\.title), levels: [:], header: true).padding(.trailing, mark == nil ? 0 : 26)
            ForEach(rows) { row in
                if let open {
                    HStack(spacing: 0) {
                        Button { open(row.id) } label: { line(row.cells, levels: row.levels, header: false) }.buttonStyle(.plain)
                        if let mark {
                            Button { mark(row.id) } label: {
                                Image(systemName: "plus.circle").uiFont(size: 12).foregroundColor(palette.textDim).frame(width: 26, height: 22)
                            }
                            .buttonStyle(.plain).help("Make a finding").accessibilityLabel("Make a finding: \(row.cells.prefix(2).joined(separator: " "))")
                        }
                    }
                } else {
                    line(row.cells, levels: row.levels, header: false)
                }
            }
        }
    }

    private func line(_ cells: [String], levels: [Int: AuditLevel], header: Bool) -> some View {
        HStack(spacing: 12) {
            ForEach(Array(cells.enumerated()), id: \.offset) { index, cell in
                let column = index < columns.count ? columns[index] : .number("")
                Text(cell)
                    .uiFont(size: header ? 11 : 12, weight: levels[index] == .high ? .semibold : .regular,
                            design: !header && index == 0 && monospacedFirst ? .monospaced : .default)
                    .foregroundColor(color(header: header, level: levels[index], first: index == 0))
                    .lineLimit(1).truncationMode(.middle).monospacedDigit()
                    .frame(minWidth: column.isNumber ? width(of: column) : nil, maxWidth: column.isNumber ? width(of: column) : .infinity,
                           alignment: column.isNumber ? .trailing : .leading)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { Rectangle().fill(palette.border.opacity(header ? 1 : 0.5)).frame(height: 1) }
    }

    /// A number column is as wide as its title needs, so "Complexity >10" is not cut.
    private func width(of column: Column) -> CGFloat {
        max(58, CGFloat(column.title.count) * 6.4 + 6)
    }

    private func color(header: Bool, level: AuditLevel?, first: Bool) -> Color {
        if header { return palette.textDim }
        switch level {
        case .high: return palette.red
        case .warning: return palette.yellow
        case .ok, nil: return first && monospacedFirst ? palette.blue : palette.text
        }
    }
}
