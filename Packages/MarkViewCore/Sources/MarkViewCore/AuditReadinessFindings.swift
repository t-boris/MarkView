import Foundation

// AI readiness, REQ-004: a reason becomes a finding when the person asks. The finding names the file, the reason and its
// number, recommends something an assistant can carry out, and says when it is done as a number the next run measures.

extension AuditFindings {
    /// What the key of every finding made from a readiness reason starts with.
    public static let readinessKey = "measured|readiness|"
    private static let readinessProjectKey = readinessKey + "project|"

    /// The key of the finding made of a file's reasons, of a duplicate type name, and of something the project lacks.
    public static func readinessKey(file path: String) -> String { readinessKey + "file|" + path }
    public static func readinessKey(type name: String) -> String { readinessKey + "type|" + name }
    public static func readinessKey(_ item: AuditProjectReadiness.Item) -> String { readinessProjectKey + item.rawValue }

    /// The reasons of a file as one finding the person makes, or nil for a file with no reason.
    public static func finding(for file: AuditFileReadiness, functionLength: Int) -> AuditFinding? {
        let reasons = file.reasons(functionLength: functionLength)
        guard let worst = reasons.first else { return nil }
        var recommendations: [String] = []
        for reason in reasons where !recommendations.contains(reason.recommendation) { recommendations.append(reason.recommendation) }
        let splits = reasons.contains { [.tokens, .uses, .longFunctions, .repeatedLines].contains($0.kind) }
        let advice = AuditAdvice(
            title: "\(file.path) is hard for an assistant: " + reasons.map { summary($0, of: file) }.joined(separator: ", "),
            recommendation: recommendations.joined(separator: " "),
            acceptance: reasons.map(\.goal).joined(separator: "; "))
        return AuditFinding(
            key: readinessKey(file: file.path),
            rating: AuditRating(severity: worst.level == .high ? .high : .medium, effort: splits ? .large : .small, principle: principle(of: worst.kind)),
            advice: advice, evidence: [AuditEvidence(path: file.path, startLine: 1, endLine: 1)], measured: true)
    }

    /// The reason and its number in a few words, for the title.
    private static func summary(_ reason: AuditReadinessReason, of file: AuditFileReadiness) -> String {
        switch reason.kind {
        case .tokens: return "\(file.tokens.formatted()) tokens"
        case .uses: return "\(file.uses ?? 0) files to read"
        case .longFunctions: return "\(file.longFunctions ?? 0) long functions"
        case .repeatedLines: return "\(file.repeatedLines) repeated lines"
        case .purpose: return "no stated purpose"
        case .test: return "no test names it"
        case .duplicateType: return "\(file.duplicateTypes.count) type name\(file.duplicateTypes.count == 1 ? "" : "s") declared elsewhere"
        }
    }

    private static func principle(of kind: AuditReadinessReason.Kind) -> AuditPrinciple {
        switch kind {
        case .tokens, .longFunctions: return .size
        case .uses: return .hiddenCoupling
        case .repeatedLines: return .duplication
        case .purpose, .duplicateType: return .naming
        case .test: return .testability
        }
    }

    /// A type name declared in more than one file as a finding the person makes.
    public static func finding(for duplicate: AuditDuplicateType) -> AuditFinding {
        let files = Set(duplicate.files).count
        let advice = AuditAdvice(
            title: "\(duplicate.name) is declared in \(files) files: an assistant that looks for it by name finds the wrong one",
            recommendation: "Rename or merge the duplicate type \(duplicate.name), so that one name means one type.",
            acceptance: "files that declare \(duplicate.name) = 1 (now \(files))")
        return AuditFinding(key: readinessKey(type: duplicate.name),
                            rating: AuditRating(severity: .medium, effort: .medium, principle: .naming),
                            advice: advice, evidence: duplicate.places, measured: true)
    }

    /// Something the project does not give an assistant as a finding the person makes, or nil when it is there.
    public static func finding(for item: AuditProjectReadiness.Item, in project: AuditProjectReadiness) -> AuditFinding? {
        guard !project.isFound(item) else { return nil }
        let file = project.instructions.first
        let target = file ?? project.looked.first ?? AuditInstructions.commonFiles[0]
        let advice: AuditAdvice
        switch item {
        case .instructions:
            advice = AuditAdvice(
                title: "The project has no instructions file for assistants",
                recommendation: "Add the instructions file \(target): the folders of the project and what each holds, the command that builds it and the command that tests it.",
                acceptance: "instructions file for assistants found = yes")
        case .folders:
            advice = AuditAdvice(
                title: "\(target) does not name the folders of the project (\(project.folders.detail))",
                recommendation: "Add the repository map to \(target): every top-level folder that holds source, written as `folder/`, with what it holds.",
                acceptance: "\(target) names the folders of the project = found")
        case .build:
            advice = AuditAdvice(
                title: "\(target) names no command to build the project",
                recommendation: "Add the missing command to \(target): the command that builds the project, in a code block.",
                acceptance: "command to build in \(target) = found")
        case .test:
            advice = AuditAdvice(
                title: "\(target) names no command to test the project",
                recommendation: "Add the missing command to \(target): the command that runs the tests, in a code block.",
                acceptance: "command to test in \(target) = found")
        }
        return AuditFinding(key: readinessKey(item),
                            rating: AuditRating(severity: item == .instructions ? .high : .medium, effort: .small, principle: .testability),
                            advice: advice, evidence: file.map { [AuditEvidence(path: $0, startLine: 1, endLine: 1)] } ?? [], measured: true)
    }

    /// Whether a run can say that the readiness finding with this key is gone: a run from before the feature cannot, and
    /// a project-level finding needs a run that looked at the project.
    static func judgesReadiness(_ key: String, run: AuditRun) -> Bool {
        guard let readiness = run.readiness else { return false }
        return !key.hasPrefix(readinessProjectKey) || readiness.project != nil
    }
}

extension AuditReadiness {
    /// The keys of the findings the run still measures a reason for.
    var findingKeys: Set<String> {
        var keys = Set(files.filter(\.hasReason).map { AuditFindings.readinessKey(file: $0.path) })
        keys.formUnion(duplicates.map { AuditFindings.readinessKey(type: $0.name) })
        if let project {
            keys.formUnion(AuditProjectReadiness.Item.allCases.filter { !project.isFound($0) }.map { AuditFindings.readinessKey($0) })
        }
        return keys
    }
}
