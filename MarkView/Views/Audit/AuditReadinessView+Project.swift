import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The parts of the AI readiness section around the table: what the project gives an assistant before it reads code
/// (REQ-003), the type names declared more than once, and how the numbers are measured.
extension AuditReadinessView {
    // MARK: What the project gives an assistant

    @ViewBuilder
    func projectPanel(_ project: AuditProjectReadiness?, made: [String: AuditFinding]) -> some View {
        AuditPanel(title: "What the project gives an assistant") {
            if let project {
                checks(project, made: made)
            } else {
                Text("Not looked at by this run: the files were checked as they changed. Check everything now reads the project's "
                     + "instructions for assistants.").uiFont(size: 12).foregroundColor(palette.text)
                Button("Check everything now") { host.start() }.controlSize(.small).disabled(host.isBusy)
            }
        }
    }

    /// One line of the panel: what was looked for, whether it is there, and where.
    private struct CheckLine {
        let title: String
        let item: AuditProjectReadiness.Item
        let found: Bool
        var place: String?
        let detail: String
        var open: (() -> Void)?
    }

    @ViewBuilder
    private func checks(_ project: AuditProjectReadiness, made: [String: AuditFinding]) -> some View {
        let file = project.instructions.isEmpty ? nil : project.instructions.joined(separator: ", ")
        checkRow(CheckLine(title: "Instructions file for assistants", item: .instructions, found: file != nil,
                           detail: file ?? "looked for \(project.looked.joined(separator: ", ")); an assistant starts with no word about the project",
                           open: project.instructions.first.map { name in { openFile(name, nil) } }), made: made)
        checkRow(line("It names the folders of the project", project.folders, .folders), made: made)
        checkRow(line("It names a command to build", project.build, .build), made: made)
        checkRow(line("It names a command to test", project.test, .test), made: made)
        generatedRow(project)
    }

    private func line(_ title: String, _ check: AuditProjectReadiness.Check, _ item: AuditProjectReadiness.Item) -> CheckLine {
        CheckLine(title: title, item: item, found: check.found, place: check.place, detail: check.detail,
                  open: check.file.map { name in { openFile(name, check.line) } })
    }

    private func checkRow(_ line: CheckLine, made: [String: AuditFinding]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(line.title).uiFont(size: 12).foregroundColor(palette.textBright).frame(width: 250, alignment: .leading)
            AuditTag(text: line.found ? "found" : "not found", color: line.found ? palette.green : palette.red).frame(width: 76, alignment: .leading)
            if let open = line.open {
                Button(line.place ?? "Open", action: open).buttonStyle(.plain).uiFont(size: 11, design: .monospaced).foregroundColor(palette.accent)
                    .help("Open the file")
            }
            Text(line.detail).uiFont(size: 12).foregroundColor(palette.textDim).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if !line.found { findingButton(key: AuditFindings.readinessKey(line.item), made: made) { host.makeFinding(project: line.item) } }
        }
        .padding(.vertical, 3)
    }

    private func generatedRow(_ project: AuditProjectReadiness) -> some View {
        let count = project.generatedCount
        let folders = (project.generated ?? []).prefix(8).map { "\($0.title) (\($0.count.formatted()))" }.joined(separator: ", ")
        let more = (project.generated?.count ?? 0) > 8 ? ", and \(((project.generated?.count ?? 0) - 8).formatted()) more folders" : ""
        let ignore = project.ignoreFiles.isEmpty ? "excluded by no ignore file of an assistant"
            : "not excluded by \(project.ignoreFiles.joined(separator: ", "))"
        let detail: String
        switch count {
        case nil: detail = "not checked: the folder is not a git repository"
        case 0?: detail = "none tracked by git that an assistant could open"
        default: detail = "\(folders)\(more): tracked by git, \(ignore). An assistant reads and searches them like code; an ignore file keeps them away."
        }
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("Generated or vendored files an assistant can open").uiFont(size: 12).foregroundColor(palette.textBright)
                .frame(width: 250, alignment: .leading)
            AuditTag(text: count.map { "\($0.formatted()) file\($0 == 1 ? "" : "s")" } ?? "not checked",
                     color: count == 0 ? palette.green : count == nil ? palette.textDim : palette.red).frame(width: 76, alignment: .leading)
            Text(detail).uiFont(size: 12).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
        }
        .padding(.vertical, 3)
    }

    /// "Make a finding", or the finding that was made, which opens where it takes its choices.
    @ViewBuilder
    func findingButton(key: String, made: [String: AuditFinding], make: @escaping () -> Void) -> some View {
        if let finding = made[key] {
            Button(finding.gone ? "\(finding.label) gone" : finding.label) { showFinding(finding.key) }.buttonStyle(.plain)
                .uiFont(size: 11, weight: .medium).foregroundColor(finding.gone ? palette.green : palette.accent)
                .help("Show the finding: keep it in the report, record it, or fix it with an assistant")
        } else {
            Button("Make a finding", action: make).buttonStyle(.plain).uiFont(size: 11).foregroundColor(palette.accent)
        }
    }

    // MARK: Duplicate names

    @ViewBuilder
    func duplicatesPanel(_ duplicates: [AuditDuplicateType], made: [String: AuditFinding]) -> some View {
        if !duplicates.isEmpty {
            AuditPanel(title: "Type names declared more than once") {
                Text("An assistant finds code by name: with two declarations it reads, or changes, the wrong one.")
                    .uiFont(size: 12).foregroundColor(palette.textDim)
                let shown = AuditPager.rows(of: duplicates, page: duplicatesPage)
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { duplicate in
                        duplicateRow(duplicate, made: made)
                    }
                }
                AuditPager(count: duplicates.count, page: $duplicatesPage)
            }
        }
    }

    private func duplicateRow(_ duplicate: AuditDuplicateType, made: [String: AuditFinding]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(duplicate.name).uiFont(size: 12, weight: .medium, design: .monospaced).foregroundColor(palette.textBright)
                .lineLimit(1).frame(width: 200, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(duplicate.places.prefix(6), id: \.text) { place in
                    Button(place.text) { openFile(place.path, place.startLine) }.buttonStyle(.plain)
                        .uiFont(size: 11.5, design: .monospaced).foregroundColor(palette.blue).lineLimit(1).truncationMode(.middle)
                }
                if duplicate.places.count > 6 {
                    Text("and \((duplicate.places.count - 6).formatted()) more").uiFont(size: 11).foregroundColor(palette.textDim)
                }
            }
            Spacer(minLength: 8)
            findingButton(key: AuditFindings.readinessKey(type: duplicate.name), made: made) { host.makeFinding(duplicate: duplicate) }
        }
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.border.opacity(0.5)).frame(height: 1) }
    }

    // MARK: Method

    func methodNote(_ readiness: AuditReadiness) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(readiness.method, id: \.self) { line in
                Text(line).uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
            Text("Measured with the run; no assistant is called and no file is written.").uiFont(size: 11).foregroundColor(palette.textDim)
        }
    }
}
