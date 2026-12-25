import Foundation

/// The files, functions and entry points of one program model, collected file by file.
struct OrganismProgramInventory {
    private(set) var files: [OrganismFile] = []
    private(set) var functions: [OrganismFunction] = []
    private var filesByModule: [String: [OrganismFile]] = [:]
    private var functionsByFileId: [String: [Int]] = [:]
    private var entryPoints = OrganismEntryPointRegistry()

    init(sources: OrganismSources, indexed: SourceIndexSnapshot? = nil) {
        let symbolIndex = indexed == nil ? sources.symbolIndex() : nil
        files.reserveCapacity(sources.sortedPaths.count)
        for path in sources.sortedPaths {
            let source = OrganismSourceFile(
                path: path, language: sources.language(of: path), rawLines: sources.rawLines[path] ?? []
            )
            addFile(source, lineCount: sources.lineCounts[path] ?? 0)
            let declarations = indexed?.files[path]?.functions
                ?? OrganismFunctionExtractor.functions(in: source, symbols: symbolIndex?.symbols(in: path) ?? [])
            addFunctions(of: source, declarations: declarations)
            addScriptEntryPoint(of: source)
        }
    }

    private mutating func addFile(_ source: OrganismSourceFile, lineCount: Int) {
        let precision = OrganismModelBuilder.precision(for: source.language)
        var file = OrganismFile(
            identity: .init(id: source.fileId, filePath: source.path, name: (source.path as NSString).lastPathComponent),
            module: source.module,
            content: .init(language: source.language, precision: precision, loc: lineCount, isParsed: precision == .filesAndFunctions),
            sourceLocation: OrganismSourceLocation(filePath: source.path, line: 1, endLine: max(1, lineCount))
        )
        file.isProduction = !OrganismAnatomyAnalyzer.isNoisePath(source.path)
        files.append(file)
        filesByModule[source.modulePath, default: []].append(file)
    }

    private mutating func addFunctions(of source: OrganismSourceFile, declarations: [OrganismExtractedFunction]) {
        let swiftMainTypes = source.language == "swift"
            ? OrganismEntryPointDetector.swiftAtMainTypes(rawLines: source.rawLines) : Set<String>()
        var baseIdCounts: [String: Int] = [:]

        for decl in declarations {
            let baseId = "fn:\(source.modulePath)|\(source.path)|\(decl.enclosingType ?? "")|\(decl.name)"
            let count = (baseIdCounts[baseId] ?? 0) + 1
            baseIdCounts[baseId] = count
            let fnId = count == 1 ? baseId : "\(baseId)#\(count)"
            let entryKind = OrganismEntryPointDetector.entryKind(of: decl, in: source, swiftMainTypes: swiftMainTypes)
            let function = Self.function(decl, id: fnId, in: source, isEntryPoint: entryKind != nil)
            functionsByFileId[source.fileId, default: []].append(functions.count)
            functions.append(function)

            if let kind = entryKind {
                entryPoints.add(OrganismEntryPoint(
                    identity: .init(id: "ep:\(kind)|\(fnId)", name: function.qualifiedName, kind: kind),
                    filePath: source.path, line: decl.startLine, functionId: fnId
                ), moduleId: source.moduleId)
            }
        }
    }

    private static func function(
        _ decl: OrganismExtractedFunction, id: String, in source: OrganismSourceFile, isEntryPoint: Bool
    ) -> OrganismFunction {
        var function = OrganismFunction(
            identity: .init(
                id: id, enclosingType: decl.enclosingType, name: decl.name,
                qualifiedName: decl.enclosingType.map { "\($0).\(decl.name)" } ?? decl.name
            ),
            container: .init(fileId: source.fileId, filePath: source.path, module: source.module),
            declaration: .init(
                language: source.language, loc: max(1, decl.endLine - decl.startLine + 1),
                sourceLocation: OrganismSourceLocation(filePath: source.path, line: decl.startLine, endLine: decl.endLine)
            ),
            isEntryPoint: isEntryPoint
        )
        if source.rawLines.indices.contains(decl.startLine - 1) {
            let header = source.rawLines[decl.startLine - 1]
            switch source.language {
            case "go": function.isPublicInterface = decl.name.first?.isUppercase
            case "swift", "kotlin", "java", "csharp", "rust", "typescript", "javascript", "php":
                function.isPublicInterface = header.contains(#/^\s*(?:(?:final|static|async|override)\s+)*(?:public|open|export|pub)\s+/#)
            default: break
            }
        }
        return function
    }

    private mutating func addScriptEntryPoint(of source: OrganismSourceFile) {
        let fileFunctions = (functionsByFileId[source.fileId] ?? []).map { functions[$0] }
        if let entry = OrganismEntryPointDetector.scriptEntryPoint(in: source, fileFunctions: fileFunctions) {
            entryPoints.add(entry, moduleId: source.moduleId)
        }
    }

    /// Merges external Process workflow entry hints, marking the innermost function around each hinted line.
    mutating func addProcessEntryHints(_ hints: [OrganismExternalEntryHint], fileSet: Set<String>) {
        for hint in hints {
            let path = OrganismModelBuilder.normalizeRelativePath(hint.filePath)
            guard fileSet.contains(path) else { continue }
            let matchedFnId = markInnermostFunction(path: path, line: hint.line)
            let epId = matchedFnId.map { "ep:processWorkflow|\($0)|\(hint.name)" } ?? "ep:processWorkflow|\(path)|\(hint.name)"
            entryPoints.add(OrganismEntryPoint(
                identity: .init(id: epId, name: hint.name, kind: "processWorkflow"),
                filePath: path, line: max(1, hint.line), functionId: matchedFnId
            ), moduleId: OrganismModelBuilder.moduleId(for: OrganismModelBuilder.modulePath(for: path)))
        }
    }

    private mutating func markInnermostFunction(path: String, line: Int) -> String? {
        func endLine(_ index: Int) -> Int {
            functions[index].sourceLocation.endLine ?? functions[index].sourceLocation.line
        }
        func span(_ index: Int) -> Int { endLine(index) - functions[index].sourceLocation.line }
        let innermost = (functionsByFileId[OrganismModelBuilder.fileId(for: path)] ?? [])
            .filter { functions[$0].sourceLocation.line <= line && line <= endLine($0) }
            .min { span($0) < span($1) }
        guard let innermost else { return nil }
        functions[innermost].isEntryPoint = true
        return functions[innermost].id
    }

    /// Projects exact membership while preserving individual file and function identities.
    mutating func logicalModules(_ groups: [IndexedSourceGroup]) -> [OrganismModule] {
        let byPath = Dictionary(uniqueKeysWithValues: groups.flatMap { group in group.paths.map { ($0, group) } })
        let entries = modules().flatMap(\.entryPoints)
        for index in files.indices {
            let group = byPath[files[index].filePath]
            let path = "source:" + (group?.id ?? "unassigned:" + files[index].filePath)
            files[index].modulePath = path
            files[index].moduleId = OrganismModelBuilder.moduleId(for: path)
        }
        let byFile = Dictionary(uniqueKeysWithValues: files.map { ($0.filePath, $0) })
        for index in functions.indices {
            guard let file = byFile[functions[index].filePath] else { continue }
            functions[index].modulePath = file.modulePath
            functions[index].moduleId = file.moduleId
        }
        let entriesByModule = Dictionary(grouping: entries) { byFile[$0.filePath]?.moduleId ?? "" }
        return Dictionary(grouping: files, by: \.moduleId).map { id, members in
            let path = members.first?.modulePath ?? "source:unassigned"
            let name = members.first.flatMap { byPath[$0.filePath]?.name } ?? "Unassigned code"
            return OrganismModule(
                identity: .init(id: id, modulePath: path, name: name, parentId: nil),
                size: .init(primaryLanguage: Self.dominantLanguage(in: members), loc: members.reduce(0) { $0 + $1.loc },
                            fileCount: members.count),
                entryPoints: (entriesByModule[id] ?? []).sorted { $0.id < $1.id }
            )
        }.sorted { $0.id < $1.id }
    }

    func modules() -> [OrganismModule] {
        let sortedModulePaths = filesByModule.keys.sorted()
        let modulePathSet = Set(sortedModulePaths)
        return sortedModulePaths.map { modPath in
            let modFiles = filesByModule[modPath] ?? []
            let modId = OrganismModelBuilder.moduleId(for: modPath)
            return OrganismModule(
                identity: .init(
                    id: modId, modulePath: modPath,
                    name: modPath == "." ? "." : (modPath as NSString).lastPathComponent,
                    parentId: Self.nearestParentModuleId(for: modPath, existingModules: modulePathSet)
                ),
                size: .init(
                    primaryLanguage: Self.dominantLanguage(in: modFiles),
                    loc: modFiles.reduce(0) { $0 + $1.loc },
                    fileCount: modFiles.count
                ),
                entryPoints: entryPoints.sortedEntries(moduleId: modId)
            )
        }
    }

    func languageReports() -> [OrganismLanguageReport] {
        var fileCounts: [String: Int] = [:], parsedCounts: [String: Int] = [:], fnCounts: [String: Int] = [:]
        for file in files {
            fileCounts[file.language, default: 0] += 1
            if file.isParsed { parsedCounts[file.language, default: 0] += 1 }
        }
        for fn in functions { fnCounts[fn.language, default: 0] += 1 }
        return fileCounts.keys.sorted().map { lang in
            OrganismLanguageReport(
                language: lang, precision: OrganismModelBuilder.precision(for: lang),
                fileCount: fileCounts[lang] ?? 0, functionCount: fnCounts[lang] ?? 0, parsedFileCount: parsedCounts[lang] ?? 0
            )
        }
    }

    private static func dominantLanguage(in files: [OrganismFile]) -> String {
        var locByLang: [String: Int] = [:]
        for file in files { locByLang[file.language, default: 0] += max(1, file.loc) }
        let nonUnknown = locByLang.filter { $0.key != "unknown" }
        let pool = nonUnknown.isEmpty ? locByLang : nonUnknown
        return pool.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? "unknown"
    }

    private static func nearestParentModuleId(for modPath: String, existingModules: Set<String>) -> String? {
        guard modPath != "." else { return nil }
        var current = (modPath as NSString).deletingLastPathComponent
        while !current.isEmpty {
            if existingModules.contains(current) { return OrganismModelBuilder.moduleId(for: current) }
            current = (current as NSString).deletingLastPathComponent
        }
        return existingModules.contains(".") ? OrganismModelBuilder.moduleId(for: ".") : nil
    }
}
