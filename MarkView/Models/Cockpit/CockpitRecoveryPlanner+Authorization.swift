import Foundation

/// Telling a real external authentication challenge from text that only mentions one.
extension CockpitRecoveryPlanner {
    /// Clause- and negation-aware classifier for real external authentication / authorization challenges.
    /// Negated statements (e.g. "No credentials are required") and code/lint/test symbols
    /// (e.g. "SwiftLint warning in OAuthClient.swift", "testAuthorizationHeader failed") return false.
    static func requiresExternalAuthorization(_ text: String) -> Bool {
        for rawClause in splitClauses(text) {
            let trimmed = rawClause.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let lower = trimmed.lowercased()

            // Skip clauses that explicitly negate needing credentials/auth/external approval.
            if isAuthNegationClause(lower) {
                continue
            }

            // Strong standalone authentication/authorization challenge signals.
            if matchesStrongAuthChallenge(lower) {
                return true
            }

            // Exclude lint/compiler/unit-test diagnostics referencing source files or symbols
            // when no strong standalone auth challenge matched.
            if isCodeDiagnosticClause(lower) {
                continue
            }

            // Strip source-code file references (e.g. credentials.swift, auth.ts) before pairwise checks.
            let sanitized = stripSourceFileReferences(lower)
            if matchesPairwiseAuthChallenge(sanitized) {
                return true
            }
        }
        return false
    }

    /// Every pattern here is a constant of this file, so one that does not compile is a programming error.
    private static func makeRegex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            preconditionFailure("Authorization pattern does not compile: \(pattern): \(error)")
        }
    }

    private static let clauseSplitRegex = makeRegex(
        #"\r?\n|[;!?]+|\.(?=\s|$)|\s+[—–]\s+|,\s+(?:but|however|although|though|while)\b"#,
        options: [.caseInsensitive]
    )

    private static let authNegationRegexes: [NSRegularExpression] = [
        #"\bno\s+(?:external\s+)?(?:credentials?|auth(?:entication|orization)?|login|sign[- ]?in|api\s+keys?|tokens?|secrets?|approvals?|account\s+access)(?:\s+(?:or|and)\s+(?:credentials?|auth(?:entication|orization)?|login|sign[- ]?in|api\s+keys?|tokens?|secrets?|approvals?))?\s+(?:(?:is|are)\s+)?(?:required|needed|necessary)\b"#,
        #"\b(?:requires?|needs?)\s+no\s+(?:external\s+)?(?:credentials?|auth(?:entication|orization)?|login|sign[- ]?in|api\s+keys?|tokens?|secrets?|approvals?|account\s+access)\b"#,
        #"\b(?:does\s+not|doesn't|do\s+not|don't|did\s+not|didn't)\s+(?:require|need)\s+(?:any\s+|an?\s+|external\s+)?(?:credentials?|auth(?:entication|orization)?|login|sign[- ]?in|api\s+keys?|tokens?|secrets?|approvals?|account\s+access)\b"#,
        #"\b(?:credentials?|auth(?:entication|orization)?|login|sign[- ]?in|api\s+keys?|tokens?|secrets?|external\s+approvals?|external\s+authorization)\s+(?:(?:is|are)\s+)?not\s+(?:required|needed|necessary)\b"#,
        #"\bnot\s+(?:an?\s+)?(?:external\s+)?(?:auth(?:entication|orization)?|credentials?|login|permissions?)\s+(?:error|failure|challenge|issue|problem|blocker)\b"#,
        #"(?:учётн\p{L}*|учетн\p{L}*|авторизац\p{L}*|аутентификац\p{L}*|токен\p{L}*|вход|подтверждени\p{L}*)(?:\s+данн\p{L}*)?\s+не\s+(?:требу\p{L}*|нужн\p{L}*)"#,
        #"не\s+(?:требу\p{L}*|нужн\p{L}*)\s+(?:никак\p{L}*\s+)?(?:учётн\p{L}*|учетн\p{L}*|авторизац\p{L}*|аутентификац\p{L}*|токен\p{L}*|вход|подтверждени\p{L}*)"#
    ].map { makeRegex($0) }

    private static let withoutAuthRegex = makeRegex(
        #"\bwithout\s+(?:any\s+|an?\s+)?(?:credentials?|auth(?:entication|orization)?|login|sign[- ]?in|api\s+keys?|tokens?|secrets?)\b"#
    )
    private static let withoutAuthBlockerRegex = makeRegex(
        #"\b(?:cannot|can't|unable|failed|denied|rejected|forbidden|unauthorized|unauthenticated|401|403|blocked|missing)\b"#
    )
    private static let russianWithoutAuthRegex = makeRegex(
        #"(?:^|\s)без\s+(?:авторизац\p{L}*|аутентификац\p{L}*|учётн\p{L}*|учетн\p{L}*|токен\p{L}*)"#
    )
    private static let russianWithoutBlockerRegex = makeRegex(
        #"невозможно|нельзя|ошибк|отказан|запрещ"#
    )

    private static let strongAuthPhrases: [String] = [
        "sign-in required", "sign in required", "sign-in is required", "sign in is required",
        "login required", "log in required", "login is required", "log in is required",
        "authentication required", "authentication is required",
        "authorization required", "authorization is required",
        "requires authorization", "requires external authorization", "requires read-only authorization",
        "requires authentication", "requires credentials", "requires login", "requires sign-in",
        "credentials required", "credentials are required", "missing credentials", "invalid credentials",
        "expired credentials", "credentials expired",
        "api key required", "api key is required", "missing api key", "invalid api key", "expired api key",
        "two-factor", "one-time code", "one-time password", "otp required", "sso login",
        "redirected to sign-in", "redirected to login",
        "401 unauthorized", "http 401", "403 forbidden", "http 403",
        "permission denied by remote", "gh auth login", "not logged into",
        "account access required", "broker qualification", "redacted evidence",
        "external approval", "external authorization", "approve broker access", "grant read-only",
        "требуется авторизац", "необходима авторизац", "нужна авторизац", "войдите в аккаунт",
        "учётные данные недействительн", "учетные данные недействительн", "доступ к аккаунту",
        "внешнее подтверждени", "код подтверждени"
    ]

    private static let strongAuthRegexes: [NSRegularExpression] = [
        #"\b(?:2fa|mfa)\b"#,
        #"\bno\s+(?:valid\s+|cached\s+|active\s+|stored\s+|configured\s+)?(?:credentials?|auth(?:entication|orization)?(?:\s+token)?|api\s+keys?|oauth(?:\s+token)?|bearer\s+token|access\s+token)\s+(?:found|configured|present|available|set)\b"#
    ].map { makeRegex($0) }

    private static let sourceFileRefRegex = makeRegex(
        #"\b[\w./-]+\.(?:swift|ts|tsx|js|jsx|mjs|cjs|py|go|rb|rs|java|kt|kts|m|mm|h|hpp|c|cpp|cc|cs|php|xcworkspace|xcodeproj)\b(?::\d+(?::\d+)?)?"#
    )
    private static let codeDiagnosticMarkers: [String] = [
        "swiftlint", "architecture-lint", "eslint", "pylint", "flake8", "ruff", "golangci-lint",
        "compiler error", "typecheck", "xctest", "assertion failed", "test case"
    ]
    private static let sourceLineDiagnosticRegex = makeRegex(
        #"\.(?:swift|ts|tsx|js|jsx|py|go|rb|rs|java|kt):\d+"#
    )

    private static let strictAuthNounRegex = makeRegex(
        #"\b(?:credentials?|authorization|authorize|authentication|authenticate|api\s+key|oauth|account\s+access|sign[- ]?in|log[- ]?in|(?:auth|access|refresh|bearer|session|oauth|api|github|pat)\s+tokens?|(?:api|client|auth|oauth|signing)\s+secrets?)\b|(?:^|[^\p{L}\p{N}_])(?:авторизац|аутентификац|учётн|учетн|подтверждени)"#
    )
    private static let strictAuthChallengeRegex = makeRegex(
        #"\b(?:required|require|requires|missing|expired|invalid|denied|unauthorized|unauthenticated|needed|need|needs|prompt|challenge|approve|grant|supply|provide|refresh|sign[- ]?in|log[- ]?in|re-?authenticate|blocked|waiting\s+for|failed|not\s+found|no\s+cached)\b|(?:^|[^\p{L}\p{N}_])(?:необходим|требу|нужн|истек|истёк|отсутств|недействительн|отказан)"#
    )
    private static let ambiguousAuthNounRegex = makeRegex(#"\b(?:tokens?|secrets?)\b"#)
    private static let ambiguousAuthChallengeRegex = makeRegex(
        #"\b(?:required|require|requires|missing|expired|denied|unauthorized|unauthenticated|needed|need|needs|approve|grant|supply|provide|refresh|not\s+found|no\s+cached)\b"#
    )
    private static let parserOrScannerContextRegex = makeRegex(
        #"\b(?:syntax|parse|parser|parsing|lexer|scanner|scanning|unexpected\s+token|json|yaml|ast|grammar)\b"#
    )

    private static func matches(_ regex: NSRegularExpression, in text: String) -> Bool {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    static func splitClauses(_ text: String) -> [String] {
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        let matches = clauseSplitRegex.matches(in: text, options: [], range: fullRange)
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

    private static func isAuthNegationClause(_ lower: String) -> Bool {
        if authNegationRegexes.contains(where: { matches($0, in: lower) }) {
            return true
        }
        if matches(withoutAuthRegex, in: lower) && !matches(withoutAuthBlockerRegex, in: lower) {
            return true
        }
        if matches(russianWithoutAuthRegex, in: lower) && !matches(russianWithoutBlockerRegex, in: lower) {
            return true
        }
        return false
    }

    private static func matchesStrongAuthChallenge(_ lower: String) -> Bool {
        if strongAuthPhrases.contains(where: { lower.contains($0) }) {
            return true
        }
        return strongAuthRegexes.contains(where: { matches($0, in: lower) })
    }

    private static func isCodeDiagnosticClause(_ lower: String) -> Bool {
        if codeDiagnosticMarkers.contains(where: { lower.contains($0) }) {
            return true
        }
        if matches(sourceLineDiagnosticRegex, in: lower) {
            return true
        }
        // Single-clause lint/test failure naming a source file without any strong auth challenge.
        if matches(sourceFileRefRegex, in: lower),
           (lower.contains("warning") || lower.contains("lint") || lower.contains("violation") || lower.contains("test")) {
            return true
        }
        return false
    }

    private static func stripSourceFileReferences(_ lower: String) -> String {
        let range = NSRange(lower.startIndex..<lower.endIndex, in: lower)
        return sourceFileRefRegex.stringByReplacingMatches(in: lower, options: [], range: range, withTemplate: " ")
    }

    private static func matchesPairwiseAuthChallenge(_ sanitizedLower: String) -> Bool {
        if matches(strictAuthNounRegex, in: sanitizedLower)
            && matches(strictAuthChallengeRegex, in: sanitizedLower) {
            return true
        }
        if matches(ambiguousAuthNounRegex, in: sanitizedLower)
            && !matches(parserOrScannerContextRegex, in: sanitizedLower)
            && matches(ambiguousAuthChallengeRegex, in: sanitizedLower) {
            return true
        }
        return false
    }
}
