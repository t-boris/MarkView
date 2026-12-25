import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The project's rules file of layers (REQ-004).
extension AuditHost {
    // MARK: Layers (REQ-004)

    /// What the rules file says now. A file that is there and cannot be read is unusable, not missing.
    var declaredLayers: AuditRules.Declaration {
        guard let root else { return .none }
        let file = Self.rulesFile(root)
        do {
            return AuditRules.declared(in: try Data(contentsOf: file))
        } catch {
            guard FileManager.default.fileExists(atPath: file.path) else { return .none }
            return .unusable(.init(message: "\(AuditRules.fileName) could not be read: \(error.localizedDescription)"))
        }
    }

    /// True when the rules file says something else than the last check used: it was edited outside the layer editor.
    var layersFileChanged: Bool {
        guard let run else { return false }
        switch declaredLayers {
        case .none: return run.layers != nil || run.rulesProblem != nil
        case .unusable(let problem): return run.rulesProblem != problem.message
        case .layers(let rules):
            guard let check = run.layers else { return true }
            return check.rules.map { $0 != rules } ?? false
        }
    }

    /// Follows a rules file that was edited outside the layer editor.
    func followLayersFile() {
        if layersFileChanged { readLayersAgain() }
    }

    /// Read the layers again: the architecture is checked with what the rules file says now.
    func readLayersAgain() {
        guard canChangeLayers else { return }
        applyRulesAgain()
    }

    /// The layers the project has now, or nil for a project without layers.
    var savedLayers: AuditRules? {
        if case .layers(let rules) = declaredLayers { return rules }
        return nil
    }

    /// Accept and check: the layers drafted from the folders become the project's rules file and the audit runs again with
    /// them. A rules file that declares something is never replaced.
    func acceptProposal() {
        guard writeProposal() else { return }
        start()
    }

    /// The layers to edit in the app: the project's own, or the draft from Code to start from.
    func rulesDraft() -> AuditRules { savedLayers ?? run?.proposal ?? AuditRules(layers: []) }

    /// Saves the layers edited in the app as the project's rules file and checks the project with them. False when nothing
    /// was saved.
    @discardableResult
    func saveRules(_ rules: AuditRules) -> Bool {
        guard canChangeLayers, let root, rules.problem == nil, write(rules, root: root) else { return false }
        // What the assistant was asked is answered by the person's own choice.
        layersRequest = .idle
        start()
        return true
    }

    /// Edit the file: the rules file opens in the window. Without one, the draft from Code is saved first, so that
    /// there is something to edit; the next run checks what the file says then.
    func editRules() {
        guard let root, writeProposal() else { return }
        open(Self.rulesFile(root))
    }

    /// The layers are not replaced under a check, a pass, or an assistant that is working on them.
    var canChangeLayers: Bool { !isBusy && !isReadingForLayers }

    private func writeProposal() -> Bool {
        guard canChangeLayers, let root else { return false }
        guard case .none = declaredLayers else { return true }
        guard let proposal = run?.proposal, proposal.problem == nil, write(proposal, root: root) else { return false }
        layersRequest = .idle
        return true
    }

    private func write(_ rules: AuditRules, root: URL) -> Bool {
        do {
            try AtomicFile.write(Data(rules.text().utf8), to: Self.rulesFile(root))
            return true
        } catch {
            problem = "\(AuditRules.fileName) could not be written: \(error.localizedDescription)"
            return false
        }
    }
}
