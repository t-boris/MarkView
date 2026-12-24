import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// One file of the AI readiness table: its numbers, and, opened, every reason with what to do and when it is done.
struct AuditReadinessRow: View {
    /// What a row can do.
    struct Actions {
        let toggle: () -> Void
        /// Opens the file in an editor tab.
        let open: () -> Void
        let makeFinding: () -> Void
        /// Shows the finding with this key where it takes its choices.
        let showFinding: (String) -> Void
    }

    @Environment(\.palette) private var palette
    let file: AuditFileReadiness
    let functionLength: Int
    /// The finding the person made of this file, if any.
    let finding: AuditFinding?
    let isOpen: Bool
    let actions: Actions

    private static let widths: [CGFloat] = [64, 84, 96, 96, 96, 86]
    private static let titles = ["Tokens", "Files to read", "Long functions", "Repeated lines", "Purpose stated", "Test names it"]
    private static let findingWidth: CGFloat = 104

    /// The titles above the rows.
    static var header: some View { Header() }

    private struct Header: View {
        @Environment(\.palette) private var palette

        var body: some View {
            HStack(spacing: 10) {
                Text("File").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 22)
                ForEach(Array(AuditReadinessRow.titles.enumerated()), id: \.offset) { index, title in
                    Text(title).frame(width: AuditReadinessRow.widths[index], alignment: index < 4 ? .trailing : .leading)
                }
                Text("Finding").frame(width: AuditReadinessRow.findingWidth, alignment: .leading)
            }
            .uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .overlay(alignment: .bottom) { Rectangle().fill(palette.border).frame(height: 1) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                name
                number(file.tokens.formatted(), .tokens, 0)
                number(file.uses.map { $0.formatted() } ?? "–", .uses, 1)
                number(file.longFunctions.map { $0.formatted() } ?? "–", .longFunctions, 2)
                number(file.repeatedLines.formatted(), .repeatedLines, 3)
                word(file.purposeStated, 4)
                word(file.testNamesIt, 5)
                findingCell
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            if isOpen { details }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(palette.border.opacity(0.5)).frame(height: 1) }
    }

    /// The disclosure of the reasons, and the path, which opens the file.
    private var name: some View {
        HStack(spacing: 6) {
            Button(action: actions.toggle) {
                Image(systemName: isOpen ? "chevron.down" : "chevron.right").uiFont(size: 10).foregroundColor(palette.textDim)
                    .frame(width: 16, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Reasons and what to do").accessibilityLabel("Reasons of \(file.path)")
            Button(action: actions.open) {
                Text(file.path).uiFont(size: 12, design: .monospaced).foregroundColor(palette.blue).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Open the file")
        }
    }

    private func number(_ text: String, _ kind: AuditReadinessReason.Kind, _ column: Int) -> some View {
        let level = file.level(of: kind)
        return Text(text).uiFont(size: 12, weight: level == .high ? .semibold : .regular).monospacedDigit()
            .foregroundColor(level == .ok ? palette.text : palette.color(of: level))
            .frame(width: Self.widths[column], alignment: .trailing)
    }

    private func word(_ yes: Bool, _ column: Int) -> some View {
        Text(yes ? "yes" : "no").uiFont(size: 12).foregroundColor(yes ? palette.textDim : palette.yellow)
            .frame(width: Self.widths[column], alignment: .leading)
    }

    @ViewBuilder
    private var findingCell: some View {
        Group {
            if let finding {
                Button(finding.gone ? "\(finding.label) gone" : finding.label) { actions.showFinding(finding.key) }.buttonStyle(.plain)
                    .uiFont(size: 11, weight: .medium).foregroundColor(finding.gone ? palette.green : palette.accent)
                    .help("Show the finding: keep it in the report, record it, or fix it with an assistant")
            } else if file.hasReason {
                Button("Make a finding", action: actions.makeFinding).buttonStyle(.plain)
                    .uiFont(size: 11).foregroundColor(palette.accent)
                    .help("Make a finding of this file's reasons").accessibilityLabel("Make a finding: \(file.path)")
            } else {
                Text("no reason").uiFont(size: 11).foregroundColor(palette.textDim)
            }
        }
        .lineLimit(1).frame(width: Self.findingWidth, alignment: .leading)
    }

    // MARK: Reasons

    private var details: some View {
        let reasons = file.reasons(functionLength: functionLength)
        return VStack(alignment: .leading, spacing: 8) {
            if reasons.isEmpty {
                Text("Nothing here makes the file expensive for an assistant.").uiFont(size: 12).foregroundColor(palette.text)
            } else {
                label("Reasons")
                ForEach(reasons) { reason in
                    HStack(alignment: .top, spacing: 7) {
                        Circle().fill(palette.color(of: reason.level)).frame(width: 7, height: 7).padding(.top, 5)
                        Text(reason.text).uiFont(size: 12).foregroundColor(palette.textBright).fixedSize(horizontal: false, vertical: true)
                    }
                }
                label("Recommendation")
                ForEach(recommendations(reasons), id: \.self) { line in
                    Text(line).uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
                }
                label("Done when")
                Text(reasons.map(\.goal).joined(separator: "; ")).uiFont(size: 12).foregroundColor(palette.text)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if let usedBy = file.usedBy, usedBy > 0 {
                Text("\(usedBy.formatted()) file\(usedBy == 1 ? " uses" : "s use") it: a change here can break them.")
                    .uiFont(size: 11).foregroundColor(palette.textDim)
            }
            buttons
        }
        .padding(.leading, 30).padding(.trailing, 12).padding(.top, 4).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bgInput.opacity(0.5))
    }

    private func recommendations(_ reasons: [AuditReadinessReason]) -> [String] {
        var lines: [String] = []
        for reason in reasons where !lines.contains(reason.recommendation) { lines.append(reason.recommendation) }
        return lines
    }

    private func label(_ text: String) -> some View {
        Text(text.uppercased()).uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if let finding {
                AuditTag(text: "\(finding.label) · measured · \(Self.state(of: finding))", color: palette.blue)
                Button("Show the finding") { actions.showFinding(finding.key) }.controlSize(.small)
                    .help("Keep it in the report, record it as a bug or a feature, or fix it with an assistant")
            } else if file.hasReason {
                Button("Make a finding", action: actions.makeFinding).controlSize(.small)
            }
            Button("Open the file", action: actions.open).controlSize(.small)
        }
        .padding(.top, 2)
    }

    /// What the person decided for the finding, in a word.
    static func state(of finding: AuditFinding) -> String {
        if finding.gone { return "gone" }
        switch finding.decision {
        case .undecided: return "undecided"
        case .kept: return "kept in the report"
        case .recorded(let kind, let id, _): return "recorded as \(kind.rawValue) \(id)"
        case .sent(let assistant): return "sent to \(assistant)"
        }
    }
}
