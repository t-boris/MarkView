import CryptoKit
import Foundation
import MarkViewCore

/// Front matter identifies a feature regardless of where the document lives.
struct FeatureEvidence: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let path: String
    let detail: String
    var truncated: Bool? = nil

    static func read(root: URL, modules: ArchView) -> [Self] {
        let canonical = ProjectPaths.canonical(root)
        var found: [String: Self] = [:]
        for file in modules.nodes where file.language == "markdown" && file.kind == "file" {
            guard let path = file.path, case .success(let text) = AuditSource.text(of: path, canonicalRoot: canonical) else { continue }
            let (fields, body) = FrontMatter.split(text)
            guard fields["type"]?.string == "feature", let id = fields["id"]?.string, !id.isEmpty,
                  let title = fields["title"]?.string, !title.isEmpty else { continue }
            let clipped = excerpt(from: body, title: title)
            found[id] = Self(id: id, title: title, path: path, detail: clipped.detail,
                             truncated: clipped.truncated ? true : nil)
        }
        return found.values.sorted { $0.id < $1.id }
    }

    /// Produces a coherent Markdown excerpt: strips a redundant leading H1 matching `title` and clips only at a
    /// paragraph, sentence, or word boundary outside unclosed links, images, or code fences.
    static func excerpt(from body: String, title: String, limit: Int = 720) -> (detail: String, truncated: Bool) {
        let cleaned = stripLeadingTitle(body, matching: title)
        guard !cleaned.isEmpty else { return ("", false) }
        guard cleaned.count > limit else { return (cleaned, false) }

        var cutIndex = cleaned.index(cleaned.startIndex, offsetBy: limit)
        // Avoid slicing inside an open fenced code block.
        let prefix = String(cleaned[..<cutIndex])
        let fenceLines = prefix.components(separatedBy: "\n").filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
        if fenceLines.count % 2 == 1, let fenceRange = prefix.range(of: "```", options: .backwards) {
            cutIndex = cleaned.index(cleaned.startIndex, offsetBy: prefix.distance(from: prefix.startIndex, to: fenceRange.lowerBound))
        }
        // Avoid slicing inside an unclosed Markdown link or image `[text](url)` / `![alt](url)`.
        cutIndex = retreatBeforeUnclosedLink(in: cleaned, limit: cutIndex)

        let safe = String(cleaned[..<cutIndex])
        let minLength = max(80, limit / 3)
        var chosen: String?

        // 1. Prefer a paragraph boundary.
        if let para = safe.range(of: "\n\n", options: .backwards) {
            let candidate = trimTrailingHeadings(String(safe[..<para.lowerBound]))
            if candidate.count >= minLength { chosen = candidate }
        }
        // 2. Otherwise prefer a sentence boundary.
        if chosen == nil, let sentence = lastSentenceEnd(in: safe, minLength: minLength) {
            let candidate = trimTrailingHeadings(String(safe[..<sentence]))
            if candidate.count >= minLength { chosen = candidate }
        }
        // 3. Otherwise fall back to a clean word boundary (never mid-word).
        if chosen == nil {
            if let space = safe.lastIndex(where: { $0.isWhitespace }) {
                chosen = trimTrailingHeadings(String(safe[..<space]))
            } else {
                chosen = safe.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        let finalText = (chosen ?? safe).trimmingCharacters(in: .whitespacesAndNewlines)
        return (finalText.isEmpty ? safe.trimmingCharacters(in: .whitespacesAndNewlines) : finalText, true)
    }

    private static func stripLeadingTitle(_ body: String, matching title: String) -> String {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = trimmed.components(separatedBy: "\n")
        guard let first = lines.first else { return "" }
        let stripped = first.trimmingCharacters(in: .whitespaces)
        guard stripped.hasPrefix("# ") else { return trimmed }
        let heading = stripped.dropFirst(2).trimmingCharacters(in: .whitespacesAndNewlines)
        if heading.caseInsensitiveCompare(title.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame {
            return lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    private static func retreatBeforeUnclosedLink(in text: String, limit: String.Index) -> String.Index {
        let prefix = String(text[..<limit])
        // Check from the last '[' or '![' forward: if not closed with `](...)`, step back before it.
        guard let openBracket = prefix.lastIndex(of: "[") else { return limit }
        let start = openBracket > prefix.startIndex && prefix[prefix.index(before: openBracket)] == "!"
            ? prefix.index(before: openBracket) : openBracket
        let tail = prefix[openBracket...]
        guard let closeBracket = tail.firstIndex(of: "]") else {
            return text.index(text.startIndex, offsetBy: prefix.distance(from: prefix.startIndex, to: start))
        }
        let after = tail.index(after: closeBracket)
        if after == tail.endIndex || (tail[after] == "(" && tail[after...].firstIndex(of: ")") == nil) {
            return text.index(text.startIndex, offsetBy: prefix.distance(from: prefix.startIndex, to: start))
        }
        return limit
    }

    private static func lastSentenceEnd(in text: String, minLength: Int) -> String.Index? {
        var best: String.Index?
        var idx = text.startIndex
        while idx < text.endIndex {
            let ch = text[idx]
            if ch == "." || ch == "!" || ch == "?" {
                let next = text.index(after: idx)
                let endsSentence = next == text.endIndex || text[next].isWhitespace
                if endsSentence, text.distance(from: text.startIndex, to: next) >= minLength {
                    best = next
                }
            }
            idx = text.index(after: idx)
        }
        return best
    }

    private static func trimTrailingHeadings(_ text: String) -> String {
        var lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        while let last = lines.last {
            let trimmed = last.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                lines.removeLast()
            } else {
                break
            }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Independent functional and physiological interpretations. Only resolved, stable
/// source identities are persisted, never the short aliases used in prompts.
struct ArchitectureInterpretation: Codable, Sendable {
    struct Capability: Codable, Sendable {
        var id: String
        var name: String
        var purpose: String
        var parent: String
        var layer: String
        var sources: [String]
        var features: [String]
        var uses: [String]
        var partial: Bool
        var importance: String? = nil
    }

    struct Organ: Codable, Sendable {
        var id: String
        var name: String
        var purpose: String
        var members: [String]
        var system: String? = nil
        var role: String? = nil
    }

    var capabilities: [Capability]
    var organs: [Organ]
    var signature: String?

    /// Reject incomplete trees as a unit. No fabricated parents or unknown references.
    func resolved(in input: InterpretationInput) throws -> Self {
        var result = self
        let ids = Set(capabilities.map(\.id))
        let parents = Dictionary(capabilities.map { ($0.id, $0.parent) }, uniquingKeysWith: { first, _ in first })
        let invalid = DiagramAI.Failure.unusable(["Invalid functional hierarchy, organ membership or source evidence"])
        guard ids.count == capabilities.count, !ids.contains(""), !ids.isEmpty else { throw invalid }
        var backed = Set<String>()
        for (i, item) in capabilities.enumerated() {
            guard !item.name.isEmpty, !item.uses.contains(item.id), ids.isSuperset(of: item.uses),
                  item.sources.allSatisfy({ input.sources[$0] != nil }),
                  item.features.allSatisfy({ input.documents[$0] != nil }) else { throw invalid }
            result.capabilities[i].sources = Array(Set(item.sources.flatMap { input.sources[$0] ?? [] })).sorted()
            result.capabilities[i].features = item.features.compactMap { input.documents[$0] }
            var cursor = item.id, seen = Set<String>()
            while !cursor.isEmpty {
                guard seen.insert(cursor).inserted, let parent = parents[cursor] else { throw invalid }
                cursor = parent
            }
            if !item.sources.isEmpty || !item.features.isEmpty { backed.formUnion(seen) }
        }
        guard backed == ids, input.sources.isEmpty || capabilities.contains(where: { !$0.sources.isEmpty }) else { throw invalid }
        var assigned = Set<String>(), organIDs = Set<String>()
        for (i, organ) in organs.enumerated() {
            guard !organ.id.isEmpty, organIDs.insert(organ.id).inserted, !organ.name.isEmpty, !organ.members.isEmpty,
                  organ.members.allSatisfy({ input.modules[$0] != nil && assigned.insert($0).inserted }) else { throw invalid }
            let system = organ.system?.trimmingCharacters(in: .whitespacesAndNewlines)
            result.organs[i].system = system?.isEmpty == false ? system : nil
            result.organs[i].members = organ.members.compactMap { input.modules[$0] }
        }
        result.signature = input.signature
        return result
    }
}

/// Small, locally verifiable aliases keep long project-relative paths out of AI answers.
struct InterpretationInput: Sendable {
    var sources: [String: [String]] = [:]
    var documents: [String: String] = [:]
    var modules: [String: String] = [:]
    var evidence: [String] = []
    var context: [String] = []
    let signature: String

    init(index: SourceIndexSnapshot, files: [String], features: [FeatureEvidence], model: CodeArchitectureModel?) {
        signature = index.id
        for (i, feature) in features.enumerated() {
            let key = "f\(i)"
            documents[key] = feature.id
            context.append("\(key) \(feature.title) — \(feature.detail.prefix(180))")
        }
        for (i, group) in index.groups.enumerated() {
            let key = "m\(i)"
            modules[key] = group.id
            let samples = group.paths.prefix(5).flatMap { index.declarations(in: $0).prefix(3).map(\.qualifiedName) }
            context.append("\(key) \(group.name) [\(group.layer ?? "")] " + samples.joined(separator: ", "))
        }
        for (i, component) in (model?.components ?? []).enumerated() {
            let key = "t\(i)"
            modules[key] = "technical:" + component.id
            context.append("\(key) \(component.name) — \(component.purpose) [\(component.layer)]")
        }
        let calls = Dictionary(grouping: index.relations.filter { $0.kind == .calls }, by: \.sourceDeclaration)
        for path in files.sorted() {
            let revision = index.revision(of: path) ?? ""
            let partition = SHA256.hash(data: Data(path.utf8)).prefix(3).map { String(format: "%02x", $0) }.joined()
            for symbol in index.declarations(in: path) where symbol.kind != .property {
                let digest = SHA256.hash(data: Data((symbol.id + revision).utf8))
                let key = "s" + partition + digest.prefix(5).map { String(format: "%02x", $0) }.joined()
                sources[key] = [symbol.id]
                let targets = (calls[symbol.id] ?? []).prefix(8).map(\.name)
                evidence.append(key + " " + symbol.qualifiedName + (targets.isEmpty ? "" : " calls " + targets.joined(separator: ",")))
            }
        }
    }
}
