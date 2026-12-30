import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Under the table of rules: the folders a built-in rule does not check, and the assistant's review of all the rules.
struct AuditRuleReviewView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    @State private var question = ""
    @State private var exemptRule = AuditRule.swallowedError
    @State private var exemptPath = ""

    private var own: AuditHost.OwnRules { host.ownRules }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            AuditPanel(title: "Where a built-in rule is not checked") { exceptions }
            AuditPanel(title: "Ask the assistant about the rules") { advice }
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
}
