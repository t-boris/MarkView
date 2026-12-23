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
             + "change the project's lint configuration. A tool that is turned on runs with the next audit.")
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
            AuditTable(columns: [.text("File"), .number("Line"), .text(result.tool.title)],
                       rows: result.rows.map { AuditTable.Row(id: $0.id, cells: [$0.path, "\($0.line)", $0.what]) },
                       monospacedFirst: true, open: { id in
                guard let row = result.rows.first(where: { $0.id == id }) else { return }
                openFile(row.path, row.line)
            })
            if result.total > result.rows.count {
                Text("The first \(result.rows.count.formatted()) of \(result.total.formatted()) are shown.")
                    .uiFont(size: 11).foregroundColor(palette.textDim).padding(.top, 6)
            }
        }
    }

    private func row(_ tool: AuditTool, languages: [String]) -> some View {
        let installed = host.toolsInstalled?[tool]
        let applies = tool.applies(to: languages)
        let result = run.tools?.first { $0.tool == tool }
        return GridRow {
            Toggle("Use \(tool.title)", isOn: Binding(get: { host.toolsOn.contains(tool) }, set: { host.set(tool, on: $0) }))
                .labelsHidden().toggleStyle(.checkbox)
                .disabled(installed != true || applies.isEmpty || host.isBusy)
            Text(tool.title).uiFont(size: 12, weight: .semibold).foregroundColor(palette.textBright)
            Text(tool.adds).uiFont(size: 12).foregroundColor(palette.text)
            Text(installed.map { $0 ? "installed" : "not installed" } ?? "looking…").uiFont(size: 11)
                .foregroundColor(installed == true ? palette.green : palette.textDim)
            Text(applies.isEmpty ? "no language of this project" : applies.prefix(4).joined(separator: ", ") + (applies.count > 4 ? "…" : ""))
                .uiFont(size: 12).foregroundColor(applies.isEmpty ? palette.textDim : palette.text)
            Text(lastRun(tool, result: result, installed: installed, applies: !applies.isEmpty))
                .uiFont(size: 12).foregroundColor(result?.state == .failed || result?.state == .timedOut ? palette.red : palette.textDim)
                .lineLimit(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .padding(.vertical, 7)
    }

    /// Which of the ways a tool did not run, or what it gave.
    private func lastRun(_ tool: AuditTool, result: AuditToolResult?, installed: Bool?, applies: Bool) -> String {
        if let result { return result.line }
        if installed == false { return "not installed" }
        if !applies { return "does not apply" }
        return host.toolsOn.contains(tool) ? "on: runs with the next audit" : "off"
    }
}
