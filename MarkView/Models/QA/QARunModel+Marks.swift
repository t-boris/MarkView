import AppKit
import MarkViewCore

// End-to-End QA: the person's marks on the findings of a finished run, and what a finding links to on disk.

extension QARunModel {
    // MARK: The person's marks on the findings (REQ-015)

    /// Marks a finding once the run has ended (the bug reports are filed then); one mark after another, so that none is lost.
    func mark(_ id: String, _ state: QATriageState?, note: String = "") {
        guard phase == .finished else { return }
        let previous = triageTail
        triageTail = Task { [weak self] in
            await previous?.value
            await self?.applyMark(id, state, note: note)
        }
    }

    private func applyMark(_ id: String, _ state: QATriageState?, note: String) async {
        guard let record, let root, let outcome = await QATriageService.apply(record, root: root, mark: .init(finding: id, state: state, note: note), filer: bugFiler) else { return }
        self.record = outcome.record
        findings = outcome.record.findings
        notice = outcome.notice
    }

    /// Records the exported Playwright regression test path on a finding and saves `run.json` off the main thread.
    func recordRegressionExport(findingID: String, relativePath: String) {
        let cleaned = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        if let index = findings.firstIndex(where: { $0.id == findingID }) {
            findings[index].regressionTestPath = cleaned
        }
        if var current = record, let index = current.findings.firstIndex(where: { $0.id == findingID }) {
            current.findings[index].regressionTestPath = cleaned
            record = current
        }
        let previous = triageTail
        triageTail = Task { [weak self] in
            await previous?.value
            await self?.persistRegressionExport(findingID: findingID, relativePath: cleaned)
        }
    }

    private func persistRegressionExport(findingID: String, relativePath: String) async {
        guard var current = record, let root else { return }
        if let index = current.findings.firstIndex(where: { $0.id == findingID }) {
            current.findings[index].regressionTestPath = relativePath
            record = current
        }
        if let index = findings.firstIndex(where: { $0.id == findingID }) {
            findings[index].regressionTestPath = relativePath
        }
        let saved = current
        do {
            try await Task.detached(priority: .utility) { try QAStore.saveRun(saved, root: root) }.value
        } catch {
            notice = "The run could not be saved: \(error.localizedDescription)"
        }
    }

    /// The picture file of a finding's screen, when the file exists on disk.
    func frame(of finding: QAFinding) -> URL? {
        guard let root, let record, let url = QABugDrafts.frameURL(finding.frame, in: QAStore.runFolder(root, runID: record.id)) else { return nil }
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}
