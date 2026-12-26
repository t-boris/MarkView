#if canImport(MarkViewCore)
#endif

/// A code-only projection of semantic facts and evidenced component assignments.
enum CodeArchitecture {
    static let layers: [(id: String, name: String)] = [
        ("presentation", "Presentation"), ("application", "Application"),
        ("domain", "Domain logic"), ("data", "Data & storage"),
        ("integration", "Integrations"), ("infrastructure", "Infrastructure"),
        ("platform", "Shared platform"), ("tooling", "Build & tooling"),
        ("tests", "Tests"), ("other", "Layer not determined")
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
}
