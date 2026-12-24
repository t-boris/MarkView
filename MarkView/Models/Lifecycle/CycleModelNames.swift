import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Model names

/// The name of an AI model as the tools write it, brought to one spelling so that `opus`, `claude-opus-5-5`, `Claude Opus 5.5` and
/// `anthropic/claude-opus-5.5` are one row of the comparison (REQ-005). A name that is not a known family is kept as written.
enum CycleModelNames {
    private static let families = ["fable": "Fable", "opus": "Opus", "sonnet": "Sonnet", "haiku": "Haiku"]

    struct Parsed: Equatable {
        let family: String
        /// "5.5"; nil for a bare family name such as `opus`.
        let version: String?
        var display: String { "Claude " + family + (version.map { " " + $0 } ?? "") }
    }

    static func parse(_ raw: String) -> Parsed? {
        var text = raw.lowercased()
        if let bracket = text.firstIndex(of: "[") { text = String(text[..<bracket]) }
        if let slash = text.lastIndex(of: "/") { text = String(text[text.index(after: slash)...]) }
        let tokens = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard let family = tokens.compactMap({ families[$0] }).first else { return nil }
        // `claude`, a family, version numbers (a date such as 20251101 is not one) and nothing else.
        let allowed = Set(["claude", "latest"] + families.keys)
        let numbers = tokens.filter { $0.allSatisfy(\.isNumber) && $0.count <= 3 }
        guard tokens.allSatisfy({ allowed.contains($0) || $0.allSatisfy(\.isNumber) }) else { return nil }
        return Parsed(family: family, version: numbers.isEmpty ? nil : numbers.joined(separator: "."))
    }

    /// One display name per item. A bare family (`opus`) takes the version of its family when the project has exactly one.
    static func resolve(_ raw: [String: String]) -> [String: String] {
        let parsed = raw.mapValues { parse($0) }
        var versions: [String: Set<String>] = [:]
        for case let value? in parsed.values { if let version = value.version { versions[value.family, default: []].insert(version) } }
        var result: [String: String] = [:]
        for (key, name) in raw {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            guard let value = parsed[key] ?? nil else { result[key] = trimmed; continue }
            if value.version == nil, let only = versions[value.family], only.count == 1, let version = only.first {
                result[key] = Parsed(family: value.family, version: version).display
            } else {
                result[key] = value.display
            }
        }
        return result
    }
}
