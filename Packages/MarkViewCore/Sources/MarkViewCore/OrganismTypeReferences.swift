import Foundation

/// Infers a dependency wherever a file names a type that exactly one other file of its language family declares.
struct OrganismTypeReferences {
    private let declaration: NSRegularExpression
    private let objectiveCDeclaration: NSRegularExpression
    private let identifier: NSRegularExpression
    private var strippedByPath: [String: [String]] = [:]
    private var declaredByFamily: [String: [String: Set<String>]] = [:]

    private init?() {
        guard let declaration = OrganismRegex.compile(#"\b(?:class|struct|enum|protocol|actor|interface|record|object|trait|typealias)\s+([A-Z][A-Za-z0-9_]*)\b"#),
              let objectiveCDeclaration = OrganismRegex.compile(#"@(?:interface|protocol)\s+([A-Z][A-Za-z0-9_]*)\b"#),
              let identifier = OrganismRegex.compile(#"\b[A-Z][A-Za-z0-9_]{2,}\b"#) else { return nil }
        self.declaration = declaration
        self.objectiveCDeclaration = objectiveCDeclaration
        self.identifier = identifier
    }

    static func record(of sources: OrganismSources, into ledger: inout OrganismDependencyLedger) {
        let typeFiles = sources.sortedPaths.filter { OrganismModelBuilder.typeReferenceLanguages.contains(sources.languages[$0] ?? "") }
        guard !typeFiles.isEmpty, var references = OrganismTypeReferences() else { return }
        for path in typeFiles {
            guard let text = sources.texts[path] else { continue }
            references.collectDeclarations(path: path, language: sources.language(of: path), text: text)
        }
        references.recordReferences(in: typeFiles, sources: sources, into: &ledger)
    }

    private mutating func collectDeclarations(path: String, language: String, text: String) {
        let family = Self.family(of: language)
        let stripped = StaticDependencyTracer.stripCommentsAndStrings(text, language: OrganismModelBuilder.staticCodeLanguage(for: language))
        strippedByPath[path] = stripped
        let isObjectiveC = language == "objectivec" || language == "objectivecpp"
        let patterns = isObjectiveC ? [declaration, objectiveCDeclaration] : [declaration]
        for line in stripped {
            for name in patterns.flatMap({ OrganismRegex.allMatches($0, in: line, group: 1) }) {
                declaredByFamily[family, default: [:]][name, default: []].insert(path)
            }
        }
    }

    private func recordReferences(in typeFiles: [String], sources: OrganismSources, into ledger: inout OrganismDependencyLedger) {
        let uniqueByFamily = declaredByFamily.mapValues { map in map.compactMapValues { $0.count == 1 ? $0.first : nil } }
        for path in typeFiles {
            let family = Self.family(of: sources.language(of: path))
            guard let unique = uniqueByFamily[family], !unique.isEmpty, let stripped = strippedByPath[path] else { continue }
            for (idx, line) in stripped.enumerated() {
                for owner in owners(namedIn: line, unique: unique) where owner != path {
                    ledger.record(source: path, target: owner, line: idx + 1, confidence: .inferred)
                }
            }
        }
    }

    /// The files declaring the types a line names.
    private func owners(namedIn line: String, unique: [String: String]) -> [String] {
        OrganismRegex.allMatches(identifier, in: line, group: 0).compactMap { unique[$0] }
    }

    private static func family(of language: String) -> String {
        switch language {
        case "java", "kotlin": return "jvm"
        case "objectivec", "objectivecpp": return "objc"
        default: return language
        }
    }
}
