
/// Folder scope filtering (DEC-011).
extension OrganismLayoutEngine {

    /// Filters `model` and `layout` to elements within `folderPath` or its descendants, and to
    /// dependencies whose endpoints are both within that scope, preserving exact saved coordinates.
    public static func applyFolderScope(
        model: OrganismProgramModel,
        layout: OrganismLayoutSnapshot,
        folderPath: String?
    ) -> OrganismScopedView {
        guard let rawScope = folderPath?.trimmingCharacters(in: .whitespacesAndNewlines), !rawScope.isEmpty else {
            return OrganismScopedView(folderPath: nil, model: model, layout: layout)
        }
        let normalizedScope = OrganismModelBuilder.normalizeRelativePath(rawScope)
        guard !normalizedScope.isEmpty, normalizedScope != "." else {
            return OrganismScopedView(folderPath: nil, model: model, layout: layout)
        }
        let scopedModel = scopedModel(model, to: normalizedScope)
        return OrganismScopedView(folderPath: normalizedScope, model: scopedModel,
                                  layout: scopedLayout(layout, to: scopedModel))
    }

    private static func scopedModel(_ model: OrganismProgramModel, to scope: String) -> OrganismProgramModel {
        func isInScope(_ path: String) -> Bool {
            path == scope || path.hasPrefix(scope + "/")
        }

        let files = model.files.filter { isInScope($0.filePath) }
        let fileIds = Set(files.map(\.id))
        let filePaths = Set(files.map(\.filePath))
        let memberIds = Set(files.map(\.moduleId))
        let modules = scopedModules(model.modules.filter { memberIds.contains($0.id) }, filePaths: filePaths)
        let moduleIds = Set(modules.map(\.id))
        let functions = model.functions.filter { fileIds.contains($0.fileId) }
        let fileDependencies = model.fileDependencies.filter {
            fileIds.contains($0.sourceFileId) && fileIds.contains($0.targetFileId)
        }

        return OrganismProgramModel(
            origin: OrganismSnapshotOrigin(
                snapshotId: model.snapshotId, sourceKind: model.sourceKind,
                gitRevision: model.gitRevision, analyzerVersion: model.analyzerVersion
            ),
            createdAt: model.createdAt,
            contents: .init(
                modules: modules, files: files, functions: functions,
                languageReports: languageReports(files: files, functions: functions)
            ),
            dependencies: .init(
                files: fileDependencies,
                modules: scopedVessels(model.moduleVessels, moduleIds: moduleIds, filePaths: filePaths)
            )
        )
    }

    /// Drops parents and entry points that fell outside the scope.
    private static func scopedModules(_ modules: [OrganismModule], filePaths: Set<String>) -> [OrganismModule] {
        let moduleIds = Set(modules.map(\.id))
        return modules.map { mod -> OrganismModule in
            var copy = mod
            if let parentId = copy.parentId, !moduleIds.contains(parentId) {
                copy.parentId = nil
            }
            copy.entryPoints = copy.entryPoints.filter { filePaths.contains($0.filePath) }
            return copy
        }
    }

    private static func scopedVessels(_ vessels: [OrganismModuleVessel], moduleIds: Set<String>,
                                      filePaths: Set<String>) -> [OrganismModuleVessel] {
        vessels.compactMap { vessel -> OrganismModuleVessel? in
            guard moduleIds.contains(vessel.sourceModuleId),
                  moduleIds.contains(vessel.targetModuleId) else { return nil }
            let ev = vessel.evidence.filter {
                filePaths.contains($0.sourceFilePath) && filePaths.contains($0.targetFilePath)
            }
            let distinct = Set(ev.map { "\($0.sourceFilePath):\($0.line)" }).count
            return OrganismModuleVessel(
                id: vessel.id,
                ends: .init(sourceModuleId: vessel.sourceModuleId, targetModuleId: vessel.targetModuleId),
                confidence: vessel.confidence,
                distinctLineCount: distinct,
                evidence: ev
            )
        }
    }

    /// Language reports recomputed for the scoped view.
    private static func languageReports(files: [OrganismFile], functions: [OrganismFunction]) -> [OrganismLanguageReport] {
        var fileCounts: [String: Int] = [:]
        var parsedCounts: [String: Int] = [:]
        var fnCounts: [String: Int] = [:]
        for file in files {
            fileCounts[file.language, default: 0] += 1
            if file.isParsed { parsedCounts[file.language, default: 0] += 1 }
        }
        for fn in functions {
            fnCounts[fn.language, default: 0] += 1
        }
        return fileCounts.keys.sorted().map { lang in
            OrganismLanguageReport(
                language: lang,
                precision: OrganismModelBuilder.precision(for: lang),
                fileCount: fileCounts[lang] ?? 0,
                functionCount: fnCounts[lang] ?? 0,
                parsedFileCount: parsedCounts[lang] ?? 0
            )
        }
    }

    private static func scopedLayout(_ layout: OrganismLayoutSnapshot,
                                     to model: OrganismProgramModel) -> OrganismLayoutSnapshot {
        let moduleIds = Set(model.modules.map(\.id))
        let fileIds = Set(model.files.map(\.id))
        let functionIds = Set(model.functions.map(\.id))
        return OrganismLayoutSnapshot(
            origin: OrganismSnapshotOrigin(
                snapshotId: layout.snapshotId, sourceKind: layout.sourceKind,
                gitRevision: layout.gitRevision, analyzerVersion: layout.analyzerVersion
            ),
            visualRulesVersion: layout.visualRulesVersion,
            updatedAt: layout.updatedAt,
            placements: .init(
                modules: layout.modulePositions.filter { moduleIds.contains($0.key) },
                files: layout.filePositions.filter { fileIds.contains($0.key) },
                functions: layout.functionPositions.filter { functionIds.contains($0.key) }
            ),
            camera: layout.camera
        )
    }
}
