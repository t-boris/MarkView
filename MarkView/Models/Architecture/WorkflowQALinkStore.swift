import Foundation
import MarkViewCore

/// Persists project-level links between Process Explorer workflow steps and End-to-End QA scenarios (`DEC-002`).
///
/// Stored at `.markview/qa/workflow-links.json` via `SchemaVersionedStore`, so the team can commit it alongside
/// `.markview/qa/scenarios/*.json`, corrupted files are backed up before replacement, and newer-schema files are never overwritten.
enum WorkflowQALinkStore {
    static let currentSchema = 1
    private static let store = SchemaVersionedStore<WorkflowQALinkCollection>(
        currentSchemaVersion: currentSchema,
        dates: .iso8601
    )

    enum LinkError: LocalizedError, Equatable, Sendable {
        case invalidWorkflowID
        case invalidStepID(String)
        case scenarioNotFound(String)

        var errorDescription: String? {
            switch self {
            case .invalidWorkflowID:
                return "The workflow identifier is invalid."
            case .invalidStepID(let id):
                return "The workflow step identifier \"\(id)\" is invalid."
            case .scenarioNotFound(let id):
                return "QA scenario \"\(id)\" does not exist in this project."
            }
        }
    }

    static func fileURL(root: URL) -> URL {
        QAStore.configFolder(root).appendingPathComponent("workflow-links.json")
    }

    static func loadLinks(root: URL) -> StoreLoadResult<WorkflowQALinkCollection> {
        let result = store.load(from: fileURL(root: root))
        result.logProblem("WorkflowQALinkStore")
        return result
    }

    static func links(root: URL) -> [WorkflowQALink] {
        loadLinks(root: root).value?.links ?? []
    }

    static func loadScenarios(root: URL) -> [QAScenarioSummary] {
        QAStore.loadScenarios(root).scenarios.map { QAScenarioSummary(id: $0.id, title: $0.title) }
    }

    /// Matches `ProcessGraph`'s node/edge ID validation (`[A-Za-z0-9._-]{1,96}`).
    static func isValidStepID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 96 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0)
        }
    }

    private static func isValidWorkflowID(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.count <= 128
    }

    @discardableResult
    static func setLink(workflowID: String, stepID: String, scenarioID: String, root: URL) throws -> [WorkflowQALink] {
        guard isValidWorkflowID(workflowID) else { throw LinkError.invalidWorkflowID }
        guard isValidStepID(stepID) else { throw LinkError.invalidStepID(stepID) }
        guard !scenarioID.isEmpty, QAStore.safeID(scenarioID) == scenarioID,
              let scenario = QAStore.loadScenarios(root).scenarios.first(where: { $0.id == scenarioID }) else {
            throw LinkError.scenarioNotFound(scenarioID)
        }

        let url = fileURL(root: root)
        var updated = try existingLinks(at: url)
        updated.removeAll { $0.workflowID == workflowID && $0.stepID == stepID }
        let title = scenario.title.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.append(WorkflowQALink(
            workflowID: workflowID,
            stepID: stepID,
            scenarioID: scenarioID,
            scenarioTitle: title.isEmpty ? scenario.id : title,
            updatedAt: Date()
        ))
        updated.sort { ($0.workflowID, $0.stepID) < ($1.workflowID, $1.stepID) }
        try store.save(WorkflowQALinkCollection(links: updated), to: url)
        return updated
    }

    @discardableResult
    static func removeLink(workflowID: String, stepID: String, root: URL) throws -> [WorkflowQALink] {
        guard isValidWorkflowID(workflowID) else { throw LinkError.invalidWorkflowID }
        guard isValidStepID(stepID) else { throw LinkError.invalidStepID(stepID) }

        let url = fileURL(root: root)
        var updated = try existingLinks(at: url)
        updated.removeAll { $0.workflowID == workflowID && $0.stepID == stepID }
        updated.sort { ($0.workflowID, $0.stepID) < ($1.workflowID, $1.stepID) }
        try store.save(WorkflowQALinkCollection(links: updated), to: url)
        return updated
    }

    private static func existingLinks(at url: URL) throws -> [WorkflowQALink] {
        let result = store.load(from: url)
        result.logProblem("WorkflowQALinkStore")
        switch result {
        case .loaded(let collection, _):
            return collection.links
        case .missing, .corrupted:
            return []
        case .newerSchema(let fileURL, let foundVersion):
            throw SchemaStoreError.newerSchemaVersion(
                url: fileURL,
                found: foundVersion,
                supported: currentSchema
            )
        }
    }
}
