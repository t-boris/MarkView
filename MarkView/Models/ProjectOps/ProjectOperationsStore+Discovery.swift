import CryptoKit
import Foundation
import MarkViewCore

/// Discovery of a project's operations: the run, its proposals and the watch for changed sources.
extension ProjectOperationsStore {
    func addUnknown(index: Int, presenter: (any ProjectOperationsPresenter)? = nil) {
        guard let report = discoveryReport, report.notDetermined.indices.contains(index) else { return }
        let item = report.notDetermined[index]
        presenter?.showOperationEditor(ProjectOperationEditRequest(operation: nil, kind: item.kind,
                                                                  environment: item.environment, label: item.label))
    }

    var fingerprintsKey: SettingsKey<[String: Any]> { Setting.operationFingerprints(project: String(ContentHash.of(root.path).prefix(24))) }
    private var rejectedKey: SettingsKey<[String]> { Setting.operationsRejected(project: String(ContentHash.of(root.path).prefix(24))) }
    func checkSourceSignature() {
        guard !stalenessInFlight,
              let saved = Settings.standard.stored(fingerprintsKey) as? [String: String] else { return }
        stalenessInFlight = true
        let root = self.root
        let paths = Set(operations.filter { $0.origin == "discovered" }.flatMap { operation in
            operation.provenance.filter { $0.kind == "project" || $0.kind == "external" }.map(\.location)
        }).intersection(saved.keys)
        tasks.store(Task {
            let changed = await Task.detached { ProjectOperationsStore.sources(paths, differFrom: saved, root: root) }.value
            stalenessInFlight = false
            if sourcesChanged != changed { sourcesChanged = changed; revision += 1 }
        }, for: "staleness")
    }

    /// Whether one of `paths` can no longer be read or no longer has the fingerprint the last discovery saw.
    private nonisolated static func sources(_ paths: Set<String>, differFrom saved: [String: String], root: URL) -> Bool {
        paths.contains { path in
            let url = ProjectOperationsStore.resolve(path, root: root)
            guard let data = try? Data(contentsOf: url), data.count <= 128_000 else { return true }
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            return digest != saved[path]
        }
    }

    func discover(nodes: [ProjectOperation.Node]) {
        guard discoveryTask == nil, fileError == nil, !readOnly else { return }
        let existing = document.operations
        discoveryReport = nil
        discoveryPhase = "project files"
        revision += 1
        discoveryTask = Task { [self] in
            defer { discoveryTask = nil; discoveryPhase = nil; revision += 1 }
            do {
                try await performDiscovery(existing: existing, nodes: nodes)
            } catch is CancellationError {
                message = "Operation discovery was cancelled. The operations file was not changed."
            } catch {
                message = "Operation discovery failed: \(error.localizedDescription) The operations file was not changed."
            }
        }
    }

    private func performDiscovery(existing: [ProjectOperation], nodes: [ProjectOperation.Node]) async throws {
        let root = self.root
        let result = try await ProjectOperationDiscoveryService.discover(
            root: root, existing: existing, deploymentNodes: nodes) { [weak self] phase in
                Task { @MainActor in self?.showDiscoveryPhase(phase) }
            }
        try Task.checkCancellation()
        let rejected = Set(Settings.standard.value(rejectedKey))
        var report = result.report
        report.proposals.removeAll { rejected.contains(String(ContentHash.of($0.command))) }
        // One atomic shared-file write, only after both AI phases and validation succeed.
        let discovered = result.operations
        let latest = try await Task.detached { try ProjectOperationsStore.merge(discovered, root: root) }.value
        document = latest
        hasFile = true
        fileError = nil
        discoveryReport = report
        Settings.standard.set(result.sourceFingerprints as [String: Any], for: fingerprintsKey)
        sourcesChanged = false
        refresh()
    }

    private func showDiscoveryPhase(_ phase: String) {
        discoveryPhase = phase
        revision += 1
    }

    private nonisolated static func merge(_ discovered: [ProjectOperation], root: URL) throws -> ProjectOperationsDocument {
        try ProjectOperationsFile.mutate(root: root) { document in
            for proposal in discovered { upsert(proposal, into: &document) }
        }
    }

    /// Adds a proposed operation, or merges it into the stored one with the same id.
    private nonisolated static func upsert(_ proposal: ProjectOperation, into document: inout ProjectOperationsDocument) {
        if let index = document.operations.firstIndex(where: { $0.id == proposal.id }) {
            document.operations[index] = ProjectOperation.merged(stored: document.operations[index], proposal: proposal)
        } else {
            document.operations.append(proposal)
        }
    }

    func cancelDiscovery() { discoveryTask?.cancel() }

    func dismissDiscoveryReport() { discoveryReport = nil; revision += 1 }

    func acceptProposal(index: Int) {
        guard var report = discoveryReport, report.proposals.indices.contains(index) else { return }
        let operation = report.proposals[index]
        let accept = UserPrompt(
            title: "Add externally sourced operation?",
            detail: operation.label + "\n\n" + operation.command + "\n\nSource: " + operation.provenance.map(\.location).joined(separator: ", "),
            buttons: ["Keep as proposal", "Accept operation"])
        guard prompts.confirm(accept, proceedingWith: 1) else { return }
        change { document in ProjectOperationsStore.upsert(operation, into: &document) }
        report.proposals.remove(at: index)
        discoveryReport = report
        revision += 1
    }

    func rejectProposal(index: Int) {
        guard var report = discoveryReport, report.proposals.indices.contains(index) else { return }
        let reject = UserPrompt(
            title: "Reject this proposed command?",
            detail: report.proposals[index].command + "\n\nThe same command will not be proposed again on this machine.",
            buttons: ["Keep proposal", "Reject"])
        guard prompts.confirm(reject, proceedingWith: 1) else { return }
        let operation = report.proposals.remove(at: index)
        var rejected = Set(Settings.standard.value(rejectedKey))
        rejected.insert(String(ContentHash.of(operation.command)))
        Settings.standard.set(Array(rejected).sorted(), for: rejectedKey)
        discoveryReport = report
        revision += 1
    }
}
