import Foundation

/// Statically analyzes production source files to identify concrete security controls,
/// map which modules and external boundaries each control protects, and flag unprotected
/// external access boundaries (DEC-019).
public enum OrganismSecurityAnalyzer {

    /// Analyzes the codebase's production files and external boundaries to produce a complete
    /// evidence-backed `OrganismSecurityPosture` (DEC-019).
    public static func analyze(
        model: OrganismProgramModel,
        files: [String: String],
        externalExchanges: [OrganismExternalExchange]
    ) -> OrganismSecurityPosture {
        let sortedFiles = model.files.sorted { $0.filePath < $1.filePath }
        var controls = rules.compactMap { control(for: $0, in: sortedFiles, texts: files) }
        let assessments = assess(externalExchanges, against: controls)

        // A control protects the boundaries whose assessment relies on it, perimeter ones included.
        for idx in controls.indices {
            let cid = controls[idx].id
            controls[idx].protectedExchangeIds = assessments.filter { $0.controlIds.contains(cid) }.map(\.exchangeId)
        }
        return posture(controls: controls, assessments: assessments)
    }

    /// The control a rule describes, when production lines give evidence of it.
    /// The protected boundaries are filled in once every boundary is assessed.
    private static func control(
        for rule: SecurityRule,
        in sortedFiles: [OrganismFile],
        texts: [String: String]
    ) -> OrganismSecurityControl? {
        var evidence: [OrganismExchangeEvidence] = []
        var moduleIds: [String] = []
        var seenModules = Set<String>()
        var seenLines = Set<String>()

        for file in sortedFiles {
            guard let text = texts[file.filePath], !text.isEmpty,
                  OrganismTextScan.containsAny(text, rule.patterns) else { continue }
            let matches = matchingLines(of: rule, in: text)
            for match in matches where evidence.count < 6 && seenLines.insert("\(file.filePath):\(match.line)").inserted {
                evidence.append(OrganismExchangeEvidence(filePath: file.filePath, line: match.line,
                                                         snippet: snippet(of: match.text)))
            }
            if !matches.isEmpty && seenModules.insert(file.moduleId).inserted {
                moduleIds.append(file.moduleId)
            }
        }

        guard !evidence.isEmpty && !moduleIds.isEmpty else { return nil }
        return OrganismSecurityControl(
            id: rule.id,
            category: rule.category,
            title: rule.title,
            threatMitigated: rule.threatMitigated,
            summary: rule.summary,
            moduleIds: moduleIds,
            protectedExchangeIds: [],
            evidence: evidence
        )
    }

    private static func snippet(of line: String) -> String {
        line.count > 140 ? String(line.prefix(137)) + "..." : line
    }

    /// Non-comment lines that show a rule's pattern, trimmed, with their 1-based numbers.
    private static func matchingLines(of rule: SecurityRule, in text: String) -> [(line: Int, text: String)] {
        RevisionFileContent.normalizedLines(text).enumerated().compactMap { idx, rawLine in
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || ["//", "#", "/*", "*"].contains(where: { trimmed.hasPrefix($0) }) { return nil }
            if OrganismTextScan.containsAny(trimmed, rule.exclude) { return nil }
            guard OrganismTextScan.containsAny(trimmed, rule.patterns) else { return nil }
            return (idx + 1, trimmed)
        }
    }

    private static func posture(
        controls: [OrganismSecurityControl],
        assessments: [OrganismBoundarySecurityAssessment]
    ) -> OrganismSecurityPosture {
        let protectedCount = assessments.filter { $0.status == .protected }.count
        let partialCount = assessments.filter { $0.status == .partial }.count
        let exposed = assessments.filter { $0.status == .exposed }
        let guardedModuleIds = Array(Set(controls.flatMap(\.moduleIds))).sorted()

        let controlCount = "\(controls.count) security \(controls.count == 1 ? "control" : "controls")"
        let summary: String
        if assessments.isEmpty {
            summary = controls.isEmpty
                ? "No external boundaries or explicit security controls detected statically."
                : "\(controlCount) across \(guardedModuleIds.count) \(guardedModuleIds.count == 1 ? "module" : "modules")."
        } else {
            summary = "\(controlCount) across \(guardedModuleIds.count) modules · \(protectedCount)/\(assessments.count) boundaries protected" +
                (partialCount > 0 ? ", \(partialCount) partial" : "") +
                (exposed.isEmpty ? "" : ", \(exposed.count) exposed") + "."
        }

        return OrganismSecurityPosture(
            controls: controls,
            boundaryAssessments: assessments,
            protectedBoundaryCount: protectedCount,
            partialBoundaryCount: partialCount,
            exposedBoundaryCount: exposed.count,
            guardedModuleIds: guardedModuleIds,
            exposedModuleIds: Set(exposed.flatMap(\.connectedModuleIds)).sorted(),
            summary: summary
        )
    }
}
