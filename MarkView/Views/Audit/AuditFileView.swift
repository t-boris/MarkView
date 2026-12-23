import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// One file as the audit read it, with a mark on every line a rule points at (Project Audit, REQ-014).
struct AuditFileView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    let path: String
    /// The line to bring into view.
    let line: Int?
    let back: () -> Void
    let openInEditor: (String, Int?) -> Void

    private static let limit = 4000

    var body: some View {
        let problems = host.problems.filter { $0.path == path }
        let marks = Dictionary(grouping: problems.filter { $0.line > 0 }, by: \.line)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button { back() } label: { Label("Back", systemImage: "chevron.left") }.controlSize(.small)
                Text(path).uiFont(size: 12, design: .monospaced).foregroundColor(palette.textBright).lineLimit(1).truncationMode(.middle)
                AuditTag(text: host.components.name(of: host.components.component(of: path) ?? ""), color: palette.blue)
                Text("\(problems.count) \(problems.count == 1 ? "problem" : "problems")").uiFont(size: 11).foregroundColor(palette.textDim)
                Spacer()
                Button("Add all to plan") { host.addToPlan(Set(problems.map(\.key))) }.controlSize(.small).disabled(problems.isEmpty)
                Button("Ignore this file") {
                    host.ignore(path: path)
                    back()
                }
                .controlSize(.small)
                Button("Open in editor") { openInEditor(path, line) }.controlSize(.small)
            }
            let whole = problems.filter { $0.line <= 0 }
            if !whole.isEmpty {
                AuditPanel(title: "The file as a whole") {
                    ForEach(whole) { problem in
                        HStack(spacing: 7) {
                            Circle().fill(palette.color(of: problem.level)).frame(width: 7, height: 7)
                            Text(problem.title).uiFont(size: 12).foregroundColor(palette.textBright)
                            Text(problem.rule.why).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1)
                        }
                    }
                }
            }
            if let text = host.source(of: path) {
                source(text, marks: marks)
            } else {
                AuditPanel(title: "") {
                    Text("The file cannot be read any more. It may have been moved or deleted since the last check.")
                        .uiFont(size: 12).foregroundColor(palette.text)
                }
            }
        }
    }

    private func source(_ text: String, marks: [Int: [AuditProblem]]) -> some View {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(Self.limit)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, content in
                        let number = index + 1
                        let here = marks[number] ?? []
                        let level = here.map(\.level).max()
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(alignment: .top, spacing: 0) {
                                Rectangle().fill(level.map { palette.color(of: $0) } ?? .clear).frame(width: 3)
                                Text("\(number)").uiFont(size: 11, design: .monospaced).foregroundColor(palette.textDim)
                                    .frame(width: 46, alignment: .trailing).padding(.trailing, 10)
                                Text(content.isEmpty ? " " : String(content)).uiFont(size: 12, design: .monospaced)
                                    .foregroundColor(palette.text).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                                Spacer(minLength: 0)
                            }
                            .background(level.map { palette.color(of: $0).opacity(number == line ? 0.22 : 0.10) } ?? .clear)
                            ForEach(here) { problem in mark(problem) }
                        }
                        .id(number)
                    }
                    if text.split(separator: "\n", omittingEmptySubsequences: false).count > Self.limit {
                        Text("The first \(Self.limit.formatted()) lines are shown.").uiFont(size: 11).foregroundColor(palette.textDim).padding(8)
                    }
                }
                .padding(.vertical, 6)
            }
            .frame(maxWidth: .infinity, minHeight: 420, maxHeight: 640)
            .background(palette.bgSidebar)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border, lineWidth: 1))
            .cornerRadius(8)
            .onAppear {
                if let line { proxy.scrollTo(max(1, line - 4), anchor: .top) }
            }
        }
    }

    /// The note under a marked line: what the rule found and what can be done about it.
    private func mark(_ problem: AuditProblem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill").uiFont(size: 11).foregroundColor(palette.color(of: problem.level))
            Text(problem.title).uiFont(size: 11.5, weight: .medium).foregroundColor(palette.textBright).lineLimit(1)
            AuditTag(text: problem.group.title, color: palette.color(of: problem.group))
            Text(problem.rule.why).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1)
            Spacer(minLength: 8)
            Button("Ignore") { host.ignore([problem.key]) }.controlSize(.mini)
            Button(host.plan.problemKeys.contains(problem.key) ? "In the plan" : "Add to plan") { host.addToPlan([problem.key]) }
                .controlSize(.mini).disabled(host.plan.problemKeys.contains(problem.key))
        }
        .padding(.leading, 59).padding(.trailing, 10).padding(.vertical, 4)
        .background(palette.bgInput)
    }
}
