import Foundation

extension OrganismRevisionDiffAnalyzer {
    /// The functions one side has in a file, with the file's text to compare their bodies.
    private struct FunctionSide {
        let functions: [OrganismFunction]
        let lines: [String]?

        init(functions: [OrganismFunction], text: String?) {
            self.functions = functions
            lines = text.map { RevisionFileContent.normalizedLines($0) }
        }

        /// Functions by qualified name; repeated names get `#2`, `#3` in source order.
        var keyed: [String: OrganismFunction] {
            var counts: [String: Int] = [:]
            let ordered = functions.sorted {
                $0.sourceLocation.line != $1.sourceLocation.line
                    ? $0.sourceLocation.line < $1.sourceLocation.line
                    : $0.id < $1.id
            }
            return Dictionary(uniqueKeysWithValues: ordered.map { fn in
                let baseKey = fn.qualifiedName
                let idx = (counts[baseKey] ?? 0) + 1
                counts[baseKey] = idx
                return (idx == 1 ? baseKey : "\(baseKey)#\(idx)", fn)
            })
        }

        func body(of fn: OrganismFunction) -> String? {
            guard let lines, !lines.isEmpty else { return nil }
            let start = max(0, fn.sourceLocation.line - 1)
            let end = min(lines.count - 1, max(start, (fn.sourceLocation.endLine ?? fn.sourceLocation.line) - 1))
            guard start < lines.count else { return nil }
            return lines[start...end].joined(separator: "\n")
        }
    }

    static func diffFilesAndFunctions(base: OrganismDiffSnapshot, target: OrganismDiffSnapshot) -> [OrganismFileDiff] {
        let baseFileByPath = Dictionary(uniqueKeysWithValues: base.model.files.map { ($0.filePath, $0) })
        let targetFileByPath = Dictionary(uniqueKeysWithValues: target.model.files.map { ($0.filePath, $0) })
        let baseFnsByPath = Dictionary(grouping: base.model.functions, by: \.filePath)
        let targetFnsByPath = Dictionary(grouping: target.model.functions, by: \.filePath)

        var results = paired(baseFileByPath, targetFileByPath).compactMap { path, pair -> OrganismFileDiff? in
            let baseText = base.files[path]
            let targetText = target.files[path]
            let baseFunctions = baseFnsByPath[path] ?? []
            let targetFunctions = targetFnsByPath[path] ?? []

            let status: OrganismDiffStatus
            switch pair {
            case .added: status = .added
            case .removed: status = .removed
            case .kept(let before, let after):
                let old = FileContents(file: before, text: baseText, functions: baseFunctions)
                let new = FileContents(file: after, text: targetText, functions: targetFunctions)
                guard old.differs(from: new) else { return nil }
                status = .modified
            }

            let functions = diffFunctions(
                in: path,
                fileStatus: status,
                base: FunctionSide(functions: baseFunctions, text: baseText),
                target: FunctionSide(functions: targetFunctions, text: targetText)
            )
            return fileDiff(path, pair, status: status, functions: functions)
        }

        results.sort {
            changeOrder($0.status, $0.locDelta, $0.filePath) < changeOrder($1.status, $1.locDelta, $1.filePath)
        }
        return results
    }

    private static func fileDiff(
        _ path: String,
        _ pair: OrganismDiffPair<OrganismFile>,
        status: OrganismDiffStatus,
        functions: [OrganismFunctionDiff]
    ) -> OrganismFileDiff {
        let ref = pair.current
        let locBefore = pair.base?.loc ?? 0
        let locAfter = pair.target?.loc ?? 0
        return OrganismFileDiff(
            fileId: ref.id,
            moduleId: ref.moduleId,
            filePath: path,
            name: ref.name,
            language: ref.language,
            status: status,
            locBefore: locBefore,
            locAfter: locAfter,
            locDelta: locAfter - locBefore,
            functions: functions
        )
    }

    private static func diffFunctions(
        in filePath: String,
        fileStatus: OrganismDiffStatus,
        base: FunctionSide,
        target: FunctionSide
    ) -> [OrganismFunctionDiff] {
        var out = paired(base.keyed, target.keyed).map { _, pair in
            let status = functionStatus(pair, fileStatus: fileStatus, base: base, target: target)
            return functionDiff(filePath, pair, status: status)
        }
        out.sort { lhs, rhs in
            let lr = statusRank(lhs.status), rr = statusRank(rhs.status)
            if lr != rr { return lr < rr }
            return (lhs.lineAfter ?? lhs.lineBefore ?? 0) < (rhs.lineAfter ?? rhs.lineBefore ?? 0)
        }
        return out
    }

    private static func functionStatus(
        _ pair: OrganismDiffPair<OrganismFunction>,
        fileStatus: OrganismDiffStatus,
        base: FunctionSide,
        target: FunctionSide
    ) -> OrganismDiffStatus {
        if fileStatus == .added || pair.base == nil { return .added }
        if fileStatus == .removed || pair.target == nil { return .removed }
        guard case .kept(let before, let after) = pair else { return .unchanged }
        if let oldBody = base.body(of: before), let newBody = target.body(of: after) {
            return oldBody == newBody ? .unchanged : .modified
        }
        return before.loc == after.loc ? .unchanged : .modified
    }

    private static func functionDiff(
        _ filePath: String,
        _ pair: OrganismDiffPair<OrganismFunction>,
        status: OrganismDiffStatus
    ) -> OrganismFunctionDiff {
        let ref = pair.current
        let locBefore = pair.base?.loc ?? 0
        let locAfter = pair.target?.loc ?? 0
        return OrganismFunctionDiff(
            functionId: ref.id,
            filePath: filePath,
            name: ref.name,
            qualifiedName: ref.qualifiedName,
            enclosingType: ref.enclosingType,
            status: status,
            lineBefore: pair.base?.sourceLocation.line,
            lineAfter: pair.target?.sourceLocation.line,
            locBefore: locBefore,
            locAfter: locAfter,
            locDelta: locAfter - locBefore
        )
    }
}
