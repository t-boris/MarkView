import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The project's rules file of layers (REQ-004).
extension AuditHost {
    // MARK: Layers (REQ-004)

    /// Accept and check: the proposed layers become the project's rules file and the audit runs again with them.
    /// A rules file that already exists is never replaced.
    func acceptProposal() {
        guard writeProposal() else { return }
        start()
    }

    /// Edit the file: the rules file opens in the window. Without one, the proposal is saved first, so that there is
    /// something to edit; the next run checks what the file says then.
    func editRules() {
        guard let root, writeProposal() else { return }
        open(Self.rulesFile(root))
    }

    private func writeProposal() -> Bool {
        guard !isBusy, let root else { return false }
        let file = Self.rulesFile(root)
        if FileManager.default.fileExists(atPath: file.path) { return true }
        guard let proposal = run?.proposal else { return false }
        do {
            try AtomicFile.write(Data(proposal.text().utf8), to: file)
            return true
        } catch {
            problem = "\(AuditRules.fileName) could not be written: \(error.localizedDescription)"
            return false
        }
    }
}
