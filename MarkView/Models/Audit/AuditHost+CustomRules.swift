import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The person's own audit rules of the open project: what is written, where it is broken and what the assistant says.
extension AuditHost {
    struct OwnRules: Equatable {
        var rules = AuditCustomRules()
        var violations: [AuditCustomViolation] = []
        /// The words rules have been checked by the assistant at least once.
        var checked = false
        var checking = false
        var advising = false
        var answer = ""
        var suggestions: [AuditRuleSuggestion] = []
        var message = ""
    }

    private struct Results: Codable {
        var violations: [AuditCustomViolation]
    }

    private static let customStore = SchemaVersionedStore<AuditCustomRules>()
    private static let resultStore = SchemaVersionedStore<Results>()

    private func customFile(_ root: URL) -> URL { root.appendingPathComponent(AuditCustomRules.fileName) }
    private func resultFile(_ root: URL) -> URL { ProjectPaths.auditFolder(root).appendingPathComponent("custom-results.json") }

    /// Read when the Rules screen appears: the file may have been edited or pulled since.
    func loadOwnRules() {
        guard let root else { return }
        ownRules.rules = Self.customStore.load(from: customFile(root)).value ?? AuditCustomRules()
        if !ownRules.checked, let saved = Self.resultStore.load(from: resultFile(root)).value {
            ownRules.violations = saved.violations
            ownRules.checked = true
        }
    }

    func change(rules change: (inout AuditCustomRules) -> Void) {
        guard let root else { return }
        var rules = ownRules.rules
        change(&rules)
        ownRules.rules = rules
        let kept = Set(rules.rules.map(\.id))
        ownRules.violations.removeAll { !kept.contains($0.rule) }
        save(rules, with: Self.customStore, to: customFile(root), what: "Your rules")
    }

    /// Turns folder exceptions of a built-in rule on or off.
    func exempt(_ rule: AuditRule, path: String, on: Bool) {
        let path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let root, !path.isEmpty else { return }
        var changed = settings
        var paths = Set(changed.exempt[rule.rawValue] ?? [])
        if on { paths.insert(path) } else { paths.remove(path) }
        changed.exempt[rule.rawValue] = paths.isEmpty ? nil : paths.sorted()
        applySettings(changed)
        save(changed, with: Self.ruleSettingsStore, to: Self.settingsFile(root), what: "The rule settings")
    }

    /// Looks for the patterns itself and has the assistant check the rules written in words.
    func checkOwnRules() {
        guard let root, !ownRules.checking else { return }
        let rules = ownRules.rules
        let words = rules.rules.filter { $0.enabled && $0.kind == .words }
        ownRules.checking = true
        ownRules.message = ""
        let session = AuditSemanticPass.Session(root: root, assistant: passAssistant, database: project.database)
        tasks.store(Task { [weak self] in
            let texts = await AuditSource.readFiles(root: root).texts
            var found = await Task.detached(priority: .userInitiated) { rules.matches(in: texts) }.value
            var message = ""
            if !words.isEmpty {
                do {
                    let answer = try await AuditRulesAdvisor.check(words, session: session)
                    var dropped = 0
                    for violation in answer.violations {
                        // Only a place that is really there, under a rule that was asked about, is kept.
                        guard let number = Int(violation.rule.dropFirst()), words.indices.contains(number - 1),
                              let text = texts[violation.path], violation.line >= 1,
                              violation.line <= text.split(separator: "\n", omittingEmptySubsequences: false).count else {
                            dropped += 1
                            continue
                        }
                        found.append(.init(rule: words[number - 1].id, path: violation.path, line: violation.line, note: violation.note))
                    }
                    if dropped > 0 { message = "\(dropped) answers of the assistant pointed at no line of the code and were left out." }
                } catch {
                    message = "The assistant could not check the rules in words: \(error.localizedDescription)"
                }
            }
            guard let self, self.isCurrent(root) else { return }
            self.ownRules.violations = found
            self.ownRules.checked = true
            self.ownRules.checking = false
            self.ownRules.message = message
            self.save(Results(violations: found), with: Self.resultStore, to: self.resultFile(root), what: "The results of your rules")
        }, for: "own-rules-check")
    }

    /// The assistant reviews the rules, or answers a question about them.
    func askAboutRules(_ question: String) {
        guard let root, !ownRules.advising else { return }
        ownRules.advising = true
        ownRules.answer = ""
        ownRules.suggestions = []
        let rules = describedRules, described = describedProject
        let session = AuditSemanticPass.Session(root: root, assistant: passAssistant, database: project.database)
        tasks.store(Task { [weak self] in
            var answer = ""
            var suggestions: [AuditRuleSuggestion] = []
            do {
                let advice = try await AuditRulesAdvisor.review(rules: rules, project: described, question: question, session: session)
                answer = advice.answer
                suggestions = advice.suggestions.map {
                    AuditRuleSuggestion(kind: .init(rawValue: $0.kind) ?? .advice, title: $0.title, why: $0.why,
                                        action: .init(rawValue: $0.action) ?? .none, rule: $0.rule, statement: $0.statement,
                                        warning: $0.warning, high: $0.high)
                }
            } catch {
                answer = "The assistant did not answer: \(error.localizedDescription)"
            }
            guard let self, self.isCurrent(root) else { return }
            self.ownRules.advising = false
            self.ownRules.answer = answer
            self.ownRules.suggestions = suggestions
        }, for: "own-rules-advice")
    }

    func take(_ suggestion: AuditRuleSuggestion) {
        guard let root else { return }
        var changed = settings, rules = ownRules.rules
        guard suggestion.apply(to: &changed, custom: &rules) else {
            ownRules.message = "That change cannot be made: the rule it names is not there."
            return
        }
        if changed != settings {
            applySettings(changed)
            save(changed, with: Self.ruleSettingsStore, to: Self.settingsFile(root), what: "The rule settings")
        }
        if rules != ownRules.rules { change { $0 = rules } }
        ownRules.suggestions.removeAll { $0.id == suggestion.id }
    }

    func dismiss(_ suggestion: AuditRuleSuggestion) { ownRules.suggestions.removeAll { $0.id == suggestion.id } }

    /// Sends the places that break one rule to an assistant terminal of the window to fix.
    func fixOwnRule(_ rule: AuditCustomRule) {
        let places = ownRules.violations.filter { $0.rule == rule.id }
        guard !places.isEmpty else { return }
        guard !assistants.assistantIsBusy else {
            ownRules.message = "The assistant is still working. Nothing was sent."
            return
        }
        let prompt = "Fix the places that break this rule of the project: \(rule.kind == .words ? rule.statement : rule.title)\n\n"
            + places.map { "- \($0.path):\($0.line) \($0.note)" }.joined(separator: "\n")
            + "\n\nRead each place first. Keep the behaviour the same, run the tests, and ask me before you change the architecture."
        let sent = assistants.sendToAssistant(prompt, submit: true, work: places.count > 1 ? .items : .parts) != nil
        ownRules.message = sent ? "Sent to the assistant." : "No assistant terminal could take the request. Nothing was sent."
    }

    private var describedRules: String {
        let counts = Dictionary(grouping: problems, by: \.rule).mapValues(\.count)
        let builtIn = AuditRule.allCases.map { rule in
            let limit = settings.limit(rule).map { ", limit \($0.warning)/\($0.high)" } ?? ""
            let exempt = settings.exempt[rule.rawValue].map { ", not checked in \($0.joined(separator: ", "))" } ?? ""
            return "- \(rule.rawValue): \(rule.title) (\(settings.isOn(rule) ? "on" : "off")\(limit)\(exempt)), \(counts[rule] ?? 0) open"
        }
        let own = ownRules.rules.rules.map { "- \($0.id): [\($0.kind.rawValue)] \($0.statement) (\($0.enabled ? "on" : "off"))" }
        return "Built in:\n" + builtIn.joined(separator: "\n") + "\n\nThe owner's own:\n" + (own.isEmpty ? "none" : own.joined(separator: "\n"))
    }

    private var describedProject: String {
        guard let run else { return "Not measured yet; read the project folder." }
        let languages = Dictionary(grouping: run.files, by: \.language).map { ($0.key, $0.value.count) }
            .sorted { $0.1 > $1.1 }.prefix(6).map { "\($0.0): \($0.1) files" }
        let parts = (run.components ?? []).prefix(25).map(\.name)
        return "Languages: \(languages.joined(separator: ", ")).\nComponents: \(parts.joined(separator: "; "))."
    }
}
