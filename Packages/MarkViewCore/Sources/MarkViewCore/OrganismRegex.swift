import Foundation
import os

/// `NSRegularExpression` helpers shared by the Code Organism source scanners.
enum OrganismRegex {
    /// Compiles one of the scanners' constant patterns. A pattern that does not compile is logged and yields `nil`,
    /// so the scan that needs it finds nothing instead of stopping the whole model build.
    static func compile(_ pattern: String) -> NSRegularExpression? {
        do {
            return try NSRegularExpression(pattern: pattern)
        } catch {
            AppLog.index.error("Code Organism pattern did not compile: \(error.localizedDescription)")
            return nil
        }
    }

    static func matches(_ regex: NSRegularExpression, in line: String) -> Bool {
        regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
    }

    static func firstGroup(_ regex: NSRegularExpression, in text: String, group: Int = 1) -> String? {
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > group, let r = Range(match.range(at: group), in: text) else { return nil }
        return String(text[r])
    }

    static func firstNonEmptyGroup(_ match: NSTextCheckingResult, in text: String) -> String? {
        for idx in 1..<match.numberOfRanges {
            if let r = Range(match.range(at: idx), in: text), !text[r].isEmpty { return String(text[r]) }
        }
        return nil
    }

    static func allMatches(_ regex: NSRegularExpression, in text: String, group: Int) -> [String] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard match.numberOfRanges > group, let r = Range(match.range(at: group), in: text) else { return nil }
            return String(text[r])
        }
    }
}
