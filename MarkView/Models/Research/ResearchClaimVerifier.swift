import Foundation

// MARK: - Claim-Level Source Content Verification (REQ-008)

/// Checks factual research claims against ACTUAL cited repository file contents and web availability,
/// not merely path existence or URL syntax. Pure Foundation so tests exercise it directly.
enum ResearchClaimVerifier {
    struct ClaimCheck: Equatable, Sendable {
        let id: String
        let label: ResearchDocument.Label
        let claimText: String
        let sources: [String]
        /// Verbatim excerpts read from cited repository files (with line numbers) or web-fetch metadata.
        let excerpts: String
        /// Non-nil when deterministic content verification already disproved the citation.
        let deterministicFailure: String?
    }

    struct Verdict: Decodable, Equatable, Sendable {
        let id: String
        /// "supported" or "unsupported"
        let status: String
        let reason: String
    }

    /// Extracts backticked code identifiers (non-paths, ≥ 4 chars) mentioned in a claim for deterministic checks.
    static func backtickedSymbols(in text: String) -> [String] {
        var symbols: [String] = []
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "`") {
            let afterOpen = rest[rest.index(after: open)...]
            guard let close = afterOpen.firstIndex(of: "`") else { break }
            let token = String(afterOpen[..<close]).trimmingCharacters(in: .whitespaces)
            rest = afterOpen[afterOpen.index(after: close)...]
            guard token.count >= 4, token.count <= 64,
                  !token.contains(" "), !token.contains("/"), !token.contains("://"),
                  !token.hasPrefix("-"), !token.hasPrefix("."),
                  token.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { continue }
            // Skip plain file extensions or all-numeric tokens.
            guard token.contains(where: { $0.isLetter }) else { continue }
            if !symbols.contains(token) { symbols.append(token) }
        }
        return symbols
    }

    /// Reads safe bounded content from `relativePath` inside `root`, refusing symlinks escaping `root`.
    static func readRepoFile(_ relativePath: String, root: URL, maxBytes: Int = 250_000) -> String? {
        guard !relativePath.hasPrefix("/"), !relativePath.split(separator: "/").contains("..") else { return nil }
        let canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL
        let fileURL = canonicalRoot.appendingPathComponent(relativePath).resolvingSymlinksInPath().standardizedFileURL
        guard fileURL.path.hasPrefix(canonicalRoot.path + "/") else { return nil }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              (attrs[.type] as? FileAttributeType) == .typeRegular,
              let size = attrs[.size] as? Int, size <= maxBytes else { return nil }
        return try? String(contentsOf: fileURL, encoding: .utf8)
    }

    /// Builds verbatim line-numbered excerpts for cited repository locations, also catching
    /// deterministic out-of-range lines or missing cited symbols.
    static func inspectProjectSources(
        claimText: String,
        locations: [(path: String, line: Int?, endLine: Int?)],
        root: URL,
        maxExcerptChars: Int = 4200
    ) -> (excerpts: String, deterministicFailure: String?) {
        guard !locations.isEmpty else {
            return ("", "no repository file cited")
        }
        var inspection = SourceInspection(claimText: claimText, maxExcerptChars: maxExcerptChars)
        for location in locations.prefix(6) {
            guard let content = readRepoFile(location.path, root: root) else { continue }
            inspection.read(content, path: location.path, line: location.line, endLine: location.endLine)
        }
        return inspection.result
    }

    /// What the cited files of one claim showed so far.
    private struct SourceInspection {
        private let symbols: [String]
        private let claimText: String
        private let maxExcerptChars: Int
        private var matchedAnySymbol: Bool
        private var readableCount = 0
        private var outOfRangeNote: String?
        private var blocks: [String] = []
        private var totalChars = 0

        init(claimText: String, maxExcerptChars: Int) {
            self.claimText = claimText
            self.maxExcerptChars = maxExcerptChars
            symbols = ResearchClaimVerifier.backtickedSymbols(in: claimText)
            matchedAnySymbol = symbols.isEmpty
        }

        mutating func read(_ content: String, path: String, line citedLine: Int?, endLine: Int?) {
            readableCount += 1
            let lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            if !matchedAnySymbol, symbols.contains(where: { content.localizedCaseInsensitiveContains($0) }) {
                matchedAnySymbol = true
            }
            guard let citedLine else {
                // Focus excerpt around lines mentioning claim symbols/terms; fall back to file head.
                add(focusedExcerpt(of: lines, path: path))
                return
            }
            if citedLine < 1 || citedLine > lines.count {
                outOfRangeNote = "cited line \(citedLine) exceeds \(path) length (\(lines.count) lines)"
                return
            }
            let start = max(1, citedLine - 6)
            let end = min(lines.count, max(citedLine, endLine ?? citedLine) + 10)
            let slice = (start...end).map { "L\($0): \(lines[$0 - 1])" }.joined(separator: "\n")
            add("[\(path):\(start)-\(end)]\n\(slice)")
        }

        private func focusedExcerpt(of lines: [String], path: String) -> String {
            let terms = !symbols.isEmpty ? symbols : ResearchClaimVerifier.keyTerms(in: claimText)
            var chosenLines: [Int] = []
            for (idx, line) in lines.enumerated() where terms.contains(where: { line.localizedCaseInsensitiveContains($0) }) {
                let oneBased = idx + 1
                for around in max(1, oneBased - 2)...min(lines.count, oneBased + 2) where !chosenLines.contains(around) {
                    chosenLines.append(around)
                }
                if chosenLines.count >= 28 { break }
            }
            if chosenLines.isEmpty {
                chosenLines = Array(1...min(lines.count, 25))
            }
            let slice = chosenLines.sorted().prefix(28).map { "L\($0): \(lines[$0 - 1])" }.joined(separator: "\n")
            return "[\(path)]\n\(slice)"
        }

        private mutating func add(_ block: String) {
            guard totalChars < maxExcerptChars else { return }
            let clipped = String(block.prefix(maxExcerptChars - totalChars))
            blocks.append(clipped)
            totalChars += clipped.count
        }

        var result: (excerpts: String, deterministicFailure: String?) {
            if readableCount == 0 {
                return ("", "cited repository file could not be read")
            }
            let excerpts = blocks.joined(separator: "\n\n")
            if let outOfRangeNote {
                return (excerpts, outOfRangeNote)
            }
            if !matchedAnySymbol {
                return (excerpts, "cited symbol(s) (\(symbols.prefix(3).joined(separator: ", "))) not found in cited file content")
            }
            return (excerpts, nil)
        }
    }

    /// What a run could see of the web, for checking its external facts.
    struct WebEvidence {
        var allowed: Bool
        var urlsFetched: [String]
        /// Normalized external-fact bodies from before a comment revision; they are not penalised
        /// when web search is currently disabled.
        var preservedExternalClaims: Set<String> = []
    }

    /// Prepares claim-content verification checks for a list of Markdown findings (`ResearchDocument`).
    static func prepareDocumentClaims(
        findings: [String],
        root: URL,
        pathExists: (String) -> Bool,
        web: WebEvidence,
        maxChecks: Int = 16
    ) -> [ClaimCheck] {
        var checks: [ClaimCheck] = []
        for (index, item) in findings.enumerated() {
            let baseChecked = ResearchDocument.checkedFinding(item, pathExists: pathExists)
            if baseChecked.relabelled { continue }
            guard let parsed = ResearchDocument.parsedLabel(of: baseChecked.text) else { continue }
            let id = "f\(index)"
            switch parsed.label {
            case .projectFact:
                checks.append(projectClaim(id: id, body: parsed.body, root: root, pathExists: pathExists))
            case .externalFact:
                checks.append(externalClaim(id: id, body: parsed.body, web: web))
            case .aiInference, .openAssumption:
                continue
            }
            if checks.count >= maxChecks { break }
        }
        return checks
    }

    private static func projectClaim(id: String, body: String, root: URL, pathExists: (String) -> Bool) -> ClaimCheck {
        let locs = ResearchDocument.citedPathLocations(body, pathExists: pathExists)
        let inspected = inspectProjectSources(claimText: body, locations: locs, root: root)
        return ClaimCheck(
            id: id,
            label: .projectFact,
            claimText: body,
            sources: locs.map { loc in loc.line.map { line in "\(loc.path):\(line)" } ?? loc.path },
            excerpts: inspected.excerpts,
            deterministicFailure: inspected.deterministicFailure
        )
    }

    private static func externalClaim(id: String, body: String, web: WebEvidence) -> ClaimCheck {
        let urls = ResearchDocument.citedURLs(body)
        let preExisting = web.preservedExternalClaims.contains(ResearchDocument.plain(body))
        let failure = !web.allowed && !preExisting ? "web search was not permitted or available for this run" : nil
        return ClaimCheck(
            id: id,
            label: .externalFact,
            claimText: body,
            sources: urls,
            excerpts: failure == nil ? fetchNote(for: urls, preExisting: preExisting, fetched: web.urlsFetched) : "",
            deterministicFailure: failure
        )
    }

    private static func fetchNote(for urls: [String], preExisting: Bool, fetched: [String]) -> String {
        if preExisting {
            return "Pre-existing external fact preserved from original section; URLs: \(urls.joined(separator: ", "))"
        }
        let matches = urls.filter { url in fetched.contains { $0 == url || url.hasPrefix($0) || $0.hasPrefix(url) } }
        return matches.isEmpty
            ? "Cited URL(s): \(urls.joined(separator: ", ")) (not directly logged as fetched in tool stream)"
            : "Fetched URL(s) confirmed in tool log: \(matches.joined(separator: ", "))"
    }

    /// Applies deterministic failures and model verdicts to Markdown findings, preserving all 4 labels
    /// cleanly and demoting unsupported factual claims to `[AI inference]` with explicit reasons.
    static func applyDocumentVerdicts(
        findings: [String],
        checks: [ClaimCheck],
        verdicts: [Verdict],
        pathExists: (String) -> Bool
    ) -> [String] {
        let deterministicByID = Dictionary(uniqueKeysWithValues: checks.compactMap { check in
            check.deterministicFailure.map { (check.id, $0) }
        })
        let verdictByID = Dictionary(uniqueKeysWithValues: verdicts.map { ($0.id, $0) })
        return findings.enumerated().map { index, raw in
            let checked = ResearchDocument.checkedFinding(raw, pathExists: pathExists)
            if checked.relabelled { return checked.text }
            let id = "f\(index)"
            if let reason = deterministicByID[id] {
                return ResearchDocument.demoteFinding(checked.text, reason: reason)
            }
            if let verdict = verdictByID[id], verdict.status.lowercased() == "unsupported" {
                let reason = verdict.reason.trimmingCharacters(in: .whitespacesAndNewlines)
                return ResearchDocument.demoteFinding(checked.text, reason: reason.isEmpty ? "not supported by cited source content" : reason)
            }
            return checked.text
        }
    }

    private static func keyTerms(in text: String) -> [String] {
        let stop: Set<String> = ["that", "this", "with", "from", "have", "does", "when", "only", "into", "their", "which", "about", "there", "where", "should", "would", "could", "after", "before", "every", "other", "project", "fact", "file"]
        let words = text.split { !$0.isLetter && !$0.isNumber && $0 != "_" }.map(String.init)
        var out: [String] = []
        for word in words where word.count >= 5 && !stop.contains(word.lowercased()) {
            if !out.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) {
                out.append(word)
            }
            if out.count >= 6 { break }
        }
        return out
    }
}
