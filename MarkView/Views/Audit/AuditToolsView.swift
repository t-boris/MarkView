import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The Tools section of the Audit tab (Project Audit, REQ-008): the analysis tools MarkView knows, whether each is on this
/// Mac and applies to the project, the switch that adds it to the next run, and what it gave in the last one.
struct AuditToolsView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    let run: AuditRun
    let openFile: (String, Int?) -> Void

    var body: some View {
        let languages = run.productionLanguages
        Text("Tools already installed on this Mac can add their results to a run. They are optional: MarkView installs nothing and does not "
             + "change the project's lint configuration. A tool that is turned on runs with the next audit, where the project has it set up, "
             + "and what it finds joins the problems of the audit: it counts, and is ignored, planned and fixed like the others.")
            .uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.bgSidebar)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
            .cornerRadius(6)
            .onAppear { host.lookForTools() }

        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 0) {
            GridRow {
                ForEach(["Use", "Tool", "What it adds", "Installed", "Applies to", "Last run"], id: \.self) { title in
                    Text(title).uiFont(size: 11).foregroundColor(palette.textDim).padding(.vertical, 6)
                }
            }
            ForEach(AuditTool.allCases, id: \.self) { tool in
                Divider().background(palette.border)
                row(tool, languages: languages)
            }
        }
        .padding(.top, 12)

        ForEach((run.tools ?? []).filter { $0.state == .ran && !$0.rows.isEmpty }) { result in
            Text("\(result.tool.title.uppercased()) · \(result.summary.uppercased())").uiFont(size: 10, weight: .semibold)
                .foregroundColor(palette.textDim).padding(.top, 18).padding(.bottom, 6)
            // Two reports of one line may read the same: a row is told apart by its place in the list.
            let shown = Array(result.rows.prefix(Self.shownRows))
            AuditTable(columns: [.text("File"), .number("Line"), .text(result.tool.title)],
                       rows: shown.enumerated().map { AuditTable.Row(id: "\($0.offset)", cells: [$0.element.path, "\($0.element.line)", $0.element.what]) },
                       monospacedFirst: true, open: { id in
                guard let index = Int(id), shown.indices.contains(index) else { return }
                openFile(shown[index].path, shown[index].line)
            })
            if result.total > shown.count {
                Text("The first \(shown.count.formatted()) of \(result.total.formatted()) are shown here; the Problems list has "
                     + (result.total > result.rows.count ? "the first \(result.rows.count.formatted())." : "them all."))
                    .uiFont(size: 11).foregroundColor(palette.textDim).padding(.top, 6)
            }
        }
    }

    /// How many rows of a tool the section draws; all of them are among the problems.
    private static let shownRows = 500

    private func row(_ tool: AuditTool, languages: [String]) -> some View {
        let installed = host.toolsInstalled?[tool]
        let applies = tool.applies(to: languages)
        let plan = host.toolPlans[tool]
        let result = run.tools?.first { $0.tool == tool }
        let on = host.toolsOn.contains(tool)
        let usable = installed == true && !applies.isEmpty && plan?.folders.isEmpty == false
        return GridRow {
            // A tool that is on can always be turned off, also after it was removed from this Mac.
            Toggle("Use \(tool.title)", isOn: Binding(get: { on }, set: { host.set(tool, on: $0) }))
                .labelsHidden().toggleStyle(.checkbox)
                .disabled(host.isBusy || !(usable || on))
            Text(tool.title).uiFont(size: 12, weight: .semibold).foregroundColor(palette.textBright)
            Text(tool.adds).uiFont(size: 12).foregroundColor(palette.text)
            installedCell(tool, installed: installed)
            Text(appliesTo(applies, plan: plan))
                .uiFont(size: 12).foregroundColor(applies.isEmpty || plan?.folders.isEmpty == true ? palette.textDim : palette.text)
                .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            Text(lastRun(tool, result: result, installed: installed, applies: !applies.isEmpty, plan: plan))
                .uiFont(size: 12).foregroundColor(result?.state == .failed || result?.state == .timedOut ? palette.red : palette.textDim)
                .lineLimit(4).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .padding(.vertical, 7)
    }

    /// Whether the tool is on this Mac; for one that is not, the command that puts it there, to copy.
    @ViewBuilder
    private func installedCell(_ tool: AuditTool, installed: Bool?) -> some View {
        if installed == false {
            VStack(alignment: .leading, spacing: 3) {
                Text("not installed").uiFont(size: 11).foregroundColor(palette.textDim)
                HStack(spacing: 6) {
                    Text(tool.install).uiFont(size: 11, design: .monospaced).foregroundColor(palette.text).textSelection(.enabled)
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(tool.install, forType: .string)
                    }
                    .controlSize(.mini).help("Copy the command; run it in a terminal, then open this section again")
                }
            }
        } else {
            Text(installed == true ? "installed" : "looking…").uiFont(size: 11)
                .foregroundColor(installed == true ? palette.green : palette.textDim)
        }
    }

    /// The languages the tool reads here and, when it does not run in the project folder, where it runs.
    private func appliesTo(_ applies: [String], plan: AuditToolPlan?) -> String {
        guard !applies.isEmpty else { return "no language of this project" }
        let languages = applies.prefix(4).joined(separator: ", ") + (applies.count > 4 ? "…" : "")
        guard let plan else { return languages }
        if plan.folders.isEmpty { return plan.note }
        return plan.folders == [""] ? languages : "\(languages) · in \(plan.places)"
    }

    /// Which of the ways a tool did not run, or what it gave.
    private func lastRun(_ tool: AuditTool, result: AuditToolResult?, installed: Bool?, applies: Bool, plan: AuditToolPlan?) -> String {
        if let result { return result.line }
        if installed == false { return "not installed" }
        if !applies { return "does not apply" }
        if plan?.folders.isEmpty == true { return "nothing to run on" }
        return host.toolsOn.contains(tool) ? "on: runs with the next audit" : "off"
    }
}
