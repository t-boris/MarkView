import Foundation

/// Finds where the program exchanges data with the world outside the repository.
struct OrganismExternalExchangeDetector {
    let organs: [String: OrganismOrganAnatomy]
    let files: [String: String]
    let codeHints: [String: OrganismCodeHints]

    func exchanges(in modelFiles: [OrganismFile]) -> [OrganismExternalExchange] {
        let sortedFiles = modelFiles.sorted { $0.filePath < $1.filePath }
        return ruleSet().rules.compactMap { exchange(for: $0, in: sortedFiles) }
    }

    private func ruleSet() -> OrganismExternalRuleSet {
        OrganismExternalRuleSet(
            hasDesktop: codeHints.values.contains { $0.swiftUIOrAppKit > 0 },
            hasBridge: codeHints.values.contains { $0.webBridgeNative > 0 || $0.webBridgeJS > 0 },
            hasPostgres: files.values.contains { OrganismTextScan.containsAny($0, ["pgx", "lib/pq", "psycopg", "postgres"]) }
        )
    }

    /// The first lines that show a rule, and every module that has one.
    private struct Findings {
        var evidence: [OrganismExchangeEvidence] = []
        var connectedModules: [String] = []
        var seenModules = Set<String>()
        var seenLines = Set<String>()
    }

    private func exchange(for rule: OrganismExternalRule, in sortedFiles: [OrganismFile]) -> OrganismExternalExchange? {
        var findings = Findings()
        for file in sortedFiles {
            guard let text = files[file.filePath], !text.isEmpty, OrganismTextScan.containsAny(text, rule.patterns) else { continue }
            let matched = Self.collect(rule, from: text, filePath: file.filePath, into: &findings)
            if matched && findings.seenModules.insert(file.moduleId).inserted { findings.connectedModules.append(file.moduleId) }
        }
        guard !findings.evidence.isEmpty && !findings.connectedModules.isEmpty else { return nil }
        return OrganismExternalExchange(
            id: rule.id, direction: rule.direction, peerName: rule.peerName, peerKind: rule.peerKind,
            transport: rule.transport, dataFormat: rule.dataFormat, summary: rule.summary,
            connectedModuleIds: prioritized(findings.connectedModules, peerKind: rule.peerKind),
            evidence: findings.evidence, position: .zero
        )
    }

    /// True when the file has a line of code that shows the rule; up to six such lines are kept as evidence.
    private static func collect(_ rule: OrganismExternalRule, from text: String, filePath: String, into findings: inout Findings) -> Bool {
        var fileMatched = false
        for (idx, rawLine) in RevisionFileContent.normalizedLines(text).enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard isMatch(trimmed, rule: rule) else { continue }
            fileMatched = true
            let key = "\(filePath):\(idx + 1)"
            if findings.evidence.count < 6 && findings.seenLines.insert(key).inserted {
                let snippet = trimmed.count > 140 ? String(trimmed.prefix(137)) + "..." : trimmed
                findings.evidence.append(OrganismExchangeEvidence(filePath: filePath, line: idx + 1, snippet: snippet))
            }
            if findings.evidence.count >= 6 { break }
        }
        return fileMatched
    }

    private static let commentPrefixes = ["//", "#", "/*", "*"]

    private static func isMatch(_ line: String, rule: OrganismExternalRule) -> Bool {
        if line.isEmpty || commentPrefixes.contains(where: { line.hasPrefix($0) }) { return false }
        return !OrganismTextScan.containsAny(line, rule.exclude) && OrganismTextScan.containsAny(line, rule.patterns)
    }

    private func prioritized(_ moduleIds: [String], peerKind: OrganismExternalPeerKind) -> [String] {
        let preferred: OrganismPhysiologicalSystem
        switch peerKind {
        case .user, .networkClient, .browser: preferred = .sensory
        case .externalApi: preferred = .respiratory
        case .subprocess: preferred = .muscular
        case .database, .filesystem: preferred = .digestive
        case .queue, .mcp: preferred = .circulatory
        }
        return moduleIds.sorted { lhs, rhs in
            let lMatch = (organs[lhs]?.system == preferred) ? 1 : 0
            let rMatch = (organs[rhs]?.system == preferred) ? 1 : 0
            return lMatch != rMatch ? lMatch > rMatch : lhs < rhs
        }
    }
}
