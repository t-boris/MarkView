import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the person decides for each finding (REQ-006), and where the findings are kept.
extension AuditHost {
    func saveFindings() {
        guard let root, let folder = shownFolder(root) else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Self.findingsStore.save(findings, to: folder.appendingPathComponent("findings.json"))
        } catch {
            findingsProblem = "The findings are shown but could not be saved: \(error.localizedDescription)"
        }
    }

    // MARK: Decisions (REQ-006)

    private func chosen(_ keys: Set<String>) -> [AuditFinding] { findings.ordered.filter { keys.contains($0.key) } }

    /// A function of a change that is over a limit becomes a finding; returns its key.
    @discardableResult
    func makeFinding(function: AuditFunction) -> String {
        let key = findings.add(AuditFindings.finding(for: function))
        saveFindings()
        return key
    }

    /// A violation of the dependency rule in a change becomes a finding; returns its key.
    @discardableResult
    func makeFinding(violation: AuditViolation) -> String {
        let key = findings.add(AuditFindings.finding(for: violation))
        saveFindings()
        return key
    }

    /// Keep in the report, or back to undecided.
    func keep(_ keys: Set<String>, kept: Bool = true) {
        findingsProblem = nil
        findings.decide(keys, kept ? .kept : .undecided)
        saveFindings()
    }

    /// Record as a bug or a feature of the project. A finding that has a record is not recorded again: a single one opens it.
    func record(_ keys: Set<String>, as kind: AuditRecordKind) {
        guard let root, !keys.isEmpty else { return }
        findingsProblem = nil
        tasks.store(Task { [weak self] in await self?.writeRecords(keys, as: kind, root: root) }, for: Self.recordKey)
    }

    private func writeRecords(_ keys: Set<String>, as kind: AuditRecordKind, root: URL) async {
        let recorder = AuditRecorder(features: features, project: project)
        let known = await AuditRecorder.recordedBugs(in: features.bugsFolder, keys: keys)
        guard isCurrent(root) else { return }
        var existing: URL?
        for finding in chosen(keys) {
            do {
                if let record = recorder.existing(of: finding, known: known, root: root) {
                    existing = record.url
                    findings.decide([finding.key], record.decision)
                } else {
                    findings.decide([finding.key], try recorder.create(finding, as: kind))
                }
            } catch {
                findingsProblem = "\(finding.label) was not recorded: \(error.localizedDescription)"
                break
            }
        }
        saveFindings()
        if keys.count == 1, let existing { open(existing) }
    }

    /// Opens the bug or feature a finding was recorded as.
    func openRecord(of finding: AuditFinding) {
        guard let root, case .recorded(_, _, let path) = finding.decision else { return }
        open(root.appendingPathComponent(path))
    }

    /// Sends the findings to an assistant terminal of the window to fix. Nothing is sent while that assistant is working.
    func fix(_ keys: Set<String>) {
        let chosen = chosen(keys)
        guard !chosen.isEmpty else { return }
        guard !assistants.assistantIsBusy else {
            findingsProblem = "The assistant is still working. Nothing was sent."
            return
        }
        // A change that is not the working copy: the assistant is told which revision the line numbers belong to.
        let revision = mode == .change && change?.head != nil ? change?.title : nil
        guard let terminal = assistants.sendToAssistant(AuditSemanticPass.fixPrompt(chosen, revision: revision), submit: true, work: chosen.count > 1 ? .items : .parts) else {
            findingsProblem = "No assistant terminal could take the request. Nothing was sent."
            return
        }
        findingsProblem = nil
        findings.decide(keys, .sent(assistant: terminal.profile.title))
        saveFindings()
    }
}
