import Foundation

// MARK: - Symbol Extractor (Exact startLine...endLine & Container Stack)

struct SymbolExtractionResult {
    let symbols: [StaticSymbol]
    let containerPropertyTypes: [String: [String: String]]
}

enum StaticSymbolExtractor {
    static func extractSymbols(
        strippedLines: [String],
        path: String,
        language: StaticCodeLanguage,
        importLines: Set<Int>
    ) -> SymbolExtractionResult {
        if language.usesIndentationBlocks {
            var scanner = StaticPythonSymbolScanner(strippedLines: strippedLines, path: path, importLines: importLines)
            return scanner.scan()
        }
        var scanner = StaticBraceSymbolScanner(
            strippedLines: strippedLines, path: path, language: language, importLines: importLines)
        return scanner.scan()
    }
}
