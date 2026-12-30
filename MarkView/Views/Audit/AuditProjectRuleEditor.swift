import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The sheet that writes a rule of the project or changes one: its kind, its name, what it says and where it looks.
struct AuditProjectRuleEditor: View {
    /// What the sheet is opened for.
    enum Subject: Identifiable, Equatable {
        case new
        case rule(AuditCustomRule)

        var id: String {
            switch self {
            case .new: return ""
            case .rule(let rule): return rule.id
            }
        }
    }

    @Environment(\.palette) private var palette
    private let subject: Subject
    private let save: (AuditCustomRule) -> Void
    private let close: () -> Void
    @State private var kind: AuditCustomRule.Kind
    @State private var name: String
    @State private var statement: String
    @State private var folders: String

    init(subject: Subject, save: @escaping (AuditCustomRule) -> Void, close: @escaping () -> Void) {
        self.subject = subject
        self.save = save
        self.close = close
        var rule: AuditCustomRule?
        if case .rule(let edited) = subject { rule = edited }
        _kind = State(initialValue: rule?.kind ?? .words)
        // A rule with no name of its own is called by what it says.
        _name = State(initialValue: rule.map { $0.title == $0.statement ? "" : $0.title } ?? "")
        _statement = State(initialValue: rule?.statement ?? "")
        _folders = State(initialValue: rule?.paths.joined(separator: ", ") ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(subject == .new ? "New project rule" : "Edit the project rule")
                    .uiFont(size: 16, weight: .semibold).foregroundColor(palette.textBright)
                note("Saved in \(AuditCustomRules.fileName) in the project folder, so it is committed with the code. "
                     + "A rule that is on is checked with every check of the project.")
            }
            .padding(16)
            Divider().background(palette.border)
            VStack(alignment: .leading, spacing: 12) {
                Picker("", selection: $kind) {
                    Text("In words").tag(AuditCustomRule.Kind.words)
                    Text("A pattern").tag(AuditCustomRule.Kind.pattern)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                note(kind == .words
                     ? "A sentence the assistant reads the code for, with a full check and with Check."
                     : "A regular expression. The audit looks for it in every line of the code at once, with no assistant call; "
                       + "every line it matches breaks the rule.")
                field("Name", hint: "Optional: a short name for the table") {
                    TextField("", text: $name).textFieldStyle(.roundedBorder)
                }
                field(kind == .words ? "The rule" : "Regular expression",
                      hint: kind == .words ? "For example: every error of an API route is logged" : #"For example: console\.log\("#) {
                    TextField("", text: $statement, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...4)
                        .font(kind == .pattern ? .system(size: 12, design: .monospaced) : nil)
                }
                if !patternIsValid {
                    Text("The expression is not valid.").uiFont(size: 11).foregroundColor(palette.red)
                }
                field("Only in", hint: "Folders or files, separated by commas. Empty: everywhere") {
                    TextField("", text: $folders).textFieldStyle(.roundedBorder)
                }
            }
            .padding(16)
            Divider().background(palette.border)
            HStack {
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button(subject == .new ? "Add the rule" : "Save") {
                    save(written)
                    close()
                }
                .keyboardShortcut(.defaultAction).disabled(said.isEmpty || !patternIsValid)
            }
            .controlSize(.small).padding(12)
        }
        .frame(width: 520).background(palette.bg)
    }

    private func field<Content: View>(_ title: String, hint: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).uiFont(size: 11, weight: .semibold).foregroundColor(palette.text)
            content().accessibilityLabel(title)
            note(hint)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
    }

    private var said: String { statement.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var patternIsValid: Bool { kind == .words || said.isEmpty || (try? NSRegularExpression(pattern: said)) != nil }

    /// The rule as the sheet has it: a changed rule keeps its id and its switch.
    private var written: AuditCustomRule {
        let paths = folders.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var rule = AuditCustomRule(title: title.isEmpty ? said : title, kind: kind, statement: said, paths: paths)
        if case .rule(let edited) = subject {
            rule.id = edited.id
            rule.enabled = edited.enabled
        }
        return rule
    }
}
