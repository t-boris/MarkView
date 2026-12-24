import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The change the Audit tab shows, in its header: a menu of this checkout, the pull requests and the branches (REQ-010).
struct AuditChangePicker: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost

    var body: some View {
        HStack(spacing: 6) {
            sourceMenu
            if host.listingChanges { ProgressView().controlSize(.small) }
            if let change = host.change {
                Text(Self.line(change)).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1)
            }
        }
    }

    private var sourceMenu: some View {
        Menu {
            ForEach(host.changeSources, id: \.id) { source in
                Button(source.title) { host.choose(change: source) }
            }
            if !host.changeSources.isEmpty { Divider() }
            Button("Refresh the list") { host.listChanges() }
        } label: {
            Text(host.changeSource?.title ?? "Choose a change").uiFont(size: 11).lineLimit(1)
        }
        .menuStyle(.borderlessButton).fixedSize().disabled(host.isBusy)
        .accessibilityLabel("Change to audit")
    }

    static func line(_ change: AuditChangeRun) -> String {
        "\(change.date.formatted(date: .abbreviated, time: .shortened)) · \(change.base)…\(change.head ?? "working copy")"
    }
}

/// The audit of a change (Project Audit, REQ-010): the changed files and functions with their numbers before and after, what
/// the change introduced apart from what was already there, and the findings of a semantic pass on the change.
struct AuditChangeView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    /// Opens a project-relative path at a 1-based line (nil for the top of the file).
    let openFile: (String, Int?) -> Void
    @Binding var expandedFindings: Set<String>
    @State private var section: Section = .summary

    enum Section: String, CaseIterable {
        case summary = "Summary", files = "Changed files", functions = "Functions", layers = "Layers", readiness = "AI readiness",
             findings = "Findings"
    }

    var body: some View {
        if let source = host.changeSource {
            if let change = host.change {
                audit(change)
            } else if host.stage == .change {
                centered {
                    ProgressView()
                    Text("Reading the change").uiFont(size: 14, weight: .semibold).foregroundColor(palette.textBright)
                }
            } else {
                notAudited(source)
            }
        } else {
            chooser
        }
    }

    @ViewBuilder
    private func audit(_ change: AuditChangeRun) -> some View {
        sections(change)
        Divider().background(palette.border)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                sectionContent(change)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func sectionContent(_ change: AuditChangeRun) -> some View {
        switch section {
        case .summary: summary(change)
        case .files: files(change)
        case .functions: functions(change)
        case .layers: layers(change)
        case .readiness:
            AuditChangeReadinessView(host: host, change: change, openFile: openFile, showFinding: { key in
                expandedFindings.insert(key)
                section = .findings
            })
        case .findings: AuditFindingsView(host: host, openFile: openFile, expanded: $expandedFindings)
        }
    }

    // MARK: States without an audit

    private func centered<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 12, content: content).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var chooser: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Text("Choose what to audit").uiFont(size: 16, weight: .semibold).foregroundColor(palette.textBright).padding(.bottom, 4)
                if host.listingChanges, host.changeSources.isEmpty {
                    ProgressView().controlSize(.small)
                } else if host.changeSources.isEmpty {
                    Text("This folder has no change to compare: it is not a git repository, or it has no default branch.")
                        .uiFont(size: 12).foregroundColor(palette.textDim)
                }
                ForEach(host.changeSources, id: \.id) { source in
                    sourceButton(source)
                }
                Text("Pull requests are listed while the GitHub integration is on. Nothing is checked out: the other revision is read through git.")
                    .uiFont(size: 11).foregroundColor(palette.textDim).padding(.top, 8)
            }
            .padding(24).frame(maxWidth: 720, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func sourceButton(_ source: PRSource) -> some View {
        Button { host.choose(change: source) } label: {
            Text(source.title).uiFont(size: 12).foregroundColor(palette.blue).lineLimit(1)
                .padding(.vertical, 3).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func notAudited(_ source: PRSource) -> some View {
        centered {
            Text("This change has not been audited").uiFont(size: 16, weight: .semibold).foregroundColor(palette.textBright)
            Text(source.title).uiFont(size: 12).foregroundColor(palette.text).lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: 520)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(["Measures every changed file before and after the change",
                         "Separates what the change introduced from what was already there",
                         "Reads the other revision through git; nothing is checked out"], id: \.self) { line in
                    Label(line, systemImage: "checkmark").uiFont(size: 12).foregroundColor(palette.text)
                }
            }
            Button("Audit change") { host.startChange() }.controlSize(.large).keyboardShortcut(.defaultAction)
            Text("No assistant is called.").uiFont(size: 11).foregroundColor(palette.textDim)
            if let problem = host.changeProblem {
                Text(problem).uiFont(size: 11).foregroundColor(palette.orange).multilineTextAlignment(.center).frame(maxWidth: 460)
            }
        }
    }

    // MARK: Sections

    private func sections(_ change: AuditChangeRun) -> some View {
        let counts: [Section: Int?] = [
            .files: change.files.count,
            .functions: change.functions.count,
            .layers: change.violations?.count,
            .readiness: change.readiness?.count,
            .findings: host.findings.findings.filter { !$0.gone }.count,
        ]
        return HStack(spacing: 2) {
            ForEach(Section.allCases, id: \.self) { item in
                sectionTab(item, count: counts[item] ?? nil)
            }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.top, 6)
    }

    private func sectionTab(_ item: Section, count: Int?) -> some View {
        Button { section = item } label: {
            HStack(spacing: 4) {
                Text(item.rawValue).uiFont(size: 12, weight: section == item ? .semibold : .regular)
                if let count { Text(count.formatted()).uiFont(size: 11).foregroundColor(palette.textDim) }
            }
            .padding(.horizontal, 11).padding(.vertical, 6)
            .foregroundColor(section == item ? palette.textBright : palette.textDim)
            .overlay(alignment: .bottom) { Rectangle().fill(section == item ? palette.accent : .clear).frame(height: 2) }
        }
        .buttonStyle(.plain)
    }

    private func heading(_ text: String) -> some View {
        Text(text.uppercased()).uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim).padding(.top, 16).padding(.bottom, 6)
    }

    private func fact(_ text: String) -> some View {
        Text(text).uiFont(size: 12).foregroundColor(palette.text).padding(.vertical, 3).fixedSize(horizontal: false, vertical: true)
    }

    private func count(_ number: Int, _ noun: String) -> String { "\(number.formatted()) \(noun)\(number == 1 ? "" : "s")" }

    // MARK: Summary

    @ViewBuilder
    private func summary(_ change: AuditChangeRun) -> some View {
        let introduced = change.count(.introduced)
        let wasThere = change.count(.preExisting)
        let improved = change.count(.improved)
        if let problem = host.changeProblem {
            Text(problem).uiFont(size: 12).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
        }
        HStack(spacing: 10) {
            let newViolations = change.violations?.filter(\.introduced).count
            card("Introduced by the change", introduced.functions + introduced.files + (newViolations ?? 0),
                 "\(count(introduced.functions, "function")) and \(count(introduced.files, "file")) past a threshold"
                 + (newViolations.map { ", \(count($0, "new layer violation"))" } ?? ""), level: .high)
            card("Was there before", wasThere.functions + wasThere.files,
                 "touched by the change, over a threshold before and after", level: .warning)
            card("Improved", improved.functions + improved.files, "over a threshold before, under it or gone now", level: .ok)
            card("Changed", change.files.count, "\(count(change.files.count, "source file")), \(count(change.functions.count, "function"))", level: .ok)
        }
        .padding(.bottom, 6)

        heading("What was read")
        fact("\(change.title).")
        fact("From commit \(change.base), where it left \(change.baseName), to \(change.head.map { "commit \($0)" } ?? "the working copy (commits, uncommitted changes and new files)").")
        fact(change.head == nil ? "The files after the change are the ones in this folder."
             : "Nothing was checked out: both revisions were read through git. A row opens the file as it is in this checkout.")

        heading("Not measured")
        if change.notMeasured > 0 {
            fact("\(count(change.notMeasured, "changed file")) not source code the audit measures (documents, configuration, generated or dependency files).")
        }
        if change.overLimit > 0 {
            fact("\(count(change.overLimit, "source file")) left out: a change is read up to \(AuditChange.fileLimit) source files.")
        }
        fact("A function is part of the change when one of its lines changed, when it is new, or when it was over a threshold and is gone. "
             + "A renamed file counts as one removed and one added.")
    }

    private func card(_ title: String, _ value: Int, _ detail: String, level: AuditLevel) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Text(value.formatted()).uiFont(size: 22, weight: .semibold).monospacedDigit()
                .foregroundColor(value == 0 || level == .ok ? palette.textBright : level == .high ? palette.red : palette.yellow)
            Text(detail).uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
        .background(palette.bgSidebar)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
        .cornerRadius(6)
    }

    // MARK: Tables

    private static func originCell(_ origin: AuditChangeOrigin) -> String {
        switch origin {
        case .introduced: return "introduced"
        case .preExisting: return "was there"
        case .improved: return "improved"
        case .unchanged: return "–"
        }
    }

    private static func originLevel(_ origin: AuditChangeOrigin) -> AuditLevel {
        origin == .introduced ? .high : origin == .preExisting ? .warning : .ok
    }

    /// `9 → 12`, or one number where a side does not exist.
    private static func pair(_ before: Int?, _ after: Int?) -> String {
        switch (before, after) {
        case let (before?, after?): return before == after ? "\(after)" : "\(before) → \(after)"
        case let (nil, after?): return "new \(after)"
        case let (before?, nil): return "\(before) → gone"
        case (nil, nil): return ""
        }
    }

    @ViewBuilder
    private func files(_ change: AuditChangeRun) -> some View {
        if change.files.isEmpty {
            fact("The change touches no source file in a language MarkView measures.")
        } else {
            AuditTable(columns: [.text("File"), .number("In this change"), .number("Lines"), .number("Added"), .number("Removed"),
                                 .number("Functions"), .number("Summed complexity")],
                       rows: change.orderedFiles.map { file in
                AuditTable.Row(id: file.path,
                               cells: [file.path, file.status == .modified ? Self.originCell(file.origin) : file.status.rawValue,
                                       Self.pair(file.before?.lines, file.after?.lines), "+\(file.addedLines)", "−\(file.removedLines)",
                                       Self.pair(file.before?.functions, file.after?.functions),
                                       Self.pair(file.before?.complexity, file.after?.complexity)],
                               levels: [1: Self.originLevel(file.origin),
                                        2: file.after.map { AuditThresholds.fileLines.level(of: $0.lines) } ?? .ok])
            }, monospacedFirst: true, open: { path in openFile(path, nil) })
            fact("Lines: file over \(AuditThresholds.fileLines.warning) / \(AuditThresholds.fileLines.high.formatted()) lines. "
                 + "\"introduced\": the change took the file past a threshold.").opacity(0.7)
        }
    }

    /// The dependency rule in the changed files (REQ-004): what the change brought, then what was there.
    @ViewBuilder
    private func layers(_ change: AuditChangeRun) -> some View {
        if let violations = change.violations {
            if violations.isEmpty {
                fact("No changed file breaks the dependency rule.")
            } else {
                violationTable(violations)
            }
            fact("The layers are the ones in \(AuditRules.fileName) of this folder. The files the change does not touch are read from this "
                 + "folder, so a type that exists only on a far branch is not seen.").opacity(0.7)
        } else {
            fact("The dependency rule is not checked: the project has no usable \(AuditRules.fileName). "
                 + "Declare the layers in the Whole project scope (Layers), then audit the change again.")
        }
    }

    private func violationTable(_ violations: [AuditChangedViolation]) -> some View {
        AuditTable(columns: [.text("File"), .number("Line"), .number("In this change"), .text("Layers"), .text("Rule"), .text("What")],
                   rows: violations.prefix(500).map { item in
            AuditTable.Row(id: item.id, cells: [item.violation.path, "\(item.violation.line)", item.introduced ? "introduced" : "was there",
                                                item.violation.layers, item.violation.ruleTitle, item.violation.what],
                           levels: [2: item.introduced ? .high : .warning])
        }, monospacedFirst: true, mark: { id in
            guard let item = violations.first(where: { $0.id == id }) else { return }
            expandedFindings.insert(host.makeFinding(violation: item.violation))
            section = .findings
        }, open: { id in
            guard let item = violations.first(where: { $0.id == id }) else { return }
            openFile(item.violation.path, item.violation.line)
        })
    }

    @ViewBuilder
    private func functions(_ change: AuditChangeRun) -> some View {
        let rows = change.orderedFunctions
        if rows.isEmpty {
            fact("The change touches no function.")
        } else {
            AuditTable(columns: [.text("File"), .text("Function"), .number("In this change"), .number("Length"), .number("Complexity"),
                                 .number("Parameters")],
                       rows: rows.prefix(500).map { function in
                AuditTable.Row(id: function.id,
                               cells: [function.path, function.name, Self.originCell(function.origin),
                                       Self.pair(function.before?.length, function.after?.length),
                                       Self.pair(function.before?.complexity, function.after?.complexity),
                                       Self.pair(function.before?.parameters, function.after?.parameters)],
                               levels: [2: Self.originLevel(function.origin),
                                        3: function.after.map { AuditThresholds.functionLength.level(of: $0.length) } ?? .ok,
                                        4: function.after.map { AuditThresholds.complexity.level(of: $0.complexity) } ?? .ok,
                                        5: function.after.map { AuditThresholds.parameters.level(of: $0.parameters) } ?? .ok])
            }, monospacedFirst: true, mark: { id in
                guard let function = rows.first(where: { $0.id == id })?.after else { return }
                expandedFindings.insert(host.makeFinding(function: function))
                section = .findings
            }, open: { id in
                guard let function = rows.first(where: { $0.id == id }) else { return }
                openFile(function.path, function.after?.line)
            })
            if rows.count > 500 { fact("The 500 worst of \(rows.count.formatted()) are shown.").opacity(0.7) }
            fact("\"introduced\": the change took the function past a threshold it was under. \"was there\": over a threshold before and after. "
                 + "Thresholds: complexity \(AuditThresholds.complexity.warning) / \(AuditThresholds.complexity.high) · length "
                 + "\(AuditThresholds.functionLength.warning) / \(AuditThresholds.functionLength.high) lines · parameters "
                 + "\(AuditThresholds.parameters.warning) / \(AuditThresholds.parameters.high).").opacity(0.7)
        }
    }
}
