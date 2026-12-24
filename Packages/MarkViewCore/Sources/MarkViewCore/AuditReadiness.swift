import Foundation

// Audit: AI readiness of files and modules. What makes a production source file expensive for an AI assistant to read and
// change, measured with every run and with no assistant call: its size in tokens, the files that have to be read with it,
// long functions, lines an exact-text edit cannot address, type names that are not unique, a missing word about its
// purpose and a missing test. These are stated heuristics, not a prediction of an assistant's speed.

/// The limits the readiness numbers are compared with. One table, so the section, the findings and the report agree.
public enum AuditReadinessLimits {
    /// Estimated tokens of one file: over `high` an assistant cannot read the file in one go.
    public static let tokens = AuditLimit(warning: 12_500, high: 25_000)
    /// Other project files a file uses, which have to be read to change it.
    public static let uses = AuditLimit(warning: 15, high: 30)
    /// Functions of a file that are over the length threshold.
    public static let longFunctions = AuditLimit(warning: 0, high: 5)
    /// Non-trivial lines that occur more than once in a file.
    public static let repeatedLines = AuditLimit(warning: 20, high: 60)
    /// The shortest line, without the space around it, that counts as non-trivial.
    public static let nonTrivialLine = 16
    static let bytesPerToken = 4

    /// The estimate every number of tokens here is: the size of the text in bytes divided by four.
    public static func tokens(in text: String) -> Int { (text.utf8.count + bytesPerToken - 1) / bytesPerToken }
}

/// One thing that makes a file expensive for an assistant, with its number in words.
public struct AuditReadinessReason: Equatable, Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable {
        case tokens, uses, longFunctions, repeatedLines, purpose, test, duplicateType
    }

    public let kind: Kind
    public let level: AuditLevel
    /// "41,200 tokens: 1.6 times what an assistant reads in one go".
    public let text: String
    /// What to do about it.
    public let recommendation: String
    /// The number the next run measures when it is done.
    public let goal: String

    public var id: String { kind.rawValue }
}

/// What one production source file costs an assistant.
public struct AuditFileReadiness: Codable, Equatable, Sendable, Identifiable {
    public let path: String
    /// The size of the file in estimated tokens.
    public let tokens: Int
    /// Other project files the file uses; nil for a language whose uses are not resolved.
    public let uses: Int?
    /// Project files that use the file; nil for a language whose uses are not resolved.
    public let usedBy: Int?
    /// Functions over the length threshold; nil for a language with no function reader.
    public let longFunctions: Int?
    /// Non-trivial lines that occur more than once in the file.
    public let repeatedLines: Int
    /// A comment before the first declaration or on the main type says what the file is for.
    public let purposeStated: Bool
    /// A test file of the project names one of its types or functions.
    public let testNamesIt: Bool
    /// The names of its types that another file declares too.
    public let duplicateTypes: [String]
    /// The type the file is about, or "" when it declares none.
    public let mainType: String

    public var id: String { path }

    /// How far each measure is past its limit.
    public func level(of kind: AuditReadinessReason.Kind) -> AuditLevel {
        switch kind {
        case .tokens: return AuditReadinessLimits.tokens.level(of: tokens)
        case .uses: return AuditReadinessLimits.uses.level(of: uses ?? 0)
        case .longFunctions: return AuditReadinessLimits.longFunctions.level(of: longFunctions ?? 0)
        case .repeatedLines: return AuditReadinessLimits.repeatedLines.level(of: repeatedLines)
        case .purpose: return purposeStated ? .ok : .warning
        case .test: return testNamesIt ? .ok : .warning
        case .duplicateType: return duplicateTypes.isEmpty ? .ok : .warning
        }
    }

    /// How many reasons the file has at `level`.
    public func reasonCount(at level: AuditLevel) -> Int {
        AuditReadinessReason.Kind.allCases.reduce(0) { self.level(of: $1) == level ? $0 + 1 : $0 }
    }

    /// Hard for an assistant: at least one reason past its high limit.
    public var isHard: Bool { reasonCount(at: .high) > 0 }
    public var hasReason: Bool { AuditReadinessReason.Kind.allCases.contains { level(of: $0) > .ok } }

    /// Worst first: more high reasons, then more warnings, then the larger file.
    static func isWorse(_ left: AuditFileReadiness, than right: AuditFileReadiness) -> Bool {
        (right.reasonCount(at: .high), right.reasonCount(at: .warning), right.tokens, left.path)
            < (left.reasonCount(at: .high), left.reasonCount(at: .warning), left.tokens, right.path)
    }
}

/// A type name more than one production file declares.
public struct AuditDuplicateType: Codable, Equatable, Sendable, Identifiable {
    public let name: String
    /// Every declaration: the file and its line.
    public let places: [AuditEvidence]

    public var id: String { name }
    public var files: [String] { places.map(\.path) }
}

/// The numbers of the section's cards, for the whole project or for a set of files.
public struct AuditReadinessTotals: Equatable, Sendable {
    public var files = 0
    /// Files with at least one reason past its high limit.
    public var hard = 0
    /// Files over what an assistant reads in one go.
    public var tooLarge = 0
    /// Files over half of that, and not over it.
    public var large = 0
    public var noPurpose = 0
    public var noTest = 0
    /// Type names declared in more than one file.
    public var duplicateNames = 0
}

/// The AI readiness a run measured (REQ-001, REQ-003). A run from before the feature has none.
public struct AuditReadiness: Codable, Equatable, Sendable {
    /// The production files, worst first: by the number and level of their reasons. Test, generated and skipped files are not here.
    public var files: [AuditFileReadiness]
    /// The type names declared in more than one file, the most declared first.
    public var duplicates: [AuditDuplicateType]
    /// Languages of the project whose uses are not resolved: their files have no "files to read".
    public var notCovered: [String]
    /// The length a function is "long" over: the limit of the long-function rule in this run.
    public var functionLength: Int
    /// What the project gives an assistant before it reads code; nil when the run did not look (a watched change of the files).
    public var project: AuditProjectReadiness?

    /// The measured parts of a run; the files in any order.
    public init(files: [AuditFileReadiness] = [], duplicates: [AuditDuplicateType] = [], notCovered: [String] = [],
                functionLength: Int = AuditThresholds.functionLength.warning, project: AuditProjectReadiness? = nil) {
        self.files = files.sorted(by: AuditFileReadiness.isWorse)
        self.duplicates = duplicates
        self.notCovered = notCovered
        self.functionLength = functionLength
        self.project = project
    }

    /// The cards' numbers of the files `inScope` accepts; nil is the whole project.
    public func totals(inScope: ((String) -> Bool)? = nil) -> AuditReadinessTotals {
        var totals = AuditReadinessTotals()
        for file in files where inScope?(file.path) != false {
            totals.files += 1
            if file.isHard { totals.hard += 1 }
            switch file.level(of: .tokens) {
            case .high: totals.tooLarge += 1
            case .warning: totals.large += 1
            case .ok: break
            }
            if !file.purposeStated { totals.noPurpose += 1 }
            if !file.testNamesIt { totals.noTest += 1 }
        }
        totals.duplicateNames = duplicates(inScope: inScope).count
        return totals
    }

    /// The duplicate names with a declaration in scope.
    public func duplicates(inScope: ((String) -> Bool)?) -> [AuditDuplicateType] {
        guard let inScope else { return duplicates }
        return duplicates.filter { $0.files.contains(where: inScope) }
    }

    /// How tokens are estimated and what the numbers mean, as the section and the report state it.
    public var method: [String] {
        let tokens = AuditReadinessLimits.tokens
        var lines = [
            "Tokens are estimated as the size of the file in bytes ÷ \(AuditReadinessLimits.bytesPerToken) (about four characters of code to a token). "
                + "Over \(tokens.high.formatted()) an assistant cannot read the file in one go; over \(tokens.warning.formatted()) is a warning.",
            "Files to read: the other project files the file uses, read the way the dependency rule reads them "
                + "(warning over \(AuditReadinessLimits.uses.warning), high over \(AuditReadinessLimits.uses.high)).",
            "Long functions: functions over \(functionLength) lines (high over \(AuditReadinessLimits.longFunctions.high) of them). "
                + "Repeated lines: lines of \(AuditReadinessLimits.nonTrivialLine) characters or more that occur more than once in the file, "
                + "which an exact-text edit cannot address (warning over \(AuditReadinessLimits.repeatedLines.warning), high over \(AuditReadinessLimits.repeatedLines.high)).",
            "Purpose stated: a comment before the first declaration, or on the main type, says what the file is for; a licence or "
                + "\"created by\" header does not. Test names it: a test file contains the name of one of the file's types, of one of its "
                + "functions when it declares no type, or of the file when it declares neither.",
        ]
        if !notCovered.isEmpty { lines.append("Not covered, uses not resolved: \(notCovered.joined(separator: ", ")).") }
        lines.append("Test, generated and skipped files are not ranked. The order is by the number and level of reasons; there is no single score.")
        return lines
    }
}

extension AuditFileReadiness {
    /// Every reason of the file, the worst first, each with what to do and the number that says it is done.
    public func reasons(functionLength: Int) -> [AuditReadinessReason] {
        let found = AuditReadinessReason.Kind.allCases.compactMap { kind -> AuditReadinessReason? in
            let level = level(of: kind)
            guard level > .ok else { return nil }
            let words = words(for: kind, functionLength: functionLength)
            return AuditReadinessReason(kind: kind, level: level, text: words.text, recommendation: words.recommendation, goal: words.goal)
        }
        // A stable sort: reasons of one level stay in the order of the kinds.
        return found.enumerated().sorted { ($1.element.level.rawValue, $0.offset) < ($0.element.level.rawValue, $1.offset) }.map(\.element)
    }

    private var name: String { (path as NSString).lastPathComponent }
    private var subject: String { mainType.isEmpty ? name : mainType }

    private func words(for kind: AuditReadinessReason.Kind, functionLength: Int) -> (text: String, recommendation: String, goal: String) {
        switch kind {
        case .tokens: return tokenWords
        case .uses:
            let limit = AuditReadinessLimits.uses.warning
            return ("\(uses ?? 0) files to read to change it" + (usedBy.map { "; \($0.formatted()) files use it" } ?? ""),
                    "Split the file along its types or extensions, so that each part uses fewer other files.",
                    "files to read of \(path) ≤ \(limit) (now \(uses ?? 0))")
        case .longFunctions:
            return ("\(longFunctions ?? 0) function\(longFunctions == 1 ? "" : "s") over \(functionLength) lines",
                    "Split the file along its types or extensions, and the long functions into smaller ones with one purpose each.",
                    "functions over \(functionLength) lines in \(path) = 0 (now \(longFunctions ?? 0))")
        case .repeatedLines:
            return ("\(repeatedLines) repeated lines, which an exact-text edit cannot address",
                    "Split the file along its types or extensions, moving the repeated code into one function.",
                    "repeated lines of \(path) ≤ \(AuditReadinessLimits.repeatedLines.warning) (now \(repeatedLines))")
        case .purpose:
            return ("No stated purpose: no comment before the first declaration" + (mainType.isEmpty ? "" : " or on \(mainType)"),
                    "State the purpose at the top of the file: two lines on what \(subject) is for.",
                    "purpose stated of \(path) = yes")
        case .test:
            return ("No test names it: an assistant cannot check its change",
                    "Add a test that names \(subject).",
                    "test names \(path) = yes")
        case .duplicateType:
            let names = duplicateTypes.joined(separator: ", ")
            return ("Declares \(names), which another file declares too",
                    "Rename or merge the duplicate type \(names).",
                    "type names of \(path) declared in another file = 0 (now \(duplicateTypes.count))")
        }
    }

    private var tokenWords: (text: String, recommendation: String, goal: String) {
        let limits = AuditReadinessLimits.tokens
        let times = (Double(tokens) / Double(limits.high) * 10).rounded() / 10
        let text = tokens > limits.high
            ? "\(tokens.formatted()) tokens: \(times) times what an assistant reads in one go; it works on this file in pieces"
            : "\(tokens.formatted()) tokens: over half of what an assistant reads in one go"
        return (text, "Split the file along its types or extensions, each part under \(limits.warning.formatted()) tokens.",
                "tokens of \(path) and of every file split from it ≤ \(limits.warning.formatted()) (now \(tokens.formatted()))")
    }
}
