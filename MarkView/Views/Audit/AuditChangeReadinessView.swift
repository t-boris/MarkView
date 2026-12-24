import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// AI readiness in the audit of a change (Audit: AI readiness of files and modules, REQ-002): the changed production files
/// with their numbers before and after, and whether the change took a file past what an assistant reads in one go.
struct AuditChangeReadinessView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    let change: AuditChangeRun
    /// Opens a project-relative path at a 1-based line (nil for the top of the file).
    let openFile: (String, Int?) -> Void
    /// Shows the finding with this key in the Findings of the change.
    let showFinding: (String) -> Void
    @State private var page = 0

    var body: some View {
        if let files = change.readiness {
            if files.isEmpty {
                note("The change touches no production source file.")
            } else {
                verdict(files)
                table(files)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("This audit of the change is from before AI readiness was measured.").uiFont(size: 13).foregroundColor(palette.textBright)
                Button("Audit change") { host.startChange() }.controlSize(.large).disabled(host.isBusy)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).uiFont(size: 12).foregroundColor(palette.textDim).padding(.vertical, 3).fixedSize(horizontal: false, vertical: true)
    }

    /// What the change did, in a sentence.
    private func verdict(_ files: [AuditChangedReadiness]) -> some View {
        let introduced = files.filter { $0.origin == .introduced }.count
        let wasThere = files.filter { $0.origin == .preExisting }.count
        let line = introduced > 0
            ? "The change takes \(introduced.formatted()) file\(introduced == 1 ? "" : "s") past a token limit: an assistant reads less of \(introduced == 1 ? "it" : "them") in one go."
            : "The change takes no file past a token limit."
        return VStack(alignment: .leading, spacing: 3) {
            Text(line).uiFont(size: 13, weight: .medium).foregroundColor(introduced > 0 ? palette.red : palette.textBright)
            if wasThere > 0 {
                Text("\(wasThere.formatted()) changed file\(wasThere == 1 ? " was" : "s were") over a limit before and still \(wasThere == 1 ? "is" : "are").")
                    .uiFont(size: 12).foregroundColor(palette.textDim)
            }
        }
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func table(_ files: [AuditChangedReadiness]) -> some View {
        let made = host.readinessFindings
        let shown = Array(AuditPager.rows(of: files, page: page))
        AuditTable(columns: [.text("File"), .number("Tokens before → after"), .number("In this change"), .number("Files to read"), .number("Long functions"),
                             .number("Repeated lines"), .number("Purpose stated"), .number("Test names it"), .number("Finding")],
                   rows: shown.map { row($0, made: made) }, monospacedFirst: true,
                   mark: { path in mark(path, in: shown, made: made) }, open: { path in openFile(path, nil) })
        AuditPager(count: files.count, page: $page)
        let limits = AuditReadinessLimits.tokens
        note("\"introduced\": the change took the file past \(limits.warning.formatted()) or \(limits.high.formatted()) tokens, what an assistant "
             + "reads in one go. \"was there\": over a limit before and after. Tokens are estimated as bytes ÷ 4. The files the change does not "
             + "touch are read from this folder. The + at the end of a row makes a finding of the file's reasons, or shows the one made.")
            .opacity(0.7)
    }

    private func row(_ file: AuditChangedReadiness, made: [String: AuditFinding]) -> AuditTable.Row {
        let before = file.before, after = file.after
        let origin = file.origin
        return AuditTable.Row(
            id: file.path,
            cells: [file.path, Self.pair(before?.tokens, after?.tokens), Self.word(origin),
                    Self.pair(before?.uses, after?.uses), Self.pair(before?.longFunctions, after?.longFunctions),
                    Self.pair(before?.repeatedLines, after?.repeatedLines),
                    Self.pair(before?.purposeStated, after?.purposeStated), Self.pair(before?.testNamesIt, after?.testNamesIt),
                    made[AuditFindings.readinessKey(file: file.path)]?.label ?? ""],
            levels: [1: after?.level(of: .tokens) ?? .ok, 2: origin == .introduced ? .high : origin == .preExisting ? .warning : .ok,
                     3: after?.level(of: .uses) ?? .ok, 4: after?.level(of: .longFunctions) ?? .ok, 5: after?.level(of: .repeatedLines) ?? .ok,
                     6: after?.level(of: .purpose) ?? .ok, 7: after?.level(of: .test) ?? .ok])
    }

    /// Makes a finding of the file as it is after the change, or shows the one that was made.
    private func mark(_ path: String, in shown: [AuditChangedReadiness], made: [String: AuditFinding]) {
        if let finding = made[AuditFindings.readinessKey(file: path)] {
            showFinding(finding.key)
        } else if let after = shown.first(where: { $0.path == path })?.after, let key = host.makeFinding(readiness: after) {
            showFinding(key)
        }
    }

    private static func word(_ origin: AuditChangeOrigin) -> String {
        switch origin {
        case .introduced: return "introduced"
        case .preExisting: return "was there"
        case .improved: return "improved"
        case .unchanged: return "–"
        }
    }

    /// `18,400 → 26,100`, one number where nothing changed, `new 4,300` for an added file.
    private static func pair(_ before: Int?, _ after: Int?) -> String {
        switch (before, after) {
        case let (before?, after?): return before == after ? after.formatted() : "\(before.formatted()) → \(after.formatted())"
        case let (nil, after?): return "new \(after.formatted())"
        case let (before?, nil): return "\(before.formatted()) → gone"
        case (nil, nil): return "–"
        }
    }

    private static func pair(_ before: Bool?, _ after: Bool?) -> String {
        func word(_ value: Bool) -> String { value ? "yes" : "no" }
        switch (before, after) {
        case let (before?, after?): return before == after ? word(after) : "\(word(before)) → \(word(after))"
        case let (nil, after?): return word(after)
        case let (before?, nil): return word(before)
        case (nil, nil): return "–"
        }
    }
}
