import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// AI readiness of the files (Audit: AI readiness of files and modules): what a run reads of the project for it, and the
/// findings the person makes from its reasons (REQ-004).
extension AuditHost {
    /// What the project gives an assistant before it reads code (REQ-003): looks for `CLAUDE.md`, `AGENTS.md` and the files
    /// the project's chosen assistant reads. Reads only; `files` are the measured files of the run.
    func projectReadiness(root: URL, files: [AuditFile]) async -> AuditProjectReadiness {
        let assistant = CLICompletion.Assistant.project(project.aiProject ?? root)
        return await AuditSource.readProjectReadiness(root: root, assistantFiles: assistant.tool.provider.instructionFiles,
                                                      sourcePaths: files.filter { !$0.isTest }.map(\.path))
    }

    /// The readiness of what the tab shows: the project's, or that of the files of the shown change as they are after it.
    private var shownReadiness: AuditReadiness? { mode == .change ? change?.after.readiness : run?.readiness }

    /// The reasons of a file become a finding; returns its key, or nil for a file with no reason.
    @discardableResult
    func makeFinding(readiness file: AuditFileReadiness) -> String? {
        guard let finding = AuditFindings.finding(for: file, functionLength: shownReadiness?.functionLength ?? AuditThresholds.functionLength.warning) else { return nil }
        return keep(made: finding)
    }

    /// A type name declared in more than one file becomes a finding; returns its key.
    @discardableResult
    func makeFinding(duplicate: AuditDuplicateType) -> String { keep(made: AuditFindings.finding(for: duplicate)) }

    /// Something the project does not give an assistant becomes a finding; returns its key, or nil when it is there.
    @discardableResult
    func makeFinding(project item: AuditProjectReadiness.Item) -> String? {
        guard let project = run?.readiness?.project, let finding = AuditFindings.finding(for: item, in: project) else { return nil }
        return keep(made: finding)
    }

    private func keep(made finding: AuditFinding) -> String {
        let key = findings.add(finding)
        saveFindings()
        return key
    }

    /// The findings made from readiness reasons, by their keys (`AuditFindings.readinessKey`): looked up once a redraw, not by a row.
    var readinessFindings: [String: AuditFinding] {
        let made = findings.findings.filter { $0.key.hasPrefix(AuditFindings.readinessKey) }
        return Dictionary(made.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The length a function is "long" over in a change: the person's limit of the long-function rule.
    var readinessFunctionLength: Int { (settings.limit(.longFunction) ?? AuditThresholds.functionLength).warning }
}
