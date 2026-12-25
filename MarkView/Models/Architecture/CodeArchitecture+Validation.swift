import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension CodeArchitecture {
    static func validateModel(_ model: CodeArchitectureModel, modules: ArchView, root: URL) throws {
        let files = Set(modules.nodes.filter { $0.kind == "file" && $0.language != "markdown" }.compactMap(\.path))
        var problems: [String] = []
        let ids = Set(model.components.map(\.id))
        if model.components.isEmpty || model.components.count > 120 { problems.append("Use 1-120 source-grounded components") }
        if ids.count != model.components.count { problems.append("Component ids must be unique") }
        let parents = Dictionary(model.components.map { ($0.id, $0.parent) }, uniquingKeysWith: { a, _ in a })
        if model.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { problems.append("Name the system") }
        let requested = model.components.contains { !($0.declarations ?? []).isEmpty }
        let source = requested ? try SourceCodeIndex.stored(root: root, scope: "xray") : nil
        var owners = Set<String>()
        for component in model.components {
            if let claims = component.declarations, !claims.isEmpty {
                let valid = Set(component.paths.flatMap { source?.declarations(in: $0).map(\.id) ?? [] })
                for id in claims where !valid.contains(id) || !owners.insert(id).inserted {
                    problems.append("Unknown, unrelated or duplicate declaration: " + id)
                }
            }
            problems += hierarchyProblems(component, ids: ids, parents: parents)
            problems += sourceProblems(component, files: files, root: root)
        }
        problems += dependencyProblems(model, files: files, ids: ids, parents: parents, root: root)
        if !problems.isEmpty { throw DiagramAI.Failure.unusable(problems) }
    }

    /// What is wrong with the dependencies: their endpoints, labels and citations.
    private static func dependencyProblems(_ model: CodeArchitectureModel, files: Set<String>, ids: Set<String>,
                                           parents: [String: String], root: URL) -> [String] {
        let assignments = fileAssignments(model, paths: Array(files))
        var problems: [String] = []
        for dependency in model.dependencies ?? [] {
            if !ids.contains(dependency.source) || !ids.contains(dependency.target) || dependency.label.isEmpty {
                problems.append("Dependencies need existing component ids and an action label")
            }
            if let problem = dependencyCitationProblem(dependency, files: files, assignments: assignments,
                                                       parents: parents, root: root) {
                problems.append("Dependency \(dependency.source) -> \(dependency.target) \(problem)"
                    + suggestion(for: endpointPaths(dependency, in: model), files: files, root: root))
            }
        }
        return problems
    }

    /// What is wrong with a component's identity and its place in the tree.
    private static func hierarchyProblems(_ component: CodeArchitectureModel.Component, ids: Set<String>,
                                          parents: [String: String]) -> [String] {
        var problems: [String] = []
        if component.id.isEmpty || component.name.isEmpty || component.layer.count > 80 || component.layer.contains(where: { $0.isNewline }) { problems.append("Each component needs an id, name and a short layer label") }
        if !component.parent.isEmpty && !ids.contains(component.parent) { problems.append("Unknown parent for \(component.id)") }
        var cursor = component.id, seen = Set<String>()
        while !cursor.isEmpty {
            if !seen.insert(cursor).inserted { problems.append("Component hierarchy contains a cycle at \(cursor)"); break }
            cursor = parents[cursor] ?? ""
        }
        return problems
    }

    /// What is wrong with the paths a component owns and the line it cites.
    private static func sourceProblems(_ component: CodeArchitectureModel.Component, files: Set<String>, root: URL) -> [String] {
        var problems: [String] = []
        if component.paths.isEmpty { problems.append("\(component.name) must own source paths") }
        for path in component.paths where !isOwnablePath(path, files: files) {
            problems.append("\(component.name) has an unknown source path: \(path). Use exact inventory files")
        }
        // The citation must be in the code this component actually owns, and must say why
        // when it is not: a repair turn that is only told "invalid" repeats the same answer.
        if let problem = citationProblem(component.evidence, ownedBy: component.paths, files: files, root: root) {
            problems.append("\(component.name) needs valid source evidence in one of its paths: \(problem)"
                + suggestion(for: component.paths, files: files, root: root))
        }
        return problems
    }

    /// Why a dependency's citation cannot prove it, or nil when it can. A child implementation
    /// also supports its containing subsystem.
    static func dependencyCitationProblem(_ dependency: CodeArchitectureModel.Dependency, files: Set<String>,
                                          assignments: [String: String], parents: [String: String],
                                          root: URL) -> String? {
        if let problem = citationProblem(dependency.evidence, ownedBy: [], files: files, root: root) {
            return "needs valid source evidence: " + problem
        }
        func within(_ owner: String, scope: String) -> Bool {
            var cursor = owner, seen = Set<String>()
            while !cursor.isEmpty, seen.insert(cursor).inserted {
                if cursor == scope { return true }
                cursor = parents[cursor] ?? ""
            }
            return false
        }
        guard let location = sourceLocation(dependency.evidence, root: root), let owner = assignments[location.path],
              within(owner, scope: dependency.source) || within(owner, scope: dependency.target) else {
            return "cites unrelated code at \(dependency.evidence). Cite an implementation owned by one endpoint or its children, or correct the endpoints"
        }
        return nil
    }

    /// The owned paths of a dependency's endpoints, nearest first: where its citation may live.
    private static func endpointPaths(_ dependency: CodeArchitectureModel.Dependency,
                                      in model: CodeArchitectureModel) -> [String] {
        [dependency.source, dependency.target].flatMap { id in
            model.components.first { $0.id == id }?.paths ?? []
        }
    }

    /// Why `evidence` cannot be used as a citation, or nil when it can. `paths`, when given, are
    /// the paths the citation must lie in.
    static func citationProblem(_ evidence: String, ownedBy paths: [String], files: Set<String>, root: URL) -> String? {
        let text = evidence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = citationCandidates(text).first(where: { files.contains($0.path) }) ?? citationCandidates(text).first else {
            return text.isEmpty ? "no citation was given; write it as path:line"
                : "“\(text.prefix(120))” is not a path:line citation of a project source file"
        }
        guard files.contains(parts.path) else {
            return "“\(parts.path)” is not a source file of this project; cite an exact inventory path"
        }
        guard let lines = citableLineCount(parts.path, root: root) else {
            return "“\(parts.path)” cannot be read as source here; cite another file it owns"
        }
        guard parts.line <= lines else {
            return "line \(parts.line) is past the end of \(parts.path), which has \(lines) lines"
        }
        guard paths.isEmpty || paths.contains(parts.path) else {
            return "\(parts.path) is not one of its own paths (\(paths.prefix(4).joined(separator: ", ")))"
        }
        return nil
    }

    /// A real citation the answer could have used, appended to a problem so the repair turn has
    /// somewhere to go instead of guessing another line number.
    private static func suggestion(for paths: [String], files: Set<String>, root: URL) -> String {
        guard let citation = definitionCitation(in: paths, files: files, root: root) else { return "" }
        return ". A usable citation in that code is \(citation)"
    }

    /// The path and line of the first definition in `paths`, e.g. "src/Store.swift:42".
    /// Deterministic and read from the file, so it can replace a citation that cannot be used.
    static func definitionCitation(in paths: [String], files: Set<String>, root: URL) -> String? {
        let owned = paths.filter(files.contains).sorted().prefix(20)
        for path in owned {
            guard let text = sourceText(path, root: root) else { continue }
            let lines = sourceLines(text)
            if let index = lines.indices.first(where: { isDefinition(lines[$0]) }) { return "\(path):\(index + 1)" }
            if let index = lines.indices.first(where: { isCodeLine(lines[$0]) }) { return "\(path):\(index + 1)" }
        }
        return nil
    }

    /// An exact inventory file given by its relative path inside the project.
    static func isOwnablePath(_ path: String, files: Set<String>) -> Bool {
        files.contains(path)
    }

    /// Normalize the spelling of an exact path. A pattern can only be replaced by the file cited in the answer.
    private static func pathMeant(by path: String, citation: String?) -> String {
        let exact = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
        guard exact.contains(where: { "*?[{".contains($0) }), let citation,
              exact.withCString({ pattern in citation.withCString { fnmatch(pattern, $0, FNM_PATHNAME) } }) == 0 else {
            return exact
        }
        return citation
    }

    /// The answer with what a local step can fix fixed, before it is judged (BUG-135), so the assistant is asked again only for
    /// what is left instead of rewriting a whole answer over one path or line: a path that is not ownable is replaced by the one
    /// it means when that one is (`pathMeant(by:)`), else dropped, and every citation that cannot be used is read from the code
    /// the component or the dependency's endpoint owns (`groundEvidence`). A component with no ownable path keeps its paths, so
    /// the check names them for the assistant.
    static func repairLocally(_ model: CodeArchitectureModel, modules: ArchView, root: URL) -> CodeArchitectureModel {
        let files = Set(modules.nodes.filter { $0.kind == "file" && $0.language != "markdown" }.compactMap(\.path))
        var fixed = model
        for index in fixed.components.indices {
            let citation = citationCandidates(fixed.components[index].evidence).first { files.contains($0.path) }?.path
            var paths: [String] = []
            for path in fixed.components[index].paths {
                let meant = isOwnablePath(path, files: files) ? path : pathMeant(by: path, citation: citation)
                if isOwnablePath(meant, files: files), !paths.contains(meant) { paths.append(meant) }
            }
            if !paths.isEmpty { fixed.components[index].paths = paths }
        }
        return groundEvidence(fixed, modules: modules, root: root)
    }

    /// The answer as the JSON shown to a repair turn, so it repairs the answer the check judged.
    static func answerText(_ model: CodeArchitectureModel) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(model)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// The model with every citation that cannot be used replaced by a real definition line in the
    /// code the component (or the dependency's endpoint) already owns: the structure stays the
    /// assistant's, the citation is read from the source, and the result is validated before it is used.
    static func groundEvidence(_ model: CodeArchitectureModel, modules: ArchView, root: URL) -> CodeArchitectureModel {
        let files = Set(modules.nodes.filter { $0.kind == "file" && $0.language != "markdown" }.compactMap(\.path))
        var grounded = model
        for index in grounded.components.indices {
            let component = grounded.components[index]
            guard citationProblem(component.evidence, ownedBy: component.paths, files: files, root: root) != nil,
                  let citation = definitionCitation(in: component.paths, files: files, root: root) else { continue }
            grounded.components[index].evidence = citation
        }
        let assignments = fileAssignments(grounded, paths: Array(files))
        let parents = Dictionary(grounded.components.map { ($0.id, $0.parent) }, uniquingKeysWith: { a, _ in a })
        for index in (grounded.dependencies ?? []).indices {
            guard let dependency = grounded.dependencies?[index],
                  dependencyCitationProblem(dependency, files: files, assignments: assignments,
                                            parents: parents, root: root) != nil else { continue }
            // The citation must belong to an endpoint: take the files that endpoint really owns.
            let endpoints = [dependency.source, dependency.target].map { id in
                files.filter { assignments[$0] == id }.sorted()
            }
            guard let citation = endpoints.lazy.compactMap({ definitionCitation(in: $0, files: files, root: root) }).first
            else { continue }
            grounded.dependencies?[index].evidence = citation
        }
        return grounded
    }

    static func sourceLines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
    }

    /// Declarations the analysis treats as implementation evidence.
    private static let declarationPattern = constantPattern(
        #"\b(?:class|struct|enum|protocol|extension|func|function|def|fn|fun|interface|type|typealias|impl|CREATE\s+TABLE)\s+[\p{L}_$]"#)

    private static func constantPattern(_ pattern: String) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        } catch {
            preconditionFailure("The declaration pattern is a constant and must compile: \(error)")
        }
    }

    static func isDefinition(_ line: String) -> Bool {
        isCodeLine(line) && declarationPattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
    }

    static func isCodeLine(_ line: String) -> Bool {
        let line = line.trimmingCharacters(in: .whitespaces)
        return !line.isEmpty && !["//", "/*", "*", "#", "import ", "from ", "package ", "using ", "use "].contains(where: line.hasPrefix)
    }

    /// Project source that may be cited: inside the project, a regular file, within the parse limit.
    private static func sourceText(_ path: String, root: URL) -> String? {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return nil }
        return boundedText(path, base: root.resolvingSymlinksInPath().standardizedFileURL)
    }

    /// The text of the regular file at `path` under `base` (symlinks resolved), when it is inside it and within the parse limit.
    static func boundedText(_ path: String, base: URL) -> String? {
        let url = base.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
        guard ProjectPaths.containsStrictly(url, root: base),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
              (values.fileSize ?? Int.max) <= ArchitectureScanner.maxParseBytes else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    /// How many lines of `path` may be cited, or nil when it is not citable source.
    static func citableLineCount(_ path: String, root: URL) -> Int? {
        sourceText(path, root: root).map { sourceLines($0).count }
    }

    /// The ways `value` can be read as a citation, best first. Assistants write `path:line`, but
    /// also `path:line-end` and `path:line:column`; all three name one line of one file.
    static func citationCandidates(_ value: String) -> [(path: String, line: Int)] {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidates: [(path: String, line: Int)] = []
        for colon in [text.lastIndex(of: ":"), text.firstIndex(of: ":")].compactMap({ $0 }) {
            let digits = text[text.index(after: colon)...].drop { $0 == " " }.prefix { $0.isNumber }
            let path = String(text[..<colon]).trimmingCharacters(in: .whitespaces)
            guard let line = Int(digits), line > 0, !path.isEmpty,
                  !candidates.contains(where: { $0.path == path && $0.line == line }) else { continue }
            candidates.append((path, line))
        }
        return candidates
    }

    /// Reject outside paths (including symlinks), directories and invalid line numbers.
    static func sourceLocation(_ value: String, root: URL) -> (path: String, line: Int)? {
        for candidate in citationCandidates(value) {
            if let lines = citableLineCount(candidate.path, root: root), candidate.line <= lines { return candidate }
        }
        return nil
    }

    static func validateSequence(_ spec: DiagramSpec, root: URL) throws {
        var problems: [String] = []
        for node in spec.nodes where !["actor", "external"].contains(node.kind) {
            if sourceLocation(node.source ?? "", root: root) == nil { problems.append("\(node.label) needs a project source file and valid line") }
        }
        for (i, edge) in spec.edges.enumerated() {
            if !edge.label.hasPrefix("\(i + 1). ") { problems.append("Sequence steps must be numbered in time order, starting at 1") }
            if sourceLocation(edge.evidence ?? "", root: root) == nil { problems.append("Step \(i + 1) needs a project source file and valid line") }
        }
        if !problems.isEmpty { throw DiagramAI.Failure.unusable(problems) }
    }
}
