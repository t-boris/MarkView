import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The rules the person wrote for this project, as the last group of the table of rules: the same switch, what the rule
/// says, how it is checked and how many places break it now, with Edit and Delete at the end of the row.
extension AuditRulesView {
    @ViewBuilder
    var projectRules: some View {
        let own = host.ownRules
        GridRow {
            HStack(spacing: 8) {
                AuditTag(text: "Project rules", color: palette.accent)
                if own.checking {
                    ProgressView().controlSize(.small)
                    dim("Checking…")
                } else if let date = own.checkedAt {
                    dim("Checked " + date.formatted(Calendar.current.isDateInToday(date)
                                                    ? .dateTime.hour().minute() : .dateTime.month().day().hour().minute()))
                }
                Spacer()
                Button("Check") { host.checkOwnRules() }
                    .disabled(own.checking || !own.rules.rules.contains(where: \.enabled))
                    .help("Looks for every pattern and has the assistant check the rules written in words. A full check of the project does the same.")
                Button { editing = .new } label: { Label("Add a rule…", systemImage: "plus") }
                    .help("Write a rule of this project: a pattern the audit looks for itself, or a sentence the assistant checks")
            }
            .controlSize(.small).gridCellColumns(Self.columns)
        }
        .padding(.top, 12).padding(.bottom, 4)
        if own.rules.rules.isEmpty {
            GridRow {
                dim("No rule of this project yet. A rule is a pattern the audit looks for itself, or a sentence the assistant checks; "
                    + "it is saved in \(AuditCustomRules.fileName) in the project and checked with the built-in rules.")
                    .gridCellColumns(Self.columns).padding(.vertical, 6)
            }
        }
        ForEach(own.rules.rules) { rule in
            Divider().background(palette.border)
            projectRow(rule, places: own.places(of: rule))
        }
        if !own.message.isEmpty {
            GridRow { dim(own.message).gridCellColumns(Self.columns).padding(.vertical, 4) }
        }
    }

    @ViewBuilder
    private func projectRow(_ rule: AuditCustomRule, places: [AuditCustomViolation]?) -> some View {
        let named = rule.title != rule.statement
        GridRow {
            Toggle("Check \(rule.title)", isOn: Binding(get: { rule.enabled }, set: { on in
                host.change { rules in
                    if let index = rules.rules.firstIndex(where: { $0.id == rule.id }) { rules.rules[index].enabled = on }
                }
            }))
            .labelsHidden().toggleStyle(.switch).controlSize(.mini)
            VStack(alignment: .leading, spacing: 2) {
                if named {
                    Text(rule.title).uiFont(size: 12, weight: .medium).foregroundColor(rule.enabled ? palette.textBright : palette.textDim)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 240, alignment: .leading)
                } else {
                    said(rule, size: 12, color: rule.enabled ? palette.textBright : palette.textDim)
                }
                dim((rule.kind == .words ? "In words, checked by the assistant" : "Pattern, looked for in every line")
                    + (rule.paths.isEmpty ? "" : " · only in " + rule.paths.joined(separator: ", ")))
            }
            // A rule with no name of its own is its sentence: it takes the room of the name and of the reason.
            .gridCellColumns(named ? 1 : 2)
            if named { said(rule, size: 11.5, color: palette.textDim).frame(maxWidth: 440, alignment: .leading) }
            Text("none allowed").uiFont(size: 12).foregroundColor(palette.textDim)
            standing(of: rule, places: places)
            open(rule, places: places)
            Text("·").uiFont(size: 12).foregroundColor(palette.textDim)
            HStack(spacing: 6) {
                if rule.enabled, let places, !places.isEmpty {
                    Button("Fix") { host.fixOwnRule(rule) }.controlSize(.small)
                        .help("Send these places to the assistant terminal to fix")
                }
                Button { editing = .rule(rule) } label: { Image(systemName: "pencil") }
                    .buttonStyle(.borderless).help("Edit the rule").accessibilityLabel("Edit \(rule.title)")
                Button {
                    host.change { $0.rules.removeAll { $0.id == rule.id } }
                } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).help("Delete the rule").accessibilityLabel("Delete \(rule.title)")
            }
            .gridColumnAlignment(.trailing)
        }
        .padding(.vertical, 6)
        if rule.enabled, openedRules.contains(rule.id), let places, !places.isEmpty {
            GridRow { list(places).gridCellColumns(Self.columns).padding(.leading, 44).padding(.bottom, 8) }
        }
    }

    /// What the rule says: a sentence, or an expression in the letters of code.
    private func said(_ rule: AuditCustomRule, size: CGFloat, color: Color) -> some View {
        Text(rule.statement).uiFont(size: size, weight: size >= 12 ? .medium : .regular, design: rule.kind == .pattern ? .monospaced : .default)
            .foregroundColor(color).lineLimit(3).fixedSize(horizontal: false, vertical: true)
    }

    /// Whether the rule was looked at as it is written now.
    @ViewBuilder
    private func standing(of rule: AuditCustomRule, places: [AuditCustomViolation]?) -> some View {
        if !rule.enabled {
            Text("·").uiFont(size: 12).foregroundColor(palette.textDim)
        } else if places == nil {
            let waits = rule.kind == .words ? "not checked yet" : "being looked for"
            Text(host.ownRules.checking ? "being checked" : waits).uiFont(size: 12).foregroundColor(palette.yellow)
                .help(rule.kind == .words ? "The assistant checks it with a full check of the project, or with Check"
                                          : "The audit looks for a pattern by itself")
        } else if places?.count == AuditCustomRules.limit {
            Text("too wide").uiFont(size: 12).foregroundColor(palette.yellow)
                .help("The rule reports no more than \(AuditCustomRules.limit) places: one that finds so many is too wide")
        } else {
            Text("checked").uiFont(size: 12).foregroundColor(palette.text)
        }
    }

    /// How many places break the rule; pressing it lists them under the row.
    @ViewBuilder
    private func open(_ rule: AuditCustomRule, places: [AuditCustomViolation]?) -> some View {
        if rule.enabled, let places {
            Button(places.count.formatted()) {
                if openedRules.remove(rule.id) == nil { openedRules.insert(rule.id) }
            }
            .buttonStyle(.plain).uiFont(size: 12, weight: .medium).monospacedDigit()
            .foregroundColor(places.isEmpty ? palette.textDim : palette.accent)
            .disabled(places.isEmpty).help(openedRules.contains(rule.id) ? "Hide these places" : "Show these places")
            .accessibilityLabel("\(places.count.formatted()) \(places.count == 1 ? "place breaks" : "places break") \(rule.title)")
        } else {
            Text("·").uiFont(size: 12).foregroundColor(palette.textDim)
        }
    }

    private func list(_ places: [AuditCustomViolation]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(places.prefix(Self.listed)) { place in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Button("\(place.path):\(place.line)") { openFile(place.path, place.line) }.buttonStyle(.link)
                        .uiFont(size: 11, design: .monospaced)
                    dim(place.note)
                }
            }
            if places.count > Self.listed { dim("and \((places.count - Self.listed).formatted()) more; Fix sends them all") }
        }
    }

    private func dim(_ text: String) -> some View {
        Text(text).uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
    }

    /// The places listed under a rule before "and N more".
    private static var listed: Int { 50 }
}
