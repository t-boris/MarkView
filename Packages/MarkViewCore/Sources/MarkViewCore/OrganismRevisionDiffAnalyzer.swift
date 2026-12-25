
/// Computes deterministic architectural diffs between two `OrganismProgramModel` snapshots (DEC-020).
public enum OrganismRevisionDiffAnalyzer {
    /// Compares `target` against `base`. `baseLayout` keeps the positions of modules the target no longer has.
    public static func diff(
        base: OrganismDiffSnapshot,
        baseLayout: OrganismLayoutSnapshot,
        target: OrganismDiffSnapshot,
        includeTestsAndDocs: Bool
    ) -> OrganismRevisionDiff {
        let modResult = diffModules(base: base, baseLayout: baseLayout, target: target)
        let tally = OrganismDiffTally(modules: modResult.modules)
        return OrganismRevisionDiff(
            baseLabel: base.label,
            baseRevision: base.model.gitRevision,
            targetLabel: target.label,
            targetRevision: target.model.gitRevision,
            includeTestsAndDocs: includeTestsAndDocs,
            summary: tally.summary,
            addedModuleCount: tally.addedModules,
            modifiedModuleCount: tally.modifiedModules,
            removedModuleCount: tally.removedModules,
            unchangedModuleCount: tally.unchangedModules,
            addedFileCount: tally.addedFiles,
            modifiedFileCount: tally.modifiedFiles,
            removedFileCount: tally.removedFiles,
            locDelta: tally.locDelta,
            modules: modResult.modules,
            files: diffFilesAndFunctions(base: base, target: target),
            channels: diffChannels(baseModel: base.model, targetModel: target.model),
            externalExchanges: diffExternalExchanges(baseModel: base.model, targetModel: target.model),
            security: diffSecurity(baseModel: base.model, targetModel: target.model),
            removedModuleModels: modResult.removedModels,
            removedModulePositions: modResult.removedPositions
        )
    }

    /// Restricts a repository-level revision diff to a folder scope while preserving coordinates (DEC-011, DEC-020).
    public static func applyFolderScope(_ diff: OrganismRevisionDiff, folderPath: String?) -> OrganismRevisionDiff {
        guard let raw = folderPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return diff
        }
        let norm = OrganismModelBuilder.normalizeRelativePath(raw)
        guard !norm.isEmpty, norm != "." else { return diff }
        let prefix = norm + "/"
        let inScope: (String) -> Bool = { path in
            path == norm || path.hasPrefix(prefix)
        }

        let fileModules = Set(diff.files.filter { inScope($0.filePath) }.map(\.moduleId))
        let keptModules = diff.modules.filter { fileModules.contains($0.moduleId) || inScope($0.modulePath) }
        let keptIds = Set(keptModules.map(\.moduleId))
        let tally = OrganismDiffTally(modules: keptModules)

        var copy = diff
        copy.modules = keptModules
        copy.files = diff.files.filter { inScope($0.filePath) }
        copy.channels = diff.channels.filter { keptIds.contains($0.sourceModuleId) && keptIds.contains($0.targetModuleId) }
        copy.removedModuleModels = diff.removedModuleModels.filter { keptIds.contains($0.id) }
        copy.removedModulePositions = diff.removedModulePositions.filter { keptIds.contains($0.key) }
        copy.addedModuleCount = tally.addedModules
        copy.modifiedModuleCount = tally.modifiedModules
        copy.removedModuleCount = tally.removedModules
        copy.unchangedModuleCount = tally.unchangedModules
        copy.addedFileCount = tally.addedFiles
        copy.modifiedFileCount = tally.modifiedFiles
        copy.removedFileCount = tally.removedFiles
        copy.locDelta = tally.locDelta
        copy.summary = tally.summary
        return copy
    }
}
