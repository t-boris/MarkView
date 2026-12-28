import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The external tools the person may turn on for a project (REQ-008).
extension AuditHost {
    // MARK: External tools (REQ-008)

    /// Looks where in the project each tool would run and which of the tools are on this Mac. Nothing is run and
    /// nothing is installed.
    func lookForTools() {
        guard let root else { return }
        tasks.store(Task { [weak self] in
            let paths = await AuditSource.listFiles(root: root)
            let found = await Task.detached { () -> [AuditTool: (plan: AuditToolPlan, installed: Bool)] in
                Dictionary(uniqueKeysWithValues: AuditTool.allCases.map { tool in
                    let plan = tool.plan(in: paths)
                    return (tool, (plan, AuditToolRunner.isInstalled(tool, root: root, plan: plan)))
                })
            }.value
            guard !Task.isCancelled, let self, self.root?.standardizedFileURL == root.standardizedFileURL else { return }
            self.toolPlans = found.mapValues(\.plan)
            self.toolsInstalled = found.mapValues(\.installed)
        }, for: Self.toolsKey)
    }

    /// Turns a tool on or off for this project. It runs with the next audit.
    func set(_ tool: AuditTool, on: Bool) {
        guard let root, on != toolsOn.contains(tool) else { return }
        if on { toolsOn.insert(tool) } else { toolsOn.remove(tool) }
        do {
            try FileManager.default.createDirectory(at: ProjectPaths.auditFolder(root), withIntermediateDirectories: true)
            try Self.toolsStore.save(AuditToolChoice(on: AuditTool.allCases.filter(toolsOn.contains)), to: Self.toolsFile(root))
        } catch {
            problem = "The choice of tools could not be saved: \(error.localizedDescription)"
        }
    }
}
