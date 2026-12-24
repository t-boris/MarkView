import AppKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Writing the shown run as one Markdown report (REQ-007).
extension AuditHost {
    // MARK: Report (REQ-007)

    /// Export report: asks where to write it, starting in the project folder.
    func exportReport() {
        guard let root, let run else { return }
        let panel = NSSavePanel()
        panel.directoryURL = root
        panel.nameFieldStringValue = AuditReport.fileName(for: run.date)
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        writeReport(to: url)
    }

    /// Writes the shown run as one Markdown report to the path the person confirmed.
    func writeReport(to url: URL) {
        guard let root, let run else { return }
        let text = AuditReport.markdown(project: root.lastPathComponent, run: run,
                                        from: AuditReport.Source(findings: findings, period: Self.period, settings: settings))
        do {
            try AtomicFile.write(text, to: url)
            reportNotice = "Report saved: \(project.relativePath(of: url))"
        } catch {
            reportNotice = "The report could not be written: \(error.localizedDescription)"
        }
    }
}
