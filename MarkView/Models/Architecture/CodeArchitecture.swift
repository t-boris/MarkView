#if canImport(MarkViewCore)
#endif

/// A code-only projection of semantic facts and evidenced component assignments.
enum CodeArchitecture {
    static let layers: [(id: String, name: String)] = [
        ("presentation", "Presentation"), ("application", "Application"),
        ("domain", "Domain logic"), ("data", "Data & storage"),
        ("integration", "Integrations"), ("infrastructure", "Infrastructure"),
        ("platform", "Shared platform"), ("tooling", "Build & tooling"),
        ("tests", "Tests"), ("indexed", "Indexed components"), ("other", "Unclassified code")
    ]

    /// Maps known canonical layer IDs or display labels (case-insensitively) back to their canonical ID while preserving
    /// project-specific custom layer names verbatim.
    static func canonicalLayer(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let lower = trimmed.lowercased()
        if let match = layers.first(where: { $0.id == lower || $0.name.lowercased() == lower }) {
            return match.id
        }
        return trimmed
    }

    // MARK: - Automatic scenarios

    /// How many sequence scenarios the analysis chooses from the entry points (DEC-003).
    static let expectedScenarios = 3
    static let maxScenarios = 5

    /// The scenarios of an analysis answer the automatic run may trace: a non-empty
    /// title and question, one scenario per title, a scope that is an inventory file
    /// or a directory holding inventory files, and at most `maxScenarios`. Invalid
    /// ones are dropped, never repaired, and every drop is recorded in
    /// `scenarioNotes`, which `coverage` reports in the "What was understood" reasons.
    static func withAcceptedScenarios(_ model: CodeArchitectureModel, modules: ArchView) -> CodeArchitectureModel {
        let files = Set(modules.nodes.filter { $0.kind == "file" && $0.language != "markdown" }.compactMap(\.path))
        var accepted: [CodeArchitectureModel.Scenario] = []
        var notes: [String] = []
        var titles = Set<String>()
        for raw in model.scenarios ?? [] {
            let scenario = CodeArchitectureModel.Scenario(
                title: raw.title.trimmingCharacters(in: .whitespacesAndNewlines),
                question: raw.question.trimmingCharacters(in: .whitespacesAndNewlines),
                scope: raw.scope.trimmingCharacters(in: .whitespacesAndNewlines))
            if let note = rejection(of: scenario, titles: &titles, files: files, isFull: accepted.count == maxScenarios) {
                notes.append(note)
            } else {
                accepted.append(scenario)
            }
        }
        if accepted.isEmpty {
            notes.append("The analysis suggested no scenario to trace automatically")
        } else if accepted.count < expectedScenarios {
            notes.append("The analysis suggested \(accepted.count) scenario" + (accepted.count == 1 ? "" : "s")
                         + " to trace automatically; \(expectedScenarios) were expected")
        }
        var next = model
        next.scenarios = accepted
        next.scenarioNotes = notes
        return next
    }

    /// Why a suggested scenario is dropped, or nil when it is accepted. A scenario with a title and question claims its title,
    /// so a later one with the same title is a duplicate.
    private static func rejection(of scenario: CodeArchitectureModel.Scenario, titles: inout Set<String>,
                                  files: Set<String>, isFull: Bool) -> String? {
        if scenario.title.isEmpty || scenario.question.isEmpty {
            return "Dropped a suggested scenario without a title or question"
        }
        if !titles.insert(scenario.title.lowercased()).inserted {
            return "Dropped a duplicate scenario: \(scenario.title)"
        }
        if !isOwnablePath(scenario.scope, files: files) {
            return "Dropped the scenario \"\(scenario.title)\": its scope is not a source path of the project: \(scenario.scope)"
        }
        if isFull {
            return "Dropped the scenario \"\(scenario.title)\": at most \(maxScenarios) automatic scenarios are traced"
        }
        return nil
    }

    /// An automatic refresh replaces only the automatic sequences; manual traces stay
    /// (DEC-002), after the new automatic ones and in their own order.
    static func replacingAutoSequences(in existing: [CodeSequence], with auto: [CodeSequence]) -> [CodeSequence] {
        auto.filter(\.auto) + existing.filter { !$0.auto }
    }
}
