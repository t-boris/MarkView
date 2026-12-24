import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Where the audit of a project is kept.
extension AuditHost {
    static func runFile(_ root: URL) -> URL {
        ProjectPaths.auditFolder(root).appendingPathComponent("last-run.json")
    }

    /// The project's layers (REQ-004): one file in the project folder, read and edited by the person, committed with the code.
    static func rulesFile(_ root: URL) -> URL {
        root.appendingPathComponent(AuditRules.fileName)
    }

    static func toolsFile(_ root: URL) -> URL {
        ProjectPaths.auditFolder(root).appendingPathComponent("tools.json")
    }

    static func settingsFile(_ root: URL) -> URL { ProjectPaths.auditFolder(root).appendingPathComponent("rule-settings.json") }
    static func planFile(_ root: URL) -> URL { ProjectPaths.auditFolder(root).appendingPathComponent("plan.json") }
    static func feedFile(_ root: URL) -> URL { ProjectPaths.auditFolder(root).appendingPathComponent("feed.json") }
    static func historyFile(_ root: URL) -> URL { ProjectPaths.auditFolder(root).appendingPathComponent("counts.json") }
    static func watchFile(_ root: URL) -> URL { ProjectPaths.auditFolder(root).appendingPathComponent("watch.json") }

    static func findingsFile(_ root: URL) -> URL {
        ProjectPaths.auditFolder(root).appendingPathComponent("findings.json")
    }

    /// Where the audit of one change is kept: runs of different scopes are saved separately (REQ-010).
    static func changeFolder(_ root: URL, source: PRSource) -> URL {
        let name = source.id.map { $0.isLetter || $0.isNumber || $0 == "-" ? String($0) : "_" }.joined().prefix(40)
        return ProjectPaths.auditFolder(root).appendingPathComponent("changes/\(name)-\(ContentHash.of(source.id).prefix(8))", isDirectory: true)
    }

    /// The folder of what the tab shows, or nil in change mode before a change is chosen.
    func shownFolder(_ root: URL) -> URL? {
        switch mode {
        case .project: return ProjectPaths.auditFolder(root)
        case .change: return changeSource.map { Self.changeFolder(root, source: $0) }
        }
    }
}
