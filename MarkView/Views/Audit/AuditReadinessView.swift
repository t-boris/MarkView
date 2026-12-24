import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the AI readiness section is narrowed to. The Components screen sets the component before it opens the section.
struct AuditReadinessFilter: Equatable {
    /// A component's id, or nil for the whole project.
    var component: String?
    /// Only the files with this reason.
    var reason: AuditReadinessReason.Kind?
    /// Only the files with a reason past its high limit.
    var hardOnly = false

    func allows(_ file: AuditFileReadiness) -> Bool {
        (!hardOnly || file.isHard) && (reason.map { file.level(of: $0) > .ok } ?? true)
    }
}

/// The AI readiness section of the Audit tab (Audit: AI readiness of files and modules, REQ-002 to REQ-004): how many
/// files are hard for an assistant and where to start, what the project gives an assistant before it reads code, and the
/// files that cost an assistant most, worst first, each with its reasons, what to do and the finding made of it.
struct AuditReadinessView: View {
    @Environment(\.palette) var palette
    @ObservedObject var host: AuditHost
    let run: AuditRun
    @Binding var filter: AuditReadinessFilter
    /// Opens a project-relative path at a 1-based line (nil for the top of the file) in an editor tab.
    let openFile: (String, Int?) -> Void
    /// Shows a finding in the Assistant review, where it takes its three choices.
    let showFinding: (String) -> Void
    @State private var page = 0
    @State var duplicatesPage = 0
    @State private var expanded: Set<String> = []

    var body: some View {
        if let readiness = run.readiness {
            measured(readiness)
        } else {
            AuditPanel(title: "AI readiness") {
                Text("This run is from before AI readiness was measured.").uiFont(size: 13).foregroundColor(palette.textBright)
                Text("Nothing is shown instead of empty numbers. A new run measures every file again; no assistant is called.")
                    .uiFont(size: 12).foregroundColor(palette.textDim)
                Button("Run the audit again") { host.start() }.controlSize(.large).keyboardShortcut(.defaultAction).disabled(host.isBusy)
            }
        }
    }

    /// Everything a redraw needs is worked out here once, not by a card or a row.
    private func measured(_ readiness: AuditReadiness) -> some View {
        let inScope = scope
        let scoped = inScope.map { accepts in readiness.files.filter { accepts($0.path) } } ?? readiness.files
        let listed = scoped.filter(filter.allows)
        let totals = readiness.totals(inScope: inScope)
        let made = host.readinessFindings
        return VStack(alignment: .leading, spacing: 12) {
            verdict(totals, worst: scoped.first { $0.hasReason })
            cards(totals, duplicates: readiness.duplicates(inScope: inScope))
            if filter.component == nil { projectPanel(readiness.project, made: made) }
            AuditPanel(title: "Files that cost an assistant most (worst first: by the number and level of reasons)") {
                chips(scoped)
                rows(listed, functionLength: readiness.functionLength, made: made)
            }
            duplicatesPanel(readiness.duplicates(inScope: inScope), made: made)
            methodNote(readiness)
        }
        .onChange(of: filter) { _ in page = 0 }
    }

    /// The files of the chosen component, or nil for the whole project.
    private var scope: ((String) -> Bool)? {
        guard let component = filter.component else { return nil }
        let components = host.components
        return { components.component(of: $0) == component }
    }

    // MARK: Verdict and cards

    private func verdict(_ totals: AuditReadinessTotals, worst: AuditFileReadiness?) -> some View {
        AuditPanel(title: "") {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(totals.hard.formatted()).uiFont(size: 26, weight: .semibold).monospacedDigit()
                    .foregroundColor(totals.hard == 0 ? palette.green : palette.red)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verdictLine(totals)).uiFont(size: 13, weight: .medium).foregroundColor(palette.textBright)
                        .fixedSize(horizontal: false, vertical: true)
                    if let worst {
                        HStack(spacing: 5) {
                            Text("Start with").uiFont(size: 12).foregroundColor(palette.textDim)
                            Button(worst.path) { start(with: worst.path) }.buttonStyle(.plain)
                                .uiFont(size: 12, design: .monospaced).foregroundColor(palette.accent).lineLimit(1).truncationMode(.middle)
                                .help("Show its reasons and what to do")
                        }
                    }
                }
                Spacer(minLength: 8)
                componentMenu
            }
        }
    }

    private func verdictLine(_ totals: AuditReadinessTotals) -> String {
        let place = filter.component.map { "\(host.components.name(of: $0)): " } ?? ""
        let files = "\(totals.files.formatted()) production file\(totals.files == 1 ? "" : "s")"
        if totals.hard == 0 { return "\(place)none of \(files) is hard for an assistant: no reason is past its high limit." }
        return "\(place)of \(files) \(totals.hard == 1 ? "is" : "are") hard for an assistant: at least one reason past its high limit."
    }

    /// Module scope: the section shows the files of one component.
    private var componentMenu: some View {
        Menu {
            Button("Whole project") { filter.component = nil }
            Divider()
            ForEach(host.components.components) { component in
                Button(component.name) { filter.component = component.id }
            }
        } label: {
            Text(filter.component.map { "Component: " + host.components.name(of: $0) } ?? "Component: all").uiFont(size: 11)
        }
        .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Component shown")
    }

    private func cards(_ totals: AuditReadinessTotals, duplicates: [AuditDuplicateType]) -> some View {
        let limits = AuditReadinessLimits.tokens
        let names = duplicates.prefix(3).map(\.name).joined(separator: ", ") + (duplicates.count > 3 ? "…" : "")
        return HStack(alignment: .top, spacing: 10) {
            card("Files too large to read in one go", totals.tooLarge, level: .high, reason: .tokens,
                 detail: "over \(limits.high.formatted()) tokens · \(totals.large.formatted()) more over \(limits.warning.formatted())")
            card("Files with no stated purpose", totals.noPurpose, level: .warning, reason: .purpose,
                 detail: "of \(totals.files.formatted()) production files")
            card("Files no test names", totals.noTest, level: .warning, reason: .test, detail: "an assistant cannot check its change")
            card("Type names declared more than once", totals.duplicateNames, level: .warning, reason: .duplicateType,
                 detail: names.isEmpty ? "every type name is unique" : names)
        }
    }

    /// A card narrows the table to the files with its reason.
    private func card(_ title: String, _ value: Int, level: AuditLevel, reason: AuditReadinessReason.Kind, detail: String) -> some View {
        Button { filter.reason = filter.reason == reason ? nil : reason } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text(value.formatted()).uiFont(size: 22, weight: .semibold).monospacedDigit()
                    .foregroundColor(value == 0 ? palette.textBright : palette.color(of: level))
                Text(detail).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
            .background(filter.reason == reason ? palette.bgActive : palette.bgSidebar)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
            .cornerRadius(6).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Show only these files in the table")
    }

    // MARK: The table

    private func chips(_ scoped: [AuditFileReadiness]) -> some View {
        HStack(spacing: 6) {
            chip("All \(scoped.count.formatted())", on: filter.reason == nil && !filter.hardOnly) {
                filter.reason = nil
                filter.hardOnly = false
            }
            chip("Hard only", on: filter.hardOnly) { filter.hardOnly.toggle() }
            ForEach(AuditReadinessReason.Kind.allCases, id: \.self) { kind in
                chip(Self.title(of: kind), on: filter.reason == kind) { filter.reason = filter.reason == kind ? nil : kind }
            }
            Spacer()
        }
    }

    static func title(of kind: AuditReadinessReason.Kind) -> String {
        switch kind {
        case .tokens: return "Large"
        case .uses: return "Many files to read"
        case .longFunctions: return "Long functions"
        case .repeatedLines: return "Repeated lines"
        case .purpose: return "No purpose"
        case .test: return "No test"
        case .duplicateType: return "Duplicate name"
        }
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).uiFont(size: 11, weight: on ? .semibold : .regular).foregroundColor(on ? palette.textBright : palette.text)
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(on ? palette.bgActive : palette.bgInput).cornerRadius(11)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func rows(_ listed: [AuditFileReadiness], functionLength: Int, made: [String: AuditFinding]) -> some View {
        if listed.isEmpty {
            Text("No file matches this choice.").uiFont(size: 13).foregroundColor(palette.text).padding(.vertical, 12)
        } else {
            let shown = AuditPager.rows(of: listed, page: page)
            LazyVStack(alignment: .leading, spacing: 0) {
                AuditReadinessRow.header
                ForEach(shown) { file in
                    AuditReadinessRow(file: file, functionLength: functionLength, finding: made[AuditFindings.readinessKey(file: file.path)],
                                      isOpen: expanded.contains(file.path),
                                      actions: AuditReadinessRow.Actions(
                                          toggle: { toggle(file.path) }, open: { openFile(file.path, nil) },
                                          makeFinding: { host.makeFinding(readiness: file) }, showFinding: showFinding))
                }
            }
            AuditPager(count: listed.count, page: $page)
        }
    }

    /// Shows the worst file at the top of the unfiltered table with its reasons open.
    private func start(with path: String) {
        filter.reason = nil
        filter.hardOnly = false
        page = 0
        expanded.insert(path)
    }

    private func toggle(_ path: String) {
        if expanded.contains(path) { expanded.remove(path) } else { expanded.insert(path) }
    }
}
