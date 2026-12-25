import Foundation

// MARK: - The rules file

/// One layer of a project (Project Audit, REQ-004): a name, the folders that belong to it, and whether it is pure.
public struct AuditLayer: Codable, Equatable, Sendable {
    public var name: String
    /// Folder patterns relative to the project: `App/UI/**`, `src/*/model/**`, or a plain folder (`App/UI`).
    public var paths: [String]
    /// A pure layer must not use UI, storage, network or process frameworks.
    public var pure: Bool?
    /// Why these folders are one layer at this place, in words; nil when nobody said.
    public var reason: String?

    /// A layer as the rules file declares it.
    public init(name: String, paths: [String], pure: Bool? = nil, reason: String? = nil) {
        self.name = name
        self.paths = paths
        self.pure = pure
        self.reason = reason
    }
}

/// The layers of a project, inner first: a layer must not depend on a layer below it in the list.
public struct AuditRules: Codable, Equatable, Sendable {
    /// The one rules file, in the project folder, so that it is read, edited and committed with the project.
    public static let fileName = "audit-rules.json"

    public var layers: [AuditLayer]

    /// Rules that declare `layers`, inner first.
    public init(layers: [AuditLayer]) {
        self.layers = layers
    }

    /// Why a rules file cannot be used, in words for the person.
    public struct Problem: Error, Equatable, Sendable {
        public let message: String

        /// A problem in words.
        public init(message: String) { self.message = message }
    }

    /// Reads the file's content. A file that is not the expected JSON, or declares nothing to check, is a problem with
    /// its reason, never an empty rule set.
    public static func parse(_ data: Data) -> Result<AuditRules, Problem> {
        decode(data).flatMap { rules in rules.problem.map(Result.failure) ?? .success(rules) }
    }

    /// The layers as the file has them, not judged yet.
    private static func decode(_ data: Data) -> Result<AuditRules, Problem> {
        do {
            return .success(try JSONDecoder().decode(AuditRules.self, from: data))
        } catch let DecodingError.keyNotFound(key, context) {
            let place = (context.codingPath.map(\.stringValue) + [key.stringValue]).joined(separator: ".")
            return .failure(Problem(message: "\(fileName) has no \"\(place)\"."))
        } catch let DecodingError.typeMismatch(_, context), let DecodingError.valueNotFound(_, context) {
            return .failure(Problem(message: "\(fileName): \"\(context.codingPath.map(\.stringValue).joined(separator: "."))\" has the wrong type."))
        } catch {
            return .failure(Problem(message: "\(fileName) is not valid JSON."))
        }
    }

    /// What a project's rules file says about its layers.
    public enum Declaration: Equatable, Sendable {
        /// There is no file, or it declares an empty list: the project has no layers.
        case none
        case layers(AuditRules)
        /// The file is there and cannot be used. It is the person's, and is not replaced without telling them.
        case unusable(Problem)
    }

    /// Reads what a rules file declares; `data` is nil when the project has none.
    public static func declared(in data: Data?) -> Declaration {
        guard let data else { return .none }
        switch decode(data) {
        case .success(let rules) where rules.layers.isEmpty: return .none
        case .success(let rules): return rules.problem.map(Declaration.unusable) ?? .layers(rules)
        case .failure(let problem): return .unusable(problem)
        }
    }

    /// Why these layers cannot be checked, or nil: the same judgement for a file that is read and for layers edited
    /// in the app before they are saved.
    public var problem: Problem? {
        let fileName = Self.fileName
        guard !layers.isEmpty else { return Problem(message: "\(fileName) declares no layers.") }
        var names: Set<String> = []
        for layer in layers {
            let name = layer.name.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return Problem(message: "\(fileName) has a layer without a name.") }
            guard names.insert(name).inserted else { return Problem(message: "\(fileName) names the layer \(name) twice.") }
            guard layer.paths.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
                return Problem(message: "\(fileName): the layer \(name) has no paths.")
            }
        }
        return nil
    }

    /// The file as MarkView writes it: one layer a line, so that the order reads top to bottom.
    public func text() -> String {
        func quoted(_ text: String) -> String {
            let data = try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes])
            return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        }
        let rows = layers.map { layer -> String in
            var row = "    { \"name\": \(quoted(layer.name)), \"paths\": [\(layer.paths.map(quoted).joined(separator: ", "))]"
            if layer.pure == true { row += ", \"pure\": true" }
            if let reason = layer.reason { row += ",\n      \"reason\": \(quoted(reason))" }
            return row + " }"
        }
        return "{\n  \"about\": \(quoted(Self.about)),\n  \"layers\": [\n\(rows.joined(separator: ",\n"))\n  ]\n}\n"
    }

    static let about = "Layers for MarkView's Audit, inner first: a layer must not depend on a layer below it in this list. "
        + "A file belongs to the layer of the longest path pattern that matches it. "
        + "A layer with \"pure\": true must not use UI, storage, network or process frameworks."
}

/// Matches paths against the layers' patterns. A file belongs to the layer of the longest pattern that matches it, so
/// `App/**` in one layer and `App/UI/**` in another say "the UI folder, and the rest of App"; of two equal ones the
/// layer that comes first takes it.
struct AuditLayerMatcher {
    private let patterns: [(layer: Int, length: Int, expression: NSRegularExpression)]
    private let literals: [String: Int]?

    init(_ rules: AuditRules) {
        // Code can supply thousands of exact paths. Match literal paths and their
        // ancestor prefixes directly while preserving the longest-match rule.
        if rules.layers.allSatisfy({ $0.paths.allSatisfy { !$0.contains("*") && !$0.contains("?") && Self.normalized($0) == $0 } }) {
            var lookup: [String: Int] = [:]
            for (i, layer) in rules.layers.enumerated() {
                for path in layer.paths where lookup[path] == nil { lookup[path] = i }
            }
            literals = lookup
            patterns = []
            return
        }
        literals = nil
        patterns = rules.layers.enumerated().flatMap { index, layer in
            layer.paths.compactMap { pattern in Self.expression(pattern).map { (index, pattern.count, $0) } }
        }
        .sorted { ($1.length, $0.layer) < ($0.length, $1.layer) }
    }

    func layer(of path: String) -> Int? {
        if let literals {
            var candidate = path[...]
            while !candidate.isEmpty {
                if let layer = literals[String(candidate)] { return layer }
                guard let slash = candidate.lastIndex(of: "/") else { break }
                candidate = candidate[..<slash]
            }
            return nil
        }
        let range = NSRange(path.startIndex..., in: path)
        return patterns.first { $0.expression.firstMatch(in: path, options: [], range: range) != nil }?.layer
    }

    /// `**` is any number of folders, `*` and `?` stay inside one name; a pattern without them is a folder or a file.
    static func expression(_ pattern: String) -> NSRegularExpression? {
        guard let pattern = normalized(pattern) else { return nil }
        var out = "^" + translation(of: pattern)
        if !pattern.contains("*"), !pattern.contains("?") { out += "(?:/.*)?" }
        return try? NSRegularExpression(pattern: out + "$")
    }

    /// What the spellings of one folder have in common: `App/UI`, `./App/UI/` and `App/UI/**` are the folder `App/UI`.
    static func folder(of pattern: String) -> String {
        var folder = normalized(pattern) ?? ""
        while folder.hasSuffix("/**") { folder.removeLast(3) }
        return folder
    }

    /// The pattern relative to the project, a trailing slash meaning everything below; nil for an empty one.
    private static func normalized(_ pattern: String) -> String? {
        var pattern = pattern.trimmingCharacters(in: .whitespaces)
        while pattern.hasPrefix("./") { pattern.removeFirst(2) }
        while pattern.hasPrefix("/") { pattern.removeFirst() }
        guard !pattern.isEmpty else { return nil }
        if pattern.hasSuffix("/") { pattern += "**" }
        return pattern
    }

    /// The pattern's wildcards and literals as a regular expression.
    private static func translation(of pattern: String) -> String {
        var out = ""
        var rest = pattern[...]
        while let character = rest.first {
            if rest.hasPrefix("**/") {
                out += "(?:.*/)?"
                rest = rest.dropFirst(3)
            } else if rest.hasPrefix("**") {
                out += ".*"
                rest = rest.dropFirst(2)
            } else {
                out += character == "*" ? "[^/]*" : character == "?" ? "[^/]" : NSRegularExpression.escapedPattern(for: String(character))
                rest = rest.dropFirst()
            }
        }
        return out
    }
}
