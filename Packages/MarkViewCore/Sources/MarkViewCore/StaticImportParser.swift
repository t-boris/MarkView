import Foundation

// MARK: - Import Parser (JS/TS and Python)

enum StaticImportParser {
    static func parseImports(
        commentStrippedLines: [String],
        fromPath: String,
        language: StaticCodeLanguage,
        knownPaths: Set<String>
    ) -> FileImports {
        var collector = StaticImportCollector(fromPath: fromPath, knownPaths: knownPaths)
        switch language {
        case .javascript, .typescript:
            collector.scanJSTS(commentStrippedLines)
        case .python:
            collector.scanPython(commentStrippedLines)
        default:
            return .empty
        }
        return collector.imports
    }

    static func isValidIdentifier(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard let first = bytes.first, StaticLexer.isIdentStart(first) else { return false }
        return bytes.dropFirst().allSatisfy { StaticLexer.isIdentContinue($0) }
    }

    static func directoryName(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[path.startIndex..<slash])
    }
}

/// The imports of one file while its lines are being read.
struct StaticImportCollector {
    let fromPath: String
    let knownPaths: Set<String>
    var namedBindings: [String: ImportedSymbolBinding] = [:]
    var namespaceBindings: [String: String] = [:]
    var importLines = Set<Int>()

    var imports: FileImports {
        FileImports(namedBindings: namedBindings, namespaceBindings: namespaceBindings, importLines: importLines)
    }

    /// Records the 0-based line indices `start...end` as part of an import statement.
    mutating func markImportLines(_ start: Int, _ end: Int) {
        for line in (start + 1)...(end + 1) {
            importLines.insert(line)
        }
    }
}
