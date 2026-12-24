import Foundation

extension OrganismRevisionDiffAnalyzer {
    /// The lookups module comparison needs from one snapshot.
    private struct ModuleIndex {
        let modules: [String: OrganismModule]
        let files: [String: [OrganismFile]]
        let functionsByModule: [String: [OrganismFunction]]
        let functionsByFile: [String: [OrganismFunction]]
        let organs: [String: OrganismOrganAnatomy]
        let sources: [String: String]

        init(_ snapshot: OrganismDiffSnapshot) {
            let model = snapshot.model
            modules = Dictionary(uniqueKeysWithValues: model.modules.map { ($0.id, $0) })
            files = Dictionary(grouping: model.files, by: \.moduleId)
            functionsByModule = Dictionary(grouping: model.functions, by: \.moduleId)
            functionsByFile = Dictionary(grouping: model.functions, by: \.filePath)
            organs = model.anatomy?.organs ?? [:]
            sources = snapshot.files
        }

        func filesByPath(in moduleId: String) -> [String: OrganismFile] {
            Dictionary(uniqueKeysWithValues: (files[moduleId] ?? []).map { ($0.filePath, $0) })
        }

        func contents(of file: OrganismFile) -> FileContents {
            FileContents(file: file, text: sources[file.filePath], functions: functionsByFile[file.filePath] ?? [])
        }
    }

    /// What one side knows about a file.
    struct FileContents {
        let file: OrganismFile
        let text: String?
        let functions: [OrganismFunction]

        /// Compares texts when both sides have them, otherwise size and symbol names.
        func differs(from other: FileContents) -> Bool {
            if let text, let otherText = other.text { return text != otherText }
            return file.loc != other.file.loc
                || functions.map(\.qualifiedName).sorted() != other.functions.map(\.qualifiedName).sorted()
        }
    }

    private struct ModuleFileChanges {
        var added: [String] = []
        var removed: [String] = []
        var modified: [String] = []

        var isEmpty: Bool { added.isEmpty && removed.isEmpty && modified.isEmpty }
    }

    static func diffModules(
        base: OrganismDiffSnapshot,
        baseLayout: OrganismLayoutSnapshot,
        target: OrganismDiffSnapshot
    ) -> (modules: [OrganismModuleDiff], removedModels: [OrganismModule], removedPositions: [String: OrganismNodePlacement]) {
        let baseIndex = ModuleIndex(base)
        let targetIndex = ModuleIndex(target)
        var diffs: [OrganismModuleDiff] = []
        var removedModels: [OrganismModule] = []
        var removedPositions: [String: OrganismNodePlacement] = [:]

        for (modId, pair) in paired(baseIndex.modules, targetIndex.modules) {
            if case .removed(let module) = pair {
                removedModels.append(module)
                removedPositions[module.id] = baseLayout.modulePositions[module.id]
            }
            diffs.append(moduleDiff(modId, pair, base: baseIndex, target: targetIndex))
        }

        diffs.sort {
            changeOrder($0.status, $0.locDelta, $0.modulePath) < changeOrder($1.status, $1.locDelta, $1.modulePath)
        }
        return (diffs, removedModels, removedPositions)
    }

    private static func moduleDiff(
        _ modId: String,
        _ pair: OrganismDiffPair<OrganismModule>,
        base: ModuleIndex,
        target: ModuleIndex
    ) -> OrganismModuleDiff {
        let changes = fileChanges(in: modId, base: base, target: target)
        let status: OrganismDiffStatus
        switch pair {
        case .added: status = .added
        case .removed: status = .removed
        case .kept(let before, let after):
            status = changes.isEmpty && before.loc == after.loc ? .unchanged : .modified
        }

        let locBefore = pair.base?.loc ?? 0
        let locAfter = pair.target?.loc ?? 0
        return OrganismModuleDiff(
            moduleId: modId,
            name: pair.current.name,
            modulePath: pair.current.modulePath,
            status: status,
            locBefore: locBefore,
            locAfter: locAfter,
            locDelta: locAfter - locBefore,
            filesBefore: pair.base?.fileCount ?? 0,
            filesAfter: pair.target?.fileCount ?? 0,
            functionsBefore: base.functionsByModule[modId]?.count ?? 0,
            functionsAfter: target.functionsByModule[modId]?.count ?? 0,
            addedFiles: changes.added,
            removedFiles: changes.removed,
            modifiedFiles: changes.modified,
            system: target.organs[modId]?.system ?? base.organs[modId]?.system
        )
    }

    private static func fileChanges(in modId: String, base: ModuleIndex, target: ModuleIndex) -> ModuleFileChanges {
        var changes = ModuleFileChanges()
        for (path, pair) in paired(base.filesByPath(in: modId), target.filesByPath(in: modId)) {
            switch pair {
            case .added: changes.added.append(path)
            case .removed: changes.removed.append(path)
            case .kept(let before, let after):
                if base.contents(of: before).differs(from: target.contents(of: after)) { changes.modified.append(path) }
            }
        }
        return changes
    }
}
