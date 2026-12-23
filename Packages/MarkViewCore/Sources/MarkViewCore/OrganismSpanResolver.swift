import Foundation

/// The facts of a span that its source resolution reads.
struct OrganismSpanQuery {
    let serviceName: String
    let operationName: String
    let attributes: [String: String]
    let code: OrganismSpanCodeLocation
}

/// The 3-tier trace-to-source mapping resolution (DEC-008).
enum OrganismSpanResolver {
    static func resolve(
        _ query: OrganismSpanQuery,
        against model: OrganismProgramModel,
        mappings: OrganismMappingTable
    ) -> OrganismSpanResolution {
        if let tier1 = resolveTier1ServiceOperation(query, against: model, mappings: mappings.serviceOperations) {
            return tier1
        }
        if let tier2 = resolveTier2CodeAttributes(query, against: model) { return tier2 }
        if let tier3 = resolveTier3ServiceOnly(
            serviceName: query.serviceName, against: model, mappings: mappings.serviceModules
        ) { return tier3 }
        return .unmapped
    }

    private static func resolveTier1ServiceOperation(
        _ query: OrganismSpanQuery,
        against model: OrganismProgramModel,
        mappings: [OrganismServiceOperationMapping]
    ) -> OrganismSpanResolution? {
        guard !query.serviceName.isEmpty, !mappings.isEmpty else { return nil }
        for opName in candidateOperations(query) {
            let matchingEntries = mappings.filter { $0.service == query.serviceName && $0.operation == opName }
            guard !matchingEntries.isEmpty else { continue }
            var resolvedTargets: [OrganismSpanResolution] = []
            for entry in matchingEntries {
                if let res = resolveServiceOperationEntry(entry, against: model), !resolvedTargets.contains(res) {
                    resolvedTargets.append(res)
                }
            }
            return resolvedTargets.count == 1 ? resolvedTargets[0] : nil
        }
        return nil
    }

    /// The operation names a mapping rule may use for this span, in the order they are tried.
    private static func candidateOperations(_ query: OrganismSpanQuery) -> [String] {
        var candidateOps: [String] = query.operationName.isEmpty ? [] : [query.operationName]
        for attrKey in ["code.operation", "operation.name"] {
            if let op = OrganismTraceJSON.nonEmpty(query.attributes[attrKey]), !candidateOps.contains(op) { candidateOps.append(op) }
        }
        return candidateOps
    }

    private static func resolveServiceOperationEntry(
        _ entry: OrganismServiceOperationMapping,
        against model: OrganismProgramModel
    ) -> OrganismSpanResolution? {
        switch entry.targetKind {
        case "function": return resolveFunctionEntry(entry, against: model)
        case "file": return resolveFileEntry(entry, against: model)
        case "module": return resolveModuleEntry(entry, against: model)
        default: return nil
        }
    }

    private static func modulePath(of entry: OrganismServiceOperationMapping) -> String? {
        entry.modulePath.flatMap(OrganismTraceJSON.nonEmpty).map(normalizeModulePath)
    }

    private static func filePath(of entry: OrganismServiceOperationMapping) -> String? {
        entry.filePath.flatMap(OrganismTraceJSON.nonEmpty).map(OrganismModelBuilder.normalizeRelativePath)
    }

    private static func resolveFunctionEntry(
        _ entry: OrganismServiceOperationMapping,
        against model: OrganismProgramModel
    ) -> OrganismSpanResolution? {
        let normMod = modulePath(of: entry)
        let normFile = filePath(of: entry)
        let enclosingType = OrganismTraceJSON.nonEmpty(entry.enclosingType)
        let functionName = OrganismTraceJSON.nonEmpty(entry.functionName)
        guard functionName != nil || (normFile != nil && entry.line != nil) else { return nil }

        var candidates = model.functions
        if let normMod { candidates = candidates.filter { $0.modulePath == normMod } }
        if let normFile { candidates = candidates.filter { $0.filePath == normFile } }
        if let enclosingType { candidates = candidates.filter { $0.enclosingType == enclosingType } }
        if let functionName {
            candidates = functionsNamed(functionName, enclosingType: enclosingType, in: candidates)
        }
        if let line = entry.line {
            candidates = narrowed(candidates, toLine: line, isNamed: functionName != nil)
        }
        guard candidates.count == 1, let fn = candidates.first else { return nil }
        return functionResolution(fn, requestedLine: entry.line, source: .projectServiceOperation)
    }

    private static func functionsNamed(
        _ functionName: String,
        enclosingType: String?,
        in candidates: [OrganismFunction]
    ) -> [OrganismFunction] {
        let parsed = OrganismSymbolMatcher.parseCodeFunctionIdentifier(functionName, namespace: enclosingType)
        let exactQualified = candidates.filter { $0.qualifiedName == functionName }
        if exactQualified.count == 1 { return exactQualified }
        if let parsedType = parsed.enclosingType {
            let typed = candidates.filter { $0.enclosingType == parsedType && $0.name == parsed.name }
            return !typed.isEmpty ? typed : candidates.filter { $0.name == parsed.name }
        }
        return candidates.filter { $0.name == parsed.name || $0.name == functionName }
    }

    /// The line breaks a tie between names; without a name it is the only thing that selects the function.
    private static func narrowed(_ candidates: [OrganismFunction], toLine line: Int, isNamed: Bool) -> [OrganismFunction] {
        if candidates.count > 1 {
            let containing = OrganismSymbolMatcher.innermostFunctionsContaining(line: line, in: candidates)
            return containing.isEmpty ? candidates : containing
        }
        return isNamed ? candidates : OrganismSymbolMatcher.innermostFunctionsContaining(line: line, in: candidates)
    }

    private static func resolveFileEntry(
        _ entry: OrganismServiceOperationMapping,
        against model: OrganismProgramModel
    ) -> OrganismSpanResolution? {
        let normMod = modulePath(of: entry)
        guard let normFile = filePath(of: entry), !normFile.isEmpty else { return nil }
        let candidates = model.files.filter { $0.filePath == normFile && (normMod == nil || $0.modulePath == normMod) }
        guard candidates.count == 1, let file = candidates.first else { return nil }
        return fileResolution(file, line: entry.line ?? 1, source: .projectServiceOperation)
    }

    private static func resolveModuleEntry(
        _ entry: OrganismServiceOperationMapping,
        against model: OrganismProgramModel
    ) -> OrganismSpanResolution? {
        guard let normMod = modulePath(of: entry), !normMod.isEmpty else { return nil }
        let candidates = model.modules.filter { $0.modulePath == normMod }
        guard candidates.count == 1, let mod = candidates.first else { return nil }
        return moduleResolution(mod, source: .projectServiceOperation)
    }

    private static func resolveTier2CodeAttributes(
        _ query: OrganismSpanQuery,
        against model: OrganismProgramModel
    ) -> OrganismSpanResolution? {
        let codeNamespace = OrganismTraceJSON.nonEmpty(query.attributes["code.namespace"])
        if let rawFile = query.code.filePath,
           let file = OrganismSymbolMatcher.matchUniqueFile(rawPath: rawFile, in: model.files) {
            if let fn = function(in: file, query: query, namespace: codeNamespace, model: model) {
                return functionResolution(fn, requestedLine: query.code.lineNumber, source: .codeAttributes)
            }
            return fileResolution(file, line: query.code.lineNumber ?? 1, source: .codeAttributes)
        }

        if let rawFn = query.code.functionName,
           let fn = OrganismSymbolMatcher.matchUniqueFunction(
            rawName: rawFn, namespace: codeNamespace, lineNumber: query.code.lineNumber,
            in: model.functions, allowModulePrefixFallback: false
           ) {
            return functionResolution(fn, requestedLine: query.code.lineNumber, source: .codeAttributes)
        }
        return nil
    }

    /// The function of `file` that the span's name, or else its line, identifies.
    private static func function(
        in file: OrganismFile,
        query: OrganismSpanQuery,
        namespace: String?,
        model: OrganismProgramModel
    ) -> OrganismFunction? {
        let fileFunctions = model.functions.filter { $0.fileId == file.id }
        if let rawFn = query.code.functionName {
            return OrganismSymbolMatcher.matchUniqueFunction(
                rawName: rawFn, namespace: namespace, lineNumber: query.code.lineNumber,
                in: fileFunctions, allowModulePrefixFallback: true
            )
        }
        guard let line = query.code.lineNumber else { return nil }
        let containing = OrganismSymbolMatcher.innermostFunctionsContaining(line: line, in: fileFunctions)
        return containing.count == 1 ? containing.first : nil
    }

    private static func resolveTier3ServiceOnly(
        serviceName: String,
        against model: OrganismProgramModel,
        mappings: [OrganismServiceModuleMapping]
    ) -> OrganismSpanResolution? {
        guard !serviceName.isEmpty else { return nil }
        var matchedModules: [OrganismModule] = []
        var seenIds = Set<String>()
        for entry in mappings where entry.service == serviceName {
            let normMod = normalizeModulePath(entry.modulePath)
            guard !normMod.isEmpty else { continue }
            for mod in model.modules where mod.modulePath == normMod && seenIds.insert(mod.id).inserted {
                matchedModules.append(mod)
            }
        }
        guard matchedModules.count == 1, let onlyMod = matchedModules.first else { return nil }
        return moduleResolution(onlyMod, source: .projectServiceOnly)
    }

    private static func moduleResolution(_ mod: OrganismModule, source: OrganismSpanResolutionSource) -> OrganismSpanResolution {
        OrganismSpanResolution(
            status: .mapped, source: source, precision: .module,
            target: OrganismSourceReference(moduleId: mod.id), label: mod.modulePath
        )
    }

    private static func fileResolution(
        _ file: OrganismFile,
        line: Int,
        source: OrganismSpanResolutionSource
    ) -> OrganismSpanResolution {
        OrganismSpanResolution(
            status: .mapped, source: source, precision: .file,
            target: OrganismSourceReference(moduleId: file.moduleId, fileId: file.id, filePath: file.filePath, line: line),
            label: file.filePath
        )
    }

    private static func functionResolution(
        _ fn: OrganismFunction,
        requestedLine: Int?,
        source: OrganismSpanResolutionSource
    ) -> OrganismSpanResolution {
        let endLine = fn.sourceLocation.endLine ?? fn.sourceLocation.line
        let line = requestedLine.flatMap { ($0 >= fn.sourceLocation.line && $0 <= endLine) ? $0 : nil } ?? fn.sourceLocation.line
        return OrganismSpanResolution(
            status: .mapped, source: source, precision: .function,
            target: OrganismSourceReference(
                moduleId: fn.moduleId, fileId: fn.fileId, functionId: fn.id, filePath: fn.filePath, line: line
            ),
            label: fn.qualifiedName
        )
    }

    private static func normalizeModulePath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed == "." ? "." : OrganismModelBuilder.normalizeRelativePath(trimmed)
    }
}
