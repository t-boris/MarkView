import Foundation

/// Architectural diff classification for a module, channel, or external I/O boundary between two revisions (DEC-020).
public enum OrganismDiffStatus: String, Codable, Equatable, Hashable, Sendable {
    case added
    case removed
    case modified
    case unchanged
}

/// Architectural diff details for one function/method inside a compared file (DEC-021).
public struct OrganismFunctionDiff: Codable, Equatable, Hashable, Sendable {
    public var functionId: String
    public var filePath: String
    public var name: String
    public var qualifiedName: String
    public var enclosingType: String?
    public var status: OrganismDiffStatus
    public var lineBefore: Int?
    public var lineAfter: Int?
    public var locBefore: Int
    public var locAfter: Int
    public var locDelta: Int

    public init(
        functionId: String,
        filePath: String,
        name: String,
        qualifiedName: String,
        enclosingType: String? = nil,
        status: OrganismDiffStatus,
        lineBefore: Int? = nil,
        lineAfter: Int? = nil,
        locBefore: Int,
        locAfter: Int,
        locDelta: Int
    ) {
        self.functionId = functionId
        self.filePath = filePath
        self.name = name
        self.qualifiedName = qualifiedName
        self.enclosingType = enclosingType
        self.status = status
        self.lineBefore = lineBefore
        self.lineAfter = lineAfter
        self.locBefore = locBefore
        self.locAfter = locAfter
        self.locDelta = locDelta
    }
}

/// Architectural diff details for one file and its functions between two revisions (DEC-021).
public struct OrganismFileDiff: Codable, Equatable, Hashable, Sendable {
    public var fileId: String
    public var moduleId: String
    public var filePath: String
    public var name: String
    public var language: String
    public var status: OrganismDiffStatus
    public var locBefore: Int
    public var locAfter: Int
    public var locDelta: Int
    public var functions: [OrganismFunctionDiff]

    public init(
        fileId: String,
        moduleId: String,
        filePath: String,
        name: String,
        language: String,
        status: OrganismDiffStatus,
        locBefore: Int,
        locAfter: Int,
        locDelta: Int,
        functions: [OrganismFunctionDiff]
    ) {
        self.fileId = fileId
        self.moduleId = moduleId
        self.filePath = filePath
        self.name = name
        self.language = language
        self.status = status
        self.locBefore = locBefore
        self.locAfter = locAfter
        self.locDelta = locDelta
        self.functions = functions
    }
}

/// Architectural diff details for one module between a base revision and a target revision (DEC-020).
public struct OrganismModuleDiff: Codable, Equatable, Hashable, Sendable {
    public var moduleId: String
    public var name: String
    public var modulePath: String
    public var status: OrganismDiffStatus
    public var locBefore: Int
    public var locAfter: Int
    public var locDelta: Int
    public var filesBefore: Int
    public var filesAfter: Int
    public var functionsBefore: Int
    public var functionsAfter: Int
    public var addedFiles: [String]
    public var removedFiles: [String]
    public var modifiedFiles: [String]
    public var system: OrganismPhysiologicalSystem?

    public init(
        moduleId: String,
        name: String,
        modulePath: String,
        status: OrganismDiffStatus,
        locBefore: Int,
        locAfter: Int,
        locDelta: Int,
        filesBefore: Int,
        filesAfter: Int,
        functionsBefore: Int,
        functionsAfter: Int,
        addedFiles: [String],
        removedFiles: [String],
        modifiedFiles: [String],
        system: OrganismPhysiologicalSystem?
    ) {
        self.moduleId = moduleId
        self.name = name
        self.modulePath = modulePath
        self.status = status
        self.locBefore = locBefore
        self.locAfter = locAfter
        self.locDelta = locDelta
        self.filesBefore = filesBefore
        self.filesAfter = filesAfter
        self.functionsBefore = functionsBefore
        self.functionsAfter = functionsAfter
        self.addedFiles = addedFiles
        self.removedFiles = removedFiles
        self.modifiedFiles = modifiedFiles
        self.system = system
    }
}

/// Architectural diff for an inter-module channel between base and target revisions (DEC-020).
public struct OrganismChannelDiff: Codable, Equatable, Hashable, Sendable {
    public var vesselId: String
    public var sourceModuleId: String
    public var targetModuleId: String
    public var sourceName: String
    public var targetName: String
    public var status: OrganismDiffStatus
    public var protocolBefore: OrganismTransportProtocol?
    public var protocolAfter: OrganismTransportProtocol?
    public var channelKind: OrganismChannelKind?
    public var lineDelta: Int

    public init(
        vesselId: String,
        sourceModuleId: String,
        targetModuleId: String,
        sourceName: String,
        targetName: String,
        status: OrganismDiffStatus,
        protocolBefore: OrganismTransportProtocol?,
        protocolAfter: OrganismTransportProtocol?,
        channelKind: OrganismChannelKind?,
        lineDelta: Int
    ) {
        self.vesselId = vesselId
        self.sourceModuleId = sourceModuleId
        self.targetModuleId = targetModuleId
        self.sourceName = sourceName
        self.targetName = targetName
        self.status = status
        self.protocolBefore = protocolBefore
        self.protocolAfter = protocolAfter
        self.channelKind = channelKind
        self.lineDelta = lineDelta
    }
}

/// Architectural diff for an external boundary I/O interface between two revisions (DEC-020).
public struct OrganismExchangeDiff: Codable, Equatable, Hashable, Sendable {
    public var exchangeId: String
    public var peerName: String
    public var direction: OrganismExchangeDirection
    public var status: OrganismDiffStatus
    public var dataFormat: String

    public init(
        exchangeId: String,
        peerName: String,
        direction: OrganismExchangeDirection,
        status: OrganismDiffStatus,
        dataFormat: String
    ) {
        self.exchangeId = exchangeId
        self.peerName = peerName
        self.direction = direction
        self.status = status
        self.dataFormat = dataFormat
    }
}

/// Security posture changes between two revisions (DEC-019, DEC-020).
public struct OrganismSecurityDiff: Codable, Equatable, Hashable, Sendable {
    public var addedControlIds: [String]
    public var removedControlIds: [String]
    public var addedControlTitles: [String]
    public var removedControlTitles: [String]
    public var newlyExposedBoundaries: [String]
    public var newlyProtectedBoundaries: [String]
    public var summary: String

    public init(
        addedControlIds: [String],
        removedControlIds: [String],
        addedControlTitles: [String],
        removedControlTitles: [String],
        newlyExposedBoundaries: [String],
        newlyProtectedBoundaries: [String],
        summary: String
    ) {
        self.addedControlIds = addedControlIds
        self.removedControlIds = removedControlIds
        self.addedControlTitles = addedControlTitles
        self.removedControlTitles = removedControlTitles
        self.newlyExposedBoundaries = newlyExposedBoundaries
        self.newlyProtectedBoundaries = newlyProtectedBoundaries
        self.summary = summary
    }
}

/// Full architectural diff between a base revision (e.g. `main` or commit A) and a target revision
/// (e.g. `Live Local`, a PR branch, or commit B) (DEC-020).
public struct OrganismRevisionDiff: Codable, Equatable, Sendable {
    public var baseLabel: String
    public var baseRevision: String
    public var targetLabel: String
    public var targetRevision: String
    public var includeTestsAndDocs: Bool
    public var summary: String
    public var addedModuleCount: Int
    public var modifiedModuleCount: Int
    public var removedModuleCount: Int
    public var unchangedModuleCount: Int
    public var addedFileCount: Int
    public var modifiedFileCount: Int
    public var removedFileCount: Int
    public var locDelta: Int
    public var modules: [OrganismModuleDiff]
    public var files: [OrganismFileDiff]
    public var channels: [OrganismChannelDiff]
    public var externalExchanges: [OrganismExchangeDiff]
    public var security: OrganismSecurityDiff?
    public var removedModuleModels: [OrganismModule]
    public var removedModulePositions: [String: OrganismNodePlacement]

    public init(
        baseLabel: String,
        baseRevision: String,
        targetLabel: String,
        targetRevision: String,
        includeTestsAndDocs: Bool,
        summary: String,
        addedModuleCount: Int,
        modifiedModuleCount: Int,
        removedModuleCount: Int,
        unchangedModuleCount: Int,
        addedFileCount: Int,
        modifiedFileCount: Int,
        removedFileCount: Int,
        locDelta: Int,
        modules: [OrganismModuleDiff],
        files: [OrganismFileDiff] = [],
        channels: [OrganismChannelDiff],
        externalExchanges: [OrganismExchangeDiff],
        security: OrganismSecurityDiff?,
        removedModuleModels: [OrganismModule],
        removedModulePositions: [String: OrganismNodePlacement]
    ) {
        self.baseLabel = baseLabel
        self.baseRevision = baseRevision
        self.targetLabel = targetLabel
        self.targetRevision = targetRevision
        self.includeTestsAndDocs = includeTestsAndDocs
        self.summary = summary
        self.addedModuleCount = addedModuleCount
        self.modifiedModuleCount = modifiedModuleCount
        self.removedModuleCount = removedModuleCount
        self.unchangedModuleCount = unchangedModuleCount
        self.addedFileCount = addedFileCount
        self.modifiedFileCount = modifiedFileCount
        self.removedFileCount = removedFileCount
        self.locDelta = locDelta
        self.modules = modules
        self.files = files
        self.channels = channels
        self.externalExchanges = externalExchanges
        self.security = security
        self.removedModuleModels = removedModuleModels
        self.removedModulePositions = removedModulePositions
    }
}

/// Computes deterministic architectural diffs between two `OrganismProgramModel` snapshots (DEC-020).
public enum OrganismRevisionDiffAnalyzer {
    public static func diff(
        baseModel: OrganismProgramModel,
        baseLayout: OrganismLayoutSnapshot,
        baseFiles: [String: String] = [:],
        baseLabel: String,
        targetModel: OrganismProgramModel,
        targetFiles: [String: String] = [:],
        targetLabel: String,
        includeTestsAndDocs: Bool
    ) -> OrganismRevisionDiff {
        let modResult = diffModules(
            baseModel: baseModel,
            baseLayout: baseLayout,
            baseFiles: baseFiles,
            targetModel: targetModel,
            targetFiles: targetFiles
        )
        let fileDiffs = diffFilesAndFunctions(
            baseModel: baseModel,
            baseFiles: baseFiles,
            targetModel: targetModel,
            targetFiles: targetFiles
        )
        let channelDiffs = diffChannels(baseModel: baseModel, targetModel: targetModel)
        let exchangeDiffs = diffExternalExchanges(baseModel: baseModel, targetModel: targetModel)
        let securityDiff = diffSecurity(baseModel: baseModel, targetModel: targetModel)

        let addedMods = modResult.modules.filter { $0.status == .added }.count
        let modifiedMods = modResult.modules.filter { $0.status == .modified }.count
        let removedMods = modResult.modules.filter { $0.status == .removed }.count
        let unchangedMods = modResult.modules.filter { $0.status == .unchanged }.count
        let addedFiles = modResult.modules.reduce(0) { $0 + $1.addedFiles.count }
        let modifiedFiles = modResult.modules.reduce(0) { $0 + $1.modifiedFiles.count }
        let removedFiles = modResult.modules.reduce(0) { $0 + $1.removedFiles.count }
        let locDelta = modResult.modules.reduce(0) { $0 + $1.locDelta }

        let summary = formatSummary(
            addedMods: addedMods,
            modifiedMods: modifiedMods,
            removedMods: removedMods,
            addedFiles: addedFiles,
            modifiedFiles: modifiedFiles,
            removedFiles: removedFiles,
            locDelta: locDelta
        )

        return OrganismRevisionDiff(
            baseLabel: baseLabel,
            baseRevision: baseModel.gitRevision,
            targetLabel: targetLabel,
            targetRevision: targetModel.gitRevision,
            includeTestsAndDocs: includeTestsAndDocs,
            summary: summary,
            addedModuleCount: addedMods,
            modifiedModuleCount: modifiedMods,
            removedModuleCount: removedMods,
            unchangedModuleCount: unchangedMods,
            addedFileCount: addedFiles,
            modifiedFileCount: modifiedFiles,
            removedFileCount: removedFiles,
            locDelta: locDelta,
            modules: modResult.modules,
            files: fileDiffs,
            channels: channelDiffs,
            externalExchanges: exchangeDiffs,
            security: securityDiff,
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

        let keptModules = diff.modules.filter { inScope($0.modulePath) }
        let keptIds = Set(keptModules.map(\.moduleId))
        let keptChannels = diff.channels.filter { keptIds.contains($0.sourceModuleId) && keptIds.contains($0.targetModuleId) }
        let keptRemovedModels = diff.removedModuleModels.filter { keptIds.contains($0.id) }
        let keptRemovedPos = diff.removedModulePositions.filter { keptIds.contains($0.key) }

        let addedMods = keptModules.filter { $0.status == .added }.count
        let modifiedMods = keptModules.filter { $0.status == .modified }.count
        let removedMods = keptModules.filter { $0.status == .removed }.count
        let unchangedMods = keptModules.filter { $0.status == .unchanged }.count
        let addedFiles = keptModules.reduce(0) { $0 + $1.addedFiles.count }
        let modifiedFiles = keptModules.reduce(0) { $0 + $1.modifiedFiles.count }
        let removedFiles = keptModules.reduce(0) { $0 + $1.removedFiles.count }
        let locDelta = keptModules.reduce(0) { $0 + $1.locDelta }

        var copy = diff
        copy.modules = keptModules
        copy.files = diff.files.filter { keptIds.contains($0.moduleId) }
        copy.channels = keptChannels
        copy.removedModuleModels = keptRemovedModels
        copy.removedModulePositions = keptRemovedPos
        copy.addedModuleCount = addedMods
        copy.modifiedModuleCount = modifiedMods
        copy.removedModuleCount = removedMods
        copy.unchangedModuleCount = unchangedMods
        copy.addedFileCount = addedFiles
        copy.modifiedFileCount = modifiedFiles
        copy.removedFileCount = removedFiles
        copy.locDelta = locDelta
        copy.summary = formatSummary(
            addedMods: addedMods,
            modifiedMods: modifiedMods,
            removedMods: removedMods,
            addedFiles: addedFiles,
            modifiedFiles: modifiedFiles,
            removedFiles: removedFiles,
            locDelta: locDelta
        )
        return copy
    }

    // MARK: - Private Diff Computations

    private static func diffModules(
        baseModel: OrganismProgramModel,
        baseLayout: OrganismLayoutSnapshot,
        baseFiles: [String: String],
        targetModel: OrganismProgramModel,
        targetFiles: [String: String]
    ) -> (modules: [OrganismModuleDiff], removedModels: [OrganismModule], removedPositions: [String: OrganismNodePlacement]) {
        let baseModById = Dictionary(uniqueKeysWithValues: baseModel.modules.map { ($0.id, $0) })
        let targetModById = Dictionary(uniqueKeysWithValues: targetModel.modules.map { ($0.id, $0) })
        let baseFilesByMod = Dictionary(grouping: baseModel.files, by: \.moduleId)
        let targetFilesByMod = Dictionary(grouping: targetModel.files, by: \.moduleId)
        let baseFnsByMod = Dictionary(grouping: baseModel.functions, by: \.moduleId)
        let targetFnsByMod = Dictionary(grouping: targetModel.functions, by: \.moduleId)
        let baseFnsByFile = Dictionary(grouping: baseModel.functions, by: \.filePath)
        let targetFnsByFile = Dictionary(grouping: targetModel.functions, by: \.filePath)
        let baseOrgans = baseModel.anatomy?.organs ?? [:]
        let targetOrgans = targetModel.anatomy?.organs ?? [:]

        let allIds = Set(baseModById.keys).union(targetModById.keys).sorted()
        var diffs: [OrganismModuleDiff] = []
        var removedModels: [OrganismModule] = []
        var removedPositions: [String: OrganismNodePlacement] = [:]

        for modId in allIds {
            let bMod = baseModById[modId]
            let tMod = targetModById[modId]
            let bFileMap = Dictionary(uniqueKeysWithValues: (baseFilesByMod[modId] ?? []).map { ($0.filePath, $0) })
            let tFileMap = Dictionary(uniqueKeysWithValues: (targetFilesByMod[modId] ?? []).map { ($0.filePath, $0) })

            let addedFiles = tFileMap.keys.filter { bFileMap[$0] == nil }.sorted()
            let removedFiles = bFileMap.keys.filter { tFileMap[$0] == nil }.sorted()
            var modifiedFiles: [String] = []
            for path in bFileMap.keys.sorted() where tFileMap[path] != nil {
                if let bText = baseFiles[path], let tText = targetFiles[path] {
                    if bText != tText { modifiedFiles.append(path) }
                } else {
                    let bLoc = bFileMap[path]?.loc ?? 0
                    let tLoc = tFileMap[path]?.loc ?? 0
                    let bFns = (baseFnsByFile[path] ?? []).map(\.qualifiedName).sorted()
                    let tFns = (targetFnsByFile[path] ?? []).map(\.qualifiedName).sorted()
                    if bLoc != tLoc || bFns != tFns { modifiedFiles.append(path) }
                }
            }

            let status: OrganismDiffStatus
            if bMod == nil {
                status = .added
            } else if tMod == nil {
                status = .removed
                if let bMod {
                    removedModels.append(bMod)
                    if let placement = baseLayout.modulePositions[bMod.id] {
                        removedPositions[bMod.id] = placement
                    }
                }
            } else if !addedFiles.isEmpty || !removedFiles.isEmpty || !modifiedFiles.isEmpty || bMod?.loc != tMod?.loc {
                status = .modified
            } else {
                status = .unchanged
            }

            let locBefore = bMod?.loc ?? 0
            let locAfter = tMod?.loc ?? 0
            let mod = tMod ?? bMod!
            diffs.append(OrganismModuleDiff(
                moduleId: modId,
                name: mod.name,
                modulePath: mod.modulePath,
                status: status,
                locBefore: locBefore,
                locAfter: locAfter,
                locDelta: locAfter - locBefore,
                filesBefore: bMod?.fileCount ?? 0,
                filesAfter: tMod?.fileCount ?? 0,
                functionsBefore: baseFnsByMod[modId]?.count ?? 0,
                functionsAfter: targetFnsByMod[modId]?.count ?? 0,
                addedFiles: addedFiles,
                removedFiles: removedFiles,
                modifiedFiles: modifiedFiles,
                system: targetOrgans[modId]?.system ?? baseOrgans[modId]?.system
            ))
        }

        diffs.sort { lhs, rhs in
            let lr = statusRank(lhs.status)
            let rr = statusRank(rhs.status)
            if lr != rr { return lr < rr }
            let ld = abs(lhs.locDelta)
            let rd = abs(rhs.locDelta)
            if ld != rd { return ld > rd }
            return lhs.modulePath < rhs.modulePath
        }
        return (diffs, removedModels, removedPositions)
    }

    private static func diffFilesAndFunctions(
        baseModel: OrganismProgramModel,
        baseFiles: [String: String],
        targetModel: OrganismProgramModel,
        targetFiles: [String: String]
    ) -> [OrganismFileDiff] {
        let baseFileByPath = Dictionary(uniqueKeysWithValues: baseModel.files.map { ($0.filePath, $0) })
        let targetFileByPath = Dictionary(uniqueKeysWithValues: targetModel.files.map { ($0.filePath, $0) })
        let baseFnsByPath = Dictionary(grouping: baseModel.functions, by: \.filePath)
        let targetFnsByPath = Dictionary(grouping: targetModel.functions, by: \.filePath)

        let allPaths = Set(baseFileByPath.keys).union(targetFileByPath.keys).sorted()
        var results: [OrganismFileDiff] = []

        for path in allPaths {
            let bFile = baseFileByPath[path]
            let tFile = targetFileByPath[path]
            let bText = baseFiles[path]
            let tText = targetFiles[path]
            let bFns = baseFnsByPath[path] ?? []
            let tFns = targetFnsByPath[path] ?? []

            let status: OrganismDiffStatus
            if bFile == nil {
                status = .added
            } else if tFile == nil {
                status = .removed
            } else if let bText, let tText {
                status = (bText == tText) ? .unchanged : .modified
            } else if (bFile?.loc ?? 0) != (tFile?.loc ?? 0)
                || bFns.map(\.qualifiedName).sorted() != tFns.map(\.qualifiedName).sorted() {
                status = .modified
            } else {
                status = .unchanged
            }
            guard status != .unchanged else { continue }

            let fnDiffs = diffFunctionsInFile(
                filePath: path,
                fileStatus: status,
                baseFunctions: bFns,
                targetFunctions: tFns,
                baseText: bText,
                targetText: tText
            )
            let ref = tFile ?? bFile!
            let locBefore = bFile?.loc ?? 0
            let locAfter = tFile?.loc ?? 0
            results.append(OrganismFileDiff(
                fileId: ref.id,
                moduleId: ref.moduleId,
                filePath: path,
                name: ref.name,
                language: ref.language,
                status: status,
                locBefore: locBefore,
                locAfter: locAfter,
                locDelta: locAfter - locBefore,
                functions: fnDiffs
            ))
        }

        results.sort { lhs, rhs in
            let lr = statusRank(lhs.status), rr = statusRank(rhs.status)
            if lr != rr { return lr < rr }
            let ld = abs(lhs.locDelta), rd = abs(rhs.locDelta)
            if ld != rd { return ld > rd }
            return lhs.filePath < rhs.filePath
        }
        return results
    }

    private static func diffFunctionsInFile(
        filePath: String,
        fileStatus: OrganismDiffStatus,
        baseFunctions: [OrganismFunction],
        targetFunctions: [OrganismFunction],
        baseText: String?,
        targetText: String?
    ) -> [OrganismFunctionDiff] {
        let baseLines = baseText.map { RevisionFileContent.normalizedLines($0) }
        let targetLines = targetText.map { RevisionFileContent.normalizedLines($0) }

        func keyList(_ fns: [OrganismFunction]) -> [(key: String, fn: OrganismFunction)] {
            var counts: [String: Int] = [:]
            return fns.sorted {
                $0.sourceLocation.line != $1.sourceLocation.line
                    ? $0.sourceLocation.line < $1.sourceLocation.line
                    : $0.id < $1.id
            }.map { fn in
                let baseKey = fn.qualifiedName
                let idx = (counts[baseKey] ?? 0) + 1
                counts[baseKey] = idx
                return (idx == 1 ? baseKey : "\(baseKey)#\(idx)", fn)
            }
        }

        func bodySlice(for fn: OrganismFunction, lines: [String]?) -> String? {
            guard let lines, !lines.isEmpty else { return nil }
            let start = max(0, fn.sourceLocation.line - 1)
            let end = min(lines.count - 1, max(start, (fn.sourceLocation.endLine ?? fn.sourceLocation.line) - 1))
            guard start < lines.count else { return nil }
            return lines[start...end].joined(separator: "\n")
        }

        let bMap = Dictionary(uniqueKeysWithValues: keyList(baseFunctions))
        let tMap = Dictionary(uniqueKeysWithValues: keyList(targetFunctions))
        let allKeys = Set(bMap.keys).union(tMap.keys).sorted()
        var out: [OrganismFunctionDiff] = []

        for key in allKeys {
            let bFn = bMap[key]
            let tFn = tMap[key]
            let status: OrganismDiffStatus
            if fileStatus == .added || bFn == nil {
                status = .added
            } else if fileStatus == .removed || tFn == nil {
                status = .removed
            } else if let bFn, let tFn {
                if let bBody = bodySlice(for: bFn, lines: baseLines),
                   let tBody = bodySlice(for: tFn, lines: targetLines) {
                    status = (bBody == tBody) ? .unchanged : .modified
                } else {
                    status = (bFn.loc == tFn.loc) ? .unchanged : .modified
                }
            } else {
                status = .unchanged
            }

            let ref = tFn ?? bFn!
            let locBefore = bFn?.loc ?? 0
            let locAfter = tFn?.loc ?? 0
            out.append(OrganismFunctionDiff(
                functionId: ref.id,
                filePath: filePath,
                name: ref.name,
                qualifiedName: ref.qualifiedName,
                enclosingType: ref.enclosingType,
                status: status,
                lineBefore: bFn?.sourceLocation.line,
                lineAfter: tFn?.sourceLocation.line,
                locBefore: locBefore,
                locAfter: locAfter,
                locDelta: locAfter - locBefore
            ))
        }

        out.sort { lhs, rhs in
            let lr = statusRank(lhs.status), rr = statusRank(rhs.status)
            if lr != rr { return lr < rr }
            return (lhs.lineAfter ?? lhs.lineBefore ?? 0) < (rhs.lineAfter ?? rhs.lineBefore ?? 0)
        }
        return out
    }

    private static func diffChannels(
        baseModel: OrganismProgramModel,
        targetModel: OrganismProgramModel
    ) -> [OrganismChannelDiff] {
        let baseChById = Dictionary(uniqueKeysWithValues: (baseModel.anatomy?.channels ?? []).map { ($0.vesselId, $0) })
        let targetChById = Dictionary(uniqueKeysWithValues: (targetModel.anatomy?.channels ?? []).map { ($0.vesselId, $0) })
        let baseVById = Dictionary(uniqueKeysWithValues: baseModel.moduleVessels.map { ($0.id, $0) })
        let targetVById = Dictionary(uniqueKeysWithValues: targetModel.moduleVessels.map { ($0.id, $0) })
        var namesById: [String: String] = [:]
        for mod in baseModel.modules { namesById[mod.id] = mod.name }
        for mod in targetModel.modules { namesById[mod.id] = mod.name }

        let allIds = Set(baseVById.keys).union(targetVById.keys).sorted()
        var result: [OrganismChannelDiff] = []

        for vId in allIds {
            let bV = baseVById[vId]
            let tV = targetVById[vId]
            let bCh = baseChById[vId]
            let tCh = targetChById[vId]
            let ref = tV ?? bV!
            let bLines = bV?.distinctLineCount ?? 0
            let tLines = tV?.distinctLineCount ?? 0

            let status: OrganismDiffStatus
            if bV == nil {
                status = .added
            } else if tV == nil {
                status = .removed
            } else if bCh?.primaryProtocol != tCh?.primaryProtocol || bCh?.channelKind != tCh?.channelKind {
                status = .modified
            } else {
                continue
            }

            result.append(OrganismChannelDiff(
                vesselId: vId,
                sourceModuleId: ref.sourceModuleId,
                targetModuleId: ref.targetModuleId,
                sourceName: namesById[ref.sourceModuleId] ?? ref.sourceModuleId,
                targetName: namesById[ref.targetModuleId] ?? ref.targetModuleId,
                status: status,
                protocolBefore: bCh?.primaryProtocol,
                protocolAfter: tCh?.primaryProtocol,
                channelKind: tCh?.channelKind ?? bCh?.channelKind,
                lineDelta: tLines - bLines
            ))
        }

        result.sort { lhs, rhs in
            let lr = statusRank(lhs.status)
            let rr = statusRank(rhs.status)
            if lr != rr { return lr < rr }
            return lhs.vesselId < rhs.vesselId
        }
        return result
    }

    private static func diffExternalExchanges(
        baseModel: OrganismProgramModel,
        targetModel: OrganismProgramModel
    ) -> [OrganismExchangeDiff] {
        let baseById = Dictionary(uniqueKeysWithValues: (baseModel.anatomy?.externalExchanges ?? []).map { ($0.id, $0) })
        let targetById = Dictionary(uniqueKeysWithValues: (targetModel.anatomy?.externalExchanges ?? []).map { ($0.id, $0) })
        let allIds = Set(baseById.keys).union(targetById.keys).sorted()
        var result: [OrganismExchangeDiff] = []

        for exId in allIds {
            let bEx = baseById[exId]
            let tEx = targetById[exId]
            if bEx == nil, let tEx {
                result.append(OrganismExchangeDiff(
                    exchangeId: exId, peerName: tEx.peerName, direction: tEx.direction,
                    status: .added, dataFormat: tEx.dataFormat
                ))
            } else if tEx == nil, let bEx {
                result.append(OrganismExchangeDiff(
                    exchangeId: exId, peerName: bEx.peerName, direction: bEx.direction,
                    status: .removed, dataFormat: bEx.dataFormat
                ))
            } else if let bEx, let tEx, bEx.direction != tEx.direction || bEx.dataFormat != tEx.dataFormat {
                result.append(OrganismExchangeDiff(
                    exchangeId: exId, peerName: tEx.peerName, direction: tEx.direction,
                    status: .modified, dataFormat: tEx.dataFormat
                ))
            }
        }
        return result
    }

    private static func diffSecurity(
        baseModel: OrganismProgramModel,
        targetModel: OrganismProgramModel
    ) -> OrganismSecurityDiff? {
        guard let bSec = baseModel.anatomy?.security, let tSec = targetModel.anatomy?.security else {
            return nil
        }
        let bControls = Dictionary(uniqueKeysWithValues: bSec.controls.map { ($0.id, $0) })
        let tControls = Dictionary(uniqueKeysWithValues: tSec.controls.map { ($0.id, $0) })
        let addedIds = tControls.keys.filter { bControls[$0] == nil }.sorted()
        let removedIds = bControls.keys.filter { tControls[$0] == nil }.sorted()
        let addedTitles = addedIds.compactMap { tControls[$0]?.title }
        let removedTitles = removedIds.compactMap { bControls[$0]?.title }

        let bAssess = Dictionary(uniqueKeysWithValues: bSec.boundaryAssessments.map { ($0.exchangeId, $0) })
        let tAssess = Dictionary(uniqueKeysWithValues: tSec.boundaryAssessments.map { ($0.exchangeId, $0) })
        var newlyExposed: [String] = []
        var newlyProtected: [String] = []
        for (exId, tA) in tAssess.sorted(by: { $0.key < $1.key }) {
            let bStatus = bAssess[exId]?.status
            if tA.status == .exposed && bStatus != .exposed {
                newlyExposed.append(tA.peerName)
            } else if tA.status == .protected && bStatus != .protected {
                newlyProtected.append(tA.peerName)
            }
        }

        var parts: [String] = []
        if !addedIds.isEmpty { parts.append("+\(addedIds.count) controls") }
        if !removedIds.isEmpty { parts.append("-\(removedIds.count) controls") }
        if !newlyExposed.isEmpty { parts.append("\(newlyExposed.count) newly exposed") }
        if !newlyProtected.isEmpty { parts.append("\(newlyProtected.count) newly protected") }
        let summary = parts.isEmpty ? "No security posture changes" : parts.joined(separator: " · ")

        return OrganismSecurityDiff(
            addedControlIds: addedIds,
            removedControlIds: removedIds,
            addedControlTitles: addedTitles,
            removedControlTitles: removedTitles,
            newlyExposedBoundaries: newlyExposed,
            newlyProtectedBoundaries: newlyProtected,
            summary: summary
        )
    }

    private static func statusRank(_ status: OrganismDiffStatus) -> Int {
        switch status {
        case .added: return 0
        case .modified: return 1
        case .removed: return 2
        case .unchanged: return 3
        }
    }

    private static func formatSummary(
        addedMods: Int,
        modifiedMods: Int,
        removedMods: Int,
        addedFiles: Int,
        modifiedFiles: Int,
        removedFiles: Int,
        locDelta: Int
    ) -> String {
        if addedMods == 0 && modifiedMods == 0 && removedMods == 0 {
            return "No production architectural differences"
        }
        var parts: [String] = []
        if addedMods > 0 { parts.append("+\(addedMods) new") }
        if modifiedMods > 0 { parts.append("~\(modifiedMods) modified") }
        if removedMods > 0 { parts.append("-\(removedMods) removed") }
        let totalChangedFiles = addedFiles + modifiedFiles + removedFiles
        if totalChangedFiles > 0 {
            parts.append("\(totalChangedFiles) \(totalChangedFiles == 1 ? "file" : "files")")
        }
        if locDelta != 0 {
            parts.append(locDelta > 0 ? "+\(locDelta) LOC" : "\(locDelta) LOC")
        }
        return parts.joined(separator: " · ")
    }
}
