import Foundation
import MarkViewCore

/// The project's trace-to-source mapping table (DEC-008).
extension CodeOrganismStore {
    /// Add or update an entry in the project trace-to-source mapping table (DEC-008).
    /// Existing imported recordings keep their frozen import-time mappings unchanged.
    @discardableResult
    func saveMapping(_ request: XRayCommand.OrganismMappingSave, root: URL) -> Task<Void, Never>? {
        changeMappings(root: root, status: "Saved trace-to-source mapping") { table in
            switch request.kind {
            case .serviceOperation:
                Self.upsertServiceOperation(request, into: &table)
            case .serviceOnly:
                Self.upsertServiceModule(request, into: &table)
            }
        }
    }

    /// Delete a project trace-to-source mapping entry by id.
    @discardableResult
    func deleteMapping(kind: XRayCommand.OrganismMappingKind, id: String, root: URL) -> Task<Void, Never>? {
        changeMappings(root: root, status: "Removed trace-to-source mapping") { table in
            switch kind {
            case .serviceOperation:
                table.serviceOperations.removeAll { $0.id == id }
            case .serviceOnly:
                table.serviceModules.removeAll { $0.id == id }
            }
        }
    }

    private func changeMappings(
        root: URL, status: String, change: @escaping @Sendable (inout OrganismMappingTable) -> Void
    ) -> Task<Void, Never> {
        let repoRoot = resolveContext(fallbackRoot: root).repoRoot
        return runDetached(for: "organism-mappings", ticket: nil) {
            Result<OrganismMappingTable, Error> {
                var table = OrganismTraceImporter.loadMappings(in: repoRoot)
                change(&table)
                try OrganismTraceImporter.saveMappings(table, in: repoRoot)
                return table
            }
        } apply: { store, outcome in
            switch outcome {
            case .success(let table):
                store.state.mappings = table
                store.state.error = nil
                store.state.status = status
                store.revision += 1
            case .failure(let error):
                store.showFailure(error)
            }
        }
    }

    private nonisolated static func upsertServiceOperation(
        _ request: XRayCommand.OrganismMappingSave, into table: inout OrganismMappingTable
    ) {
        let entry = OrganismServiceOperationMapping(
            id: request.id ?? UUID().uuidString.lowercased(),
            service: request.service,
            operation: request.operation ?? "",
            target: OrganismMappingTarget(
                kind: request.targetKind ?? "module",
                modulePath: request.modulePath,
                filePath: request.filePath,
                symbol: .init(enclosingType: request.enclosingType, functionName: request.functionName, line: request.line)
            )
        )
        if let idx = table.serviceOperations.firstIndex(where: { $0.id == entry.id }) {
            table.serviceOperations[idx] = entry
        } else {
            table.serviceOperations.append(entry)
        }
    }

    private nonisolated static func upsertServiceModule(
        _ request: XRayCommand.OrganismMappingSave, into table: inout OrganismMappingTable
    ) {
        let entry = OrganismServiceModuleMapping(
            id: request.id ?? UUID().uuidString.lowercased(),
            service: request.service,
            modulePath: request.modulePath ?? ""
        )
        if let idx = table.serviceModules.firstIndex(where: { $0.id == entry.id }) {
            table.serviceModules[idx] = entry
        } else {
            table.serviceModules.append(entry)
        }
    }
}
