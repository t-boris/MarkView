import Foundation

/// One function of a file as an analysis measured it.
public struct DevelopmentFunctionMeasure: Equatable, Sendable {
    public var name: String
    public var loc: Int
    public var complexity: Int
    /// The function's own text; two measures with the same body are the same function unchanged.
    public var body: String

    /// The function `name` of `loc` lines with cyclomatic `complexity` and the text `body`.
    public init(name: String, loc: Int, complexity: Int, body: String) {
        self.name = name
        self.loc = loc
        self.complexity = complexity
        self.body = body
    }
}

/// One file as an analysis measured it. A nil `complexity` or `functions` says the file's language has no such
/// analysis, which is not the same as zero.
public struct DevelopmentFileMeasure: Equatable, Sendable {
    public var language: String
    public var loc: Int
    public var complexity: Int?
    public var functions: [DevelopmentFunctionMeasure]?

    /// A file in `language` of `loc` lines, with its complexity and functions where the language has them.
    public init(language: String, loc: Int, complexity: Int?, functions: [DevelopmentFunctionMeasure]?) {
        self.language = language
        self.loc = loc
        self.complexity = complexity
        self.functions = functions
    }
}

/// A function that was added, modified or removed since the session baseline.
public struct DevelopmentFunctionChange: Equatable, Codable, Sendable {
    public var name: String
    public var status: DevelopmentStatus
    public var locBefore: Int?
    public var locAfter: Int?
    public var complexityBefore: Int?
    public var complexityAfter: Int?
}

/// What the drill-down shows for one differing file.
public struct DevelopmentFileDetail: Equatable, Codable, Sendable {
    public var path: String
    public var status: DevelopmentStatus
    /// The file changed within the last 60 seconds.
    public var active: Bool
    /// Seconds since 1970 of the file's last change in this session.
    public var lastChange: Double?
    /// False until the file was analysed once in this session: only its file-level status is known then.
    public var analysed: Bool
    /// The analysis shown is older than the file's content.
    public var behind: Bool
    public var language: String?
    public var locBefore: Int?
    public var locAfter: Int?
    /// False when the file's language has no complexity analysis.
    public var complexitySupported: Bool?
    public var complexityBefore: Int?
    public var complexityAfter: Int?
    /// False when the file's language has no function recognition.
    public var functionsSupported: Bool?
    public var functions: [DevelopmentFunctionChange]?
}

/// The last successful analysis of one differing file: the baseline's side and the side of the content `fingerprint` names.
public struct DevelopmentFileAnalysis: Equatable, Sendable {
    public var fingerprint: String
    public var before: DevelopmentFileMeasure?
    public var after: DevelopmentFileMeasure?

    /// The analysis of the content `fingerprint` names, measured `before` (at the baseline) and `after` (now).
    public init(fingerprint: String, before: DevelopmentFileMeasure?, after: DevelopmentFileMeasure?) {
        self.fingerprint = fingerprint
        self.before = before
        self.after = after
    }
}

public enum DevelopmentDetails {
    /// The functions that differ between two analyses of a file. Functions are paired by name, those of the same name
    /// in their order; a pair with the same body is unchanged and is not listed.
    public static func functionChanges(
        before: [DevelopmentFunctionMeasure], after: [DevelopmentFunctionMeasure]
    ) -> [DevelopmentFunctionChange] {
        var earlier: [String: [DevelopmentFunctionMeasure]] = [:]
        for function in before { earlier[function.name, default: []].append(function) }
        var changes: [DevelopmentFunctionChange] = []
        for function in after {
            guard var same = earlier[function.name], !same.isEmpty else {
                changes.append(DevelopmentFunctionChange(
                    name: function.name, status: .added, locBefore: nil, locAfter: function.loc,
                    complexityBefore: nil, complexityAfter: function.complexity))
                continue
            }
            let old = same.removeFirst()
            earlier[function.name] = same
            guard old.body != function.body else { continue }
            changes.append(DevelopmentFunctionChange(
                name: function.name, status: .modified, locBefore: old.loc, locAfter: function.loc,
                complexityBefore: old.complexity, complexityAfter: function.complexity))
        }
        for function in before {
            guard var left = earlier[function.name], !left.isEmpty else { continue }
            let old = left.removeFirst()
            earlier[function.name] = left
            changes.append(DevelopmentFunctionChange(
                name: old.name, status: .removed, locBefore: old.loc, locAfter: nil,
                complexityBefore: old.complexity, complexityAfter: nil))
        }
        return changes
    }

    /// Whether a text in a brace language can be analysed: every `{` has its `}`. A half-written file fails this, and
    /// the view then keeps its last successful analysis. Braces in string literals and comments do not count.
    public static func hasBalancedBraces(_ text: String) -> Bool {
        var depth = 0
        var scanner = BraceScanner(Array(text.utf8))
        while let brace = scanner.next() {
            depth += brace
            if depth < 0 { return false }
        }
        return depth == 0
    }
}

/// Walks a source text and yields +1 for each `{` and -1 for each `}` outside string literals and comments.
private struct BraceScanner {
    private let bytes: [UInt8]
    private var index = 0

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    mutating func next() -> Int? {
        while index < bytes.count {
            let byte = bytes[index]
            switch byte {
            case UInt8(ascii: "{"): index += 1; return 1
            case UInt8(ascii: "}"): index += 1; return -1
            case UInt8(ascii: "\""), UInt8(ascii: "`"): skipLiteral(closing: byte)
            case UInt8(ascii: "/") where peek == UInt8(ascii: "/"): skipLine()
            case UInt8(ascii: "/") where peek == UInt8(ascii: "*"): skipBlockComment()
            default: index += 1
            }
        }
        return nil
    }

    private var peek: UInt8? { index + 1 < bytes.count ? bytes[index + 1] : nil }

    /// A literal ends at its closing quote; an unclosed one ends with its line.
    private mutating func skipLiteral(closing: UInt8) {
        index += 1
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "\\") { index += 2; continue }
            index += 1
            if byte == closing || (byte == UInt8(ascii: "\n") && closing != UInt8(ascii: "`")) { return }
        }
    }

    private mutating func skipLine() {
        while index < bytes.count, bytes[index] != UInt8(ascii: "\n") { index += 1 }
    }

    private mutating func skipBlockComment() {
        index += 2
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "*"), peek == UInt8(ascii: "/") { index += 2; return }
            index += 1
        }
    }
}

/// The last successful analysis of every differing file of a session. An analysis that fails or lags replaces
/// nothing: the view keeps showing the one before it and says that it is behind.
public struct DevelopmentAnalysisLedger: Sendable {
    private var analyses: [String: DevelopmentFileAnalysis] = [:]

    public init() {}

    /// Keep `analysis` as the last successful one of the file at `path`.
    public mutating func record(_ analysis: DevelopmentFileAnalysis, for path: String) {
        analyses[path] = analysis
    }

    /// Forget the files that no longer differ from the baseline.
    public mutating func keep(only paths: Set<String>) {
        analyses = analyses.filter { paths.contains($0.key) }
    }

    /// The differing files whose content is newer than their last successful analysis, or that have none.
    public func pending(_ changes: [DevelopmentFileChange]) -> [DevelopmentFileChange] {
        changes.filter { analyses[$0.path]?.fingerprint != $0.fingerprint }
    }

    /// Whether what is known about the inside of a differing file is older than its content.
    public func isBehind(_ change: DevelopmentFileChange) -> Bool {
        analyses[change.path]?.fingerprint != change.fingerprint
    }

    /// What the drill-down shows for a differing file: its status always, and its sizes, complexity and functions
    /// from its last successful analysis when there is one.
    public func detail(for change: DevelopmentFileChange, lastChange: Date?, active: Bool) -> DevelopmentFileDetail {
        var detail = DevelopmentFileDetail(
            path: change.path, status: change.status, active: active, lastChange: lastChange?.timeIntervalSince1970,
            analysed: false, behind: true)
        guard let analysis = analyses[change.path] else { return detail }
        let measure = analysis.after ?? analysis.before
        detail.analysed = true
        detail.behind = analysis.fingerprint != change.fingerprint
        detail.language = measure?.language
        detail.locBefore = analysis.before?.loc
        detail.locAfter = analysis.after?.loc
        detail.complexitySupported = measure?.complexity != nil
        detail.complexityBefore = analysis.before?.complexity
        detail.complexityAfter = analysis.after?.complexity
        detail.functionsSupported = measure?.functions != nil
        if measure?.functions != nil {
            detail.functions = DevelopmentDetails.functionChanges(
                before: analysis.before?.functions ?? [], after: analysis.after?.functions ?? [])
        }
        return detail
    }
}
