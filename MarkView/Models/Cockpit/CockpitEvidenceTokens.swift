import Foundation

// MARK: Fresh-evidence tokenization & matching (DEC-039)

/// What the latest failure says that the earlier ones did not.
struct CockpitFreshEvidence {
    let isExactRepeatOfPrior: Bool
    let novelTokens: Set<String>
    let hasNewEvidence: Bool

    init(failure: CockpitFailureReport) {
        let latestTokens = CockpitEvidenceTokens.informativeTokens(from: failure.combinedText, excludeNegatedApplicability: true)
        let priorTokens: Set<String> = failure.priorDetails.reduce(into: []) { acc, prior in
            acc.formUnion(CockpitEvidenceTokens.informativeTokens(from: prior, excludeNegatedApplicability: false))
        }
        let repeated = Self.repeatsPrior(failure)
        let novel: Set<String> = repeated
            ? []
            : Set(latestTokens.filter { token in !priorTokens.contains { CockpitEvidenceTokens.tokensMatch(token, $0) } })
        isExactRepeatOfPrior = repeated
        novelTokens = novel
        hasNewEvidence = !repeated && (failure.priorDetails.isEmpty ? !latestTokens.isEmpty : !novel.isEmpty)
    }

    /// How many of the words of `text` the new evidence names.
    func novelMatchCount(in text: String) -> Int {
        CockpitEvidenceTokens.informativeTokens(from: text, excludeNegatedApplicability: false).reduce(0) { count, token in
            novelTokens.contains { CockpitEvidenceTokens.tokensMatch(token, $0) } ? count + 1 : count
        }
    }

    private static func repeatsPrior(_ failure: CockpitFailureReport) -> Bool {
        let priors = Set(failure.priorDetails.map(CockpitEvidenceTokens.normalize).filter { !$0.isEmpty })
        guard !priors.isEmpty else { return false }
        if priors.contains(CockpitEvidenceTokens.normalize(failure.combinedText)) { return true }
        let detail = CockpitEvidenceTokens.normalize(failure.detail)
        return failure.explicitNeed == nil && !detail.isEmpty && priors.contains(detail)
    }
}

/// The words of a failure that tell one failure from another, and when two of them mean the same.
enum CockpitEvidenceTokens {
    private static let evidenceStopWords: Set<String> = [
        "the", "and", "for", "with", "from", "that", "this", "into", "onto", "after", "before",
        "still", "same", "failed", "failure", "failures", "fail", "fails", "failing",
        "error", "errors", "unable", "could", "cannot", "cant", "step", "steps",
        "attempt", "attempts", "attempted", "attempting", "remedy", "remedies", "recovery", "recover",
        "try", "trying", "tried", "retry", "retried", "retrying",
        "check", "checked", "checking", "checks", "prerequisite", "prerequisites",
        "blocked", "blocker", "blockers", "issue", "issues", "problem", "problems",
        "again", "already", "because", "without", "instead", "when", "while", "where", "what", "which",
        "there", "here", "have", "has", "had", "been", "being", "were", "was", "are", "not", "but",
        "all", "any", "one", "two", "three", "new", "none", "nothing", "more", "found",
        "persisted", "persists", "persisting", "remains", "remaining", "unknown", "generic", "other",
        "also", "further", "additional", "details", "detail", "output", "previous", "prior",
        "initial", "original", "first", "second", "third", "primary",
        "alternate", "alternative", "alternatives", "fallback", "fallbacks", "strategy", "strategies",
        "run", "running", "runs", "using", "use", "used", "fix", "fixed", "fixing",
        "repair", "repaired", "repairing", "only", "just", "did", "does", "didnt", "doesnt",
        "will", "would", "should", "may", "might", "must", "required", "require", "requires",
        "needed", "need", "needs", "available", "unavailable",
        "applicable", "applies", "apply", "applying", "evidence", "supports", "support", "supported",
        "supporting", "result", "results", "reported", "report", "reporting", "shows", "show", "showing",
        "unchanged", "identical", "repeated", "repeat", "locally", "feature", "project", "verify", "verified"
    ]

    private static let shortDomainTokens: Set<String> = [
        "ci", "db", "pr", "ip", "ca", "ui", "os", "io", "s3", "v1", "v2"
    ]

    private static let labeledIdentifierPrefixes: Set<String> = [
        "fallback", "remedy", "alternative", "alternate", "option", "strategy",
        "path", "plan", "method", "approach", "stage", "phase", "mode",
        "target", "profile", "backend", "mirror", "region", "tier", "route", "channel"
    ]

    private static let applicabilityNegationPhrases: [String] = [
        "no new evidence", "no evidence", "without new evidence", "without evidence",
        "does not support", "doesn't support", "not supported by evidence",
        "not applicable", "does not apply", "doesn't apply", "ruled out",
        "do not try", "don't try", "skip fallback", "skip alternate"
    ]

    static func normalize(_ text: String) -> String {
        text.lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    static func informativeTokens(from text: String, excludeNegatedApplicability: Bool) -> Set<String> {
        let clauses = excludeNegatedApplicability ? splitClauses(text) : [text]
        var tokens: Set<String> = []
        for clause in clauses {
            if excludeNegatedApplicability && negatesApplicability(clause) {
                continue
            }
            addTokens(ofClause: clause, into: &tokens)
        }
        return tokens
    }

    /// Where one clause of a report ends: a line, a sentence, a dash, or a turn such as ", but".
    private static let clauseEnd = try? NSRegularExpression(
        pattern: #"\r?\n|[;!?]+|\.(?=\s|$)|\s+[—–]\s+|,\s+(?:but|however|although|though|while)\b"#,
        options: [.caseInsensitive]
    )

    private static func splitClauses(_ text: String) -> [String] {
        let nsText = text as NSString
        let matches = clauseEnd?.matches(in: text, options: [], range: NSRange(location: 0, length: nsText.length)) ?? []
        guard !matches.isEmpty else { return [text] }
        var clauses: [String] = []
        var current = 0
        for match in matches {
            if match.range.location > current {
                clauses.append(nsText.substring(with: NSRange(location: current, length: match.range.location - current)))
            }
            current = match.range.location + match.range.length
        }
        if current < nsText.length {
            clauses.append(nsText.substring(from: current))
        }
        return clauses
    }

    private static func negatesApplicability(_ clause: String) -> Bool {
        let lower = clause.lowercased()
        return applicabilityNegationPhrases.contains { lower.contains($0) }
    }

    private static func addTokens(ofClause clause: String, into tokens: inout Set<String>) {
        let rawWords = clause.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let loweredWords = rawWords.map { $0.lowercased() }

        for (index, rawWord) in rawWords.enumerated() {
            if let identifier = labeledIdentifier(at: index, in: loweredWords) {
                tokens.insert(identifier)
            }
            addDomainTokenIfInformative(loweredWords[index], into: &tokens)
            // Also index camelCase sub-components (e.g. DerivedData -> derived, data; SwiftLint -> swift, lint).
            for part in splitCamelCase(rawWord) {
                addDomainTokenIfInformative(part.lowercased(), into: &tokens)
            }
        }
    }

    /// Explicit labeled identifiers such as "fallback B" or "alternative A".
    private static func labeledIdentifier(at index: Int, in words: [String]) -> String? {
        guard labeledIdentifierPrefixes.contains(words[index]), index + 1 < words.count else { return nil }
        let next = words[index + 1]
        guard next.count == 1, let scalar = next.unicodeScalars.first, CharacterSet.alphanumerics.contains(scalar) else { return nil }
        return "\(words[index])_\(next)"
    }

    private static func addDomainTokenIfInformative(_ token: String, into tokens: inout Set<String>) {
        if shortDomainTokens.contains(token) {
            tokens.insert(token)
            return
        }
        guard token.count >= 3, !evidenceStopWords.contains(token) else { return }
        tokens.insert(token)
    }

    private static func splitCamelCase(_ word: String) -> [String] {
        let chars = Array(word)
        guard chars.count >= 4 else { return [] }
        var parts: [String] = []
        var start = 0
        for i in 1..<chars.count {
            let prev = chars[i - 1]
            let curr = chars[i]
            let nextIsLower = (i + 1 < chars.count) && chars[i + 1].isLowercase
            if (prev.isLowercase && curr.isUppercase) || (prev.isUppercase && curr.isUppercase && nextIsLower) {
                parts.append(String(chars[start..<i]))
                start = i
            }
        }
        if start > 0 {
            parts.append(String(chars[start..<chars.count]))
        }
        return parts
    }

    /// An ending that `tokenStem` removes from a word of at least `minimumLength` characters.
    private struct SuffixRule {
        let suffix: String
        let minimumLength: Int
        var replacement = ""
        var exception: String?

        func stem(_ token: String) -> String? {
            guard token.count >= minimumLength, token.hasSuffix(suffix) else { return nil }
            if let exception, token.hasSuffix(exception) { return nil }
            return String(token.dropLast(suffix.count)) + replacement
        }
    }

    /// Tried in this order; the first rule that applies wins.
    private static let suffixRules: [SuffixRule] = [
        SuffixRule(suffix: "ies", minimumLength: 5, replacement: "y"),
        SuffixRule(suffix: "ing", minimumLength: 6),
        SuffixRule(suffix: "ed", minimumLength: 5),
        SuffixRule(suffix: "es", minimumLength: 5),
        SuffixRule(suffix: "s", minimumLength: 4, exception: "ss"),
        SuffixRule(suffix: "e", minimumLength: 5)
    ]

    private static func tokenStem(_ token: String) -> String {
        for rule in suffixRules {
            if let stem = rule.stem(token) { return stem }
        }
        return token
    }

    static func tokensMatch(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        // Composite label tokens like "fallback_a" vs "fallback_b" must only match exactly.
        if a.contains("_") || b.contains("_") { return false }
        if tokenStem(a) == tokenStem(b) { return true }
        // Handle "re-" prefix pairs such as build/rebuild, connect/reconnect, install/reinstall.
        if isRedone(a, of: b) || isRedone(b, of: a) { return true }
        // Handle past-tense "-d" forms against compound roots (e.g. "timed" <-> "timeout").
        if isPastTense(a, rootOf: b) || isPastTense(b, rootOf: a) { return true }
        return sharesStart(a, b)
    }

    /// Stem-prefix matches (e.g. cert/certificate, lint/linting, port/ports, config/configuration, migrat/migration).
    private static func sharesStart(_ a: String, _ b: String) -> Bool {
        let shorter = a.count <= b.count ? a : b
        let longer = a.count <= b.count ? b : a
        if shorter.count >= 4 && longer.hasPrefix(shorter) { return true }

        return sharedPrefixLength(a, b) >= 5
    }

    private static func isRedone(_ word: String, of other: String) -> Bool {
        word.hasPrefix("re") && word.count >= 6 && tokenStem(String(word.dropFirst(2))) == tokenStem(other)
    }

    private static func isPastTense(_ word: String, rootOf other: String) -> Bool {
        word.hasSuffix("d") && word.count >= 5 && other.hasPrefix(word.dropLast())
    }

    private static func sharedPrefixLength(_ a: String, _ b: String) -> Int {
        var count = 0
        for (ca, cb) in zip(a, b) {
            if ca != cb { break }
            count += 1
        }
        return count
    }
}
