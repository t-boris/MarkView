import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The audit rules the person wrote for the open project: what is written, where it is broken and what the assistant says.
extension AuditHost {
    struct OwnRules: Equatable {
        var rules = AuditCustomRules()
        var violations: [AuditCustomViolation] = []
        /// What of each rule was last checked (rule id → `AuditCustomRule.checkedText`).
        var checked: [String: String] = [:]
        /// When Check last looked at every rule that was on.
        var checkedAt: Date?
        var checking = false
        var advising = false
        var answer = ""
        var suggestions: [AuditRuleSuggestion] = []
        var message = ""

        /// The places that break `rule`; nil while it has not been checked as it is written now.
        func places(of rule: AuditCustomRule) -> [AuditCustomViolation]? {
            checked[rule.id] == rule.checkedText ? violations.filter { $0.rule == rule.id } : nil
        }
    }

    /// What the last checks found, kept under `.dde`: a cache of the check, not a part of the project.
    private struct Results: Codable {
        var violations: [AuditCustomViolation]
        var checked: [String: String]
        var date: Date?

        init(violations: [AuditCustomViolation], checked: [String: String], date: Date?) {
            self.violations = violations
            self.checked = checked
            self.date = date
        }

        /// Results saved before each rule had a state of its own say nothing about which rule was checked.
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            violations = try values.decode([AuditCustomViolation].self, forKey: .violations)
            checked = try values.decodeIfPresent([String: String].self, forKey: .checked) ?? [:]
            date = try values.decodeIfPresent(Date.self, forKey: .date)
        }
    }

    private static let checkKey = "own-rules-check"
    private static let patternsKey = "own-rules-patterns"
    private static let customStore = SchemaVersionedStore<AuditCustomRules>()
    private static let resultStore = SchemaVersionedStore<Results>()

    private func customFile(_ root: URL) -> URL { root.appendingPathComponent(AuditCustomRules.fileName) }
    private func resultFile(_ root: URL) -> URL { ProjectPaths.auditFolder(root).appendingPathComponent("custom-results.json") }

    /// Reads the rules and what the last checks found. The rules file may have been edited or pulled since it was read.
    func readOwnRules() {
        guard let root else { return }
        ownRules.rules = Self.customStore.load(from: customFile(root)).value ?? AuditCustomRules()
        if let saved = Self.resultStore.load(from: resultFile(root)).value {
            ownRules.violations = saved.violations
            ownRules.checked = saved.checked
            ownRules.checkedAt = saved.date
        }
        forgetWhatChanged()
    }

    /// The Rules screen appears: a pattern nobody looked for yet is looked for now.
    func loadOwnRules() {
        readOwnRules()
        lookForPatterns()
    }

    func change(rules change: (inout AuditCustomRules) -> Void) {
        guard let root else { return }
        var rules = ownRules.rules
        change(&rules)
        ownRules.rules = rules
        forgetWhatChanged()
        save(rules, with: Self.customStore, to: customFile(root), what: "The project rules")
        lookForPatterns()
    }

    /// What each rule says now, by its id.
    private var writtenNow: [String: String] {
        Dictionary(ownRules.rules.rules.map { ($0.id, $0.checkedText) }, uniquingKeysWith: { first, _ in first })
    }

    /// A rule that is gone, or says something else than what was checked, has no places any more.
    private func forgetWhatChanged() {
        let now = writtenNow
        ownRules.checked = ownRules.checked.filter { now[$0.key] == $0.value }
        ownRules.violations.removeAll { ownRules.checked[$0.rule] == nil }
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

    /// Looks for the patterns that are on, with no assistant call: the ones nobody looked for as they are written now, or
    /// with `again` all of them. It runs by itself when a pattern is added or changed and when the watch sees the code
    /// change; `texts` are the files when the caller has read them already.
    func lookForPatterns(again: Bool = false, in texts: [String: String]? = nil) {
        guard let root, !ownRules.checking else { return }
        let rules = ownRules.rules.rules.filter { $0.enabled && $0.kind == .pattern && (again || ownRules.places(of: $0) == nil) }
        guard !rules.isEmpty else { return }
        tasks.store(Task { [weak self] in
            let read: [String: String]
            if let texts { read = texts } else { read = await AuditSource.readFiles(root: root).texts }
            let found = await Task.detached(priority: .userInitiated) { AuditCustomRules(rules: rules).matches(in: read) }.value
            guard !Task.isCancelled else { return }
            self?.take(found, for: rules, in: root)
        }, for: Self.patternsKey)
    }

    /// Checks every rule of the project that is on: looks for the patterns itself and has the assistant check the rules
    /// written in words. A full check of the project ends with it, and gives the files it read as `texts`.
    func checkOwnRules(in texts: [String: String]? = nil) {
        guard let root, !ownRules.checking else { return }
        readOwnRules()
        let rules = ownRules.rules.rules.filter(\.enabled)
        guard !rules.isEmpty else { return }
        let patterns = rules.filter { $0.kind == .pattern }, words = rules.filter { $0.kind == .words }
        ownRules.checking = true
        ownRules.message = ""
        // This check looks for every pattern, the waiting ones too.
        tasks.cancel(key: Self.patternsKey)
        let session = AuditSemanticPass.Session(root: root, assistant: passAssistant, database: project.database)
        tasks.store(Task { [weak self] in
            let read: [String: String]
            if let texts { read = texts } else { read = await AuditSource.readFiles(root: root).texts }
            let found = await Task.detached(priority: .userInitiated) { AuditCustomRules(rules: patterns).matches(in: read) }.value
            // The patterns are shown while the assistant still reads.
            self?.take(found, for: patterns, in: root)
            var message = "", inWords: [AuditCustomViolation]?
            if !words.isEmpty {
                do {
                    let answer = try await AuditRulesAdvisor.check(words, session: session)
                    let kept = Self.places(in: answer, of: words, texts: read)
                    inWords = kept.places
                    if kept.dropped > 0 { message = "\(kept.dropped) answers of the assistant pointed at no line of the code and were left out." }
                } catch {
                    message = "The assistant could not check the rules in words: \(error.localizedDescription) "
                        + "They keep what the check before found."
                }
            }
            guard let self, self.isCurrent(root) else { return }
            self.ownRules.checking = false
            self.ownRules.message = message
            // Only a check that looked at every rule moves the date; whole seconds, as the file keeps it.
            if words.isEmpty || inWords != nil {
                self.ownRules.checkedAt = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
            }
            self.take(inWords ?? [], for: inWords == nil ? [] : words, in: root)
            // A pattern written while the assistant read was not looked for by this check.
            self.lookForPatterns()
        }, for: Self.checkKey)
    }

    /// The places of the assistant's answer that are really there, under a rule that was asked about, and how many were not.
    private static func places(in answer: AuditRulesAdvisor.Checked, of words: [AuditCustomRule],
                               texts: [String: String]) -> (places: [AuditCustomViolation], dropped: Int) {
        var places: [AuditCustomViolation] = [], dropped = 0
        for violation in answer.violations {
            guard let number = Int(violation.rule.dropFirst()), words.indices.contains(number - 1),
                  let text = texts[violation.path], violation.line >= 1,
                  violation.line <= text.split(separator: "\n", omittingEmptySubsequences: false).count else {
                dropped += 1
                continue
            }
            places.append(.init(rule: words[number - 1].id, path: violation.path, line: violation.line, note: violation.note))
        }
        return (places, dropped)
    }

    /// Takes what a check of `rules` found: their places replace the ones they had, and the other rules keep theirs. A rule
    /// that was changed or deleted while it was checked stays not checked.
    private func take(_ found: [AuditCustomViolation], for rules: [AuditCustomRule], in root: URL) {
        guard isCurrent(root) else { return }
        let now = writtenNow
        let answered = rules.filter { now[$0.id] == $0.checkedText }
        let ids = Set(answered.map(\.id))
        ownRules.violations.removeAll { ids.contains($0.rule) }
        ownRules.violations += found.filter { ids.contains($0.rule) }
        for rule in answered { ownRules.checked[rule.id] = rule.checkedText }
        save(Results(violations: ownRules.violations, checked: ownRules.checked, date: ownRules.checkedAt),
             with: Self.resultStore, to: resultFile(root), what: "The results of the project rules")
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
