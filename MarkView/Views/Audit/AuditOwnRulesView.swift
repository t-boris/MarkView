import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The person's own rules, the folders a built-in rule does not check, and the assistant's review of them all.
struct AuditOwnRulesView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    let openFile: (String, Int?) -> Void
    @State private var kind = AuditCustomRule.Kind.words
    @State private var title = ""
    @State private var statement = ""
    @State private var folders = ""
    @State private var question = ""
    @State private var opened: Set<String> = []
    @State private var exemptRule = AuditRule.swallowedError
    @State private var exemptPath = ""

    private var own: AuditHost.OwnRules { host.ownRules }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            AuditPanel(title: "Your rules") { rules }
            AuditPanel(title: "Where a built-in rule is not checked") { exceptions }
            AuditPanel(title: "Ask the assistant about the rules") { advice }
        }
        .onAppear { host.loadOwnRules() }
    }

    @ViewBuilder private var rules: some View {
        if own.rules.rules.isEmpty {
            note("No rule of your own yet. Write one below; it is saved in \(AuditCustomRules.fileName) in the project.")
        }
        ForEach(own.rules.rules) { rule in row(rule) }
        Divider()
        Picker("", selection: $kind) {
            Text("In words, checked by the assistant").tag(AuditCustomRule.Kind.words)
            Text("A pattern, checked at once").tag(AuditCustomRule.Kind.pattern)
        }
        .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 420)
        if kind == .pattern { TextField("Name of the rule", text: $title).textFieldStyle(.roundedBorder) }
        TextField(kind == .words ? "For example: every error of an API route is logged" : "Regular expression, for example: console\\.log\\(",
                  text: $statement).textFieldStyle(.roundedBorder)
        TextField("Only in these folders, separated by commas (empty: everywhere)", text: $folders).textFieldStyle(.roundedBorder)
        HStack {
            Button("Add the rule") { add() }.disabled(statement.isEmpty || !patternIsValid)
            Button(own.checking ? "Checking…" : "Check my rules") { host.checkOwnRules() }
                .disabled(own.checking || !own.rules.rules.contains(where: \.enabled))
            if own.checking { ProgressView().controlSize(.small) }
            if !patternIsValid { note("The expression is not valid.") }
        }
        .controlSize(.small)
        if !own.message.isEmpty { note(own.message) }
    }

    @ViewBuilder private func row(_ rule: AuditCustomRule) -> some View {
        let places = own.violations.filter { $0.rule == rule.id }
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Toggle("", isOn: Binding(get: { rule.enabled }, set: { on in
                host.change { rules in
                    if let index = rules.rules.firstIndex(where: { $0.id == rule.id }) { rules.rules[index].enabled = on }
                }
            })).labelsHidden().controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.title).uiFont(size: 12, weight: .semibold).foregroundColor(palette.text)
                if rule.title != rule.statement { note(rule.statement) }
                if !rule.paths.isEmpty { note("Only in " + rule.paths.joined(separator: ", ")) }
            }
            Spacer()
            AuditTag(text: rule.kind == .words ? "by the assistant" : "pattern", color: palette.textDim)
            if own.checked, rule.enabled {
                Button(places.isEmpty ? "No place" : "\(places.count) places") {
                    if opened.remove(rule.id) == nil { opened.insert(rule.id) }
                }
                .buttonStyle(.link).disabled(places.isEmpty)
            }
            if !places.isEmpty { Button("Fix") { host.fixOwnRule(rule) }.controlSize(.small) }
            Button {
                host.change { $0.rules.removeAll { $0.id == rule.id } }
            } label: { Image(systemName: "trash") }
            .buttonStyle(.borderless).help("Delete the rule")
        }
        if opened.contains(rule.id) {
            ForEach(places.prefix(50)) { place in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Button("\(place.path):\(place.line)") { openFile(place.path, place.line) }.buttonStyle(.link)
                    note(place.note)
                }
                .padding(.leading, 28)
            }
        }
    }

    @ViewBuilder private var exceptions: some View {
        ForEach(host.settings.exempt.keys.sorted(), id: \.self) { key in
            ForEach(host.settings.exempt[key] ?? [], id: \.self) { path in
                HStack {
                    note("\(AuditRule(rawValue: key)?.title ?? key): \(path)")
                    Spacer()
                    Button("Check it again") {
                        if let rule = AuditRule(rawValue: key) { host.exempt(rule, path: path, on: false) }
                    }.controlSize(.small)
                }
            }
        }
        HStack {
            Picker("", selection: $exemptRule) {
                ForEach(AuditRule.allCases, id: \.self) { Text($0.title).tag($0) }
            }.labelsHidden().frame(maxWidth: 280)
            TextField("Folder or file, for example src/legacy", text: $exemptPath).textFieldStyle(.roundedBorder)
            Button("Do not check there") {
                host.exempt(exemptRule, path: exemptPath, on: true)
                exemptPath = ""
            }
            .disabled(exemptPath.isEmpty).controlSize(.small)
        }
    }

    @ViewBuilder private var advice: some View {
        note("The assistant reads the rules and the project and says what is missing, what contradicts what and what only makes "
             + "noise. Nothing changes until you take a suggestion.")
        TextField("A question, or empty for a full review", text: $question).textFieldStyle(.roundedBorder)
            .onSubmit { host.askAboutRules(question) }
        HStack {
            Button(own.advising ? "Asking…" : "Ask") { host.askAboutRules(question) }.disabled(own.advising).controlSize(.small)
            if own.advising { ProgressView().controlSize(.small) }
        }
        if !own.answer.isEmpty {
            Text(own.answer).uiFont(size: 12).foregroundColor(palette.text).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(own.suggestions) { suggestion in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    AuditTag(text: label(suggestion.kind), color: palette.textDim)
                    Text(suggestion.title).uiFont(size: 12, weight: .semibold).foregroundColor(palette.text)
                    Spacer()
                    if suggestion.action != .none { Button(label(suggestion)) { host.take(suggestion) }.controlSize(.small) }
                    Button("Dismiss") { host.dismiss(suggestion) }.controlSize(.small)
                }
                note(suggestion.why)
                if !suggestion.statement.isEmpty { note("“\(suggestion.statement)”") }
            }
            .padding(.vertical, 4)
        }
    }

    private func label(_ kind: AuditRuleSuggestion.Kind) -> String {
        switch kind {
        case .missing: return "missing"
        case .contradiction: return "contradiction"
        case .noise: return "noise"
        case .advice: return "advice"
        }
    }

    private func label(_ suggestion: AuditRuleSuggestion) -> String {
        switch suggestion.action {
        case .addWords, .addPattern: return "Add the rule"
        case .turnOff: return "Turn off"
        case .turnOn: return "Turn on"
        case .setLimit: return "Set \(suggestion.warning) / \(suggestion.high)"
        case .rewrite: return "Rewrite"
        case .none: return ""
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
    }

    private var patternIsValid: Bool { kind == .words || statement.isEmpty || (try? NSRegularExpression(pattern: statement)) != nil }

    private func add() {
        let paths = folders.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let name = kind == .words || title.isEmpty ? statement : title
        let rule = AuditCustomRule(title: name, kind: kind, statement: statement, paths: paths)
        host.change { $0.rules.append(rule) }
        title = ""
        statement = ""
        folders = ""
    }
}
