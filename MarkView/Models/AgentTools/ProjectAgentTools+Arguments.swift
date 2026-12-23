import Foundation

/// How the arguments of the project tools are read and checked, and which values each may take.
extension ProjectAgentTools {
    // MARK: - Arguments

    /// Why an argument is wrong, in words for the agent; nil when it is fine.
    struct Invalid: Error { let message: String }

    static let maxText = 20_000

    static func text(_ args: [String: Any], _ key: String, required: Bool = false) throws -> String {
        let value = (args[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if required && value.isEmpty { throw Invalid(message: "`\(key)` is required.") }
        if value.count > maxText { throw Invalid(message: "`\(key)` is too long (\(value.count) characters; the limit is \(maxText)).") }
        return value
    }

    static func list(_ args: [String: Any], _ key: String, limit: Int = 40) throws -> [String] {
        guard let raw = args[key] else { return [] }
        guard let items = raw as? [String] else { throw Invalid(message: "`\(key)` must be an array of strings.") }
        let cleaned = items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if cleaned.count > limit { throw Invalid(message: "`\(key)` has \(cleaned.count) items; the limit is \(limit).") }
        if let long = cleaned.first(where: { $0.count > 2_000 }) { throw Invalid(message: "An item of `\(key)` is too long: \(long.prefix(60))…") }
        return cleaned
    }

    static func choice(_ args: [String: Any], _ key: String, in allowed: [String], default fallback: String) throws -> String {
        guard let value = (args[key] as? String)?.trimmingCharacters(in: .whitespaces).lowercased(), !value.isEmpty else { return fallback }
        guard allowed.contains(value) else { throw Invalid(message: "`\(key)` must be one of: \(allowed.joined(separator: ", ")).") }
        return value
    }

    /// The `priority` of a feature tool: nil when it is not given, "" to clear it (only where `clearable`; elsewhere an empty
    /// value is as if not given), else one of `FeatureVocabulary.featurePriorities`.
    static func priority(_ args: [String: Any], clearable: Bool) throws -> String? {
        guard let raw = args["priority"] else { return nil }
        let allowed = FeatureVocabulary.featurePriorities.joined(separator: ", ")
        guard let text = raw as? String else { throw Invalid(message: "`priority` must be one of: \(allowed).") }
        let value = text.trimmingCharacters(in: .whitespaces).lowercased()
        if value.isEmpty { return clearable ? "" : nil }
        guard FeatureVocabulary.featurePriorities.contains(value) else {
            throw Invalid(message: "`priority` must be one of: \(allowed)" + (clearable ? "; an empty string clears it." : "."))
        }
        return value
    }

    /// A feature slug exactly as listed: no path parts.
    static func isPlainName(_ value: String) -> Bool {
        !value.isEmpty && !value.contains("/") && !value.contains("\\") && !value.hasPrefix(".") && !value.contains("..")
    }

    /// An issue named in `regression_of` or `related`: a feature slug or a bug key of the project.
    enum IssueName: Equatable {
        /// Empty: nothing named (clears the field when updating).
        case empty
        case feature(String)
        case bug(String)
        /// A bug naming itself.
        case itself
        case unknown(String)
    }

    static func issueName(_ raw: String, features: [String], bugs: [String], own: String? = nil) -> IssueName {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return .empty }
        if isPlainName(name), features.contains(name) { return .feature(name) }
        guard let key = bugs.first(where: { $0.uppercased() == name.uppercased() }) else { return .unknown(name) }
        return key.uppercased() == own?.uppercased() ? .itself : .bug(key)
    }

    /// Valid statuses for the object an id names ("REQ-003" → requirement statuses); nil for an unknown id.
    static func statuses(forObjectID id: String) -> [String]? {
        switch id.split(separator: "-").first.map(String.init) {
        case "REQ": return FeatureVocabulary.requirementStatuses
        case "Q": return FeatureVocabulary.questionStatuses
        case "DEC": return FeatureVocabulary.decisionStatuses
        case "F": return FeatureVocabulary.findingStatuses
        default: return nil
        }
    }

    /// Statuses an agent may set on a feature: never the implementation stages, which the app records.
    static let agentFeatureStatuses = ["idea", "exploring", "draft", "review", "ready"]
    /// Statuses that record a decision of the person: an agent sets them only when told to.
    static let personsStatuses: Set<String> = ["approved", "accepted", "rejected", "answered", "superseded"]
    /// Front matter keys of an object that hold ids of the same feature.
    static let linkKeys = ["depends_on", "decisions", "supersedes", "related", "blocking", "requirements", "questions", "produces", "refs"]
}
