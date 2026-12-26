import Foundation

/// One source file as the line scanners read it.
struct OrganismSourceFile {
    let path: String
    let language: String
    let rawLines: [String]
}

/// A function declaration found in a source file.
struct OrganismExtractedFunction: Codable, Sendable {
    let name: String
    let enclosingType: String?
    let startLine: Int
    let endLine: Int
}

/// Finds the function declarations of a source file: through the static symbol index where the language has one,
/// otherwise by scanning its lines.
enum OrganismFunctionExtractor {
    static func functions(in source: OrganismSourceFile, symbolIndex: StaticSymbolIndex) -> [OrganismExtractedFunction] {
        functions(in: source, symbols: symbolIndex.symbols(in: source.path))
    }

    static func functions(in source: OrganismSourceFile, symbols: [StaticSymbol]) -> [OrganismExtractedFunction] {
        let language = source.language
        if OrganismModelBuilder.staticSymbolLanguages.contains(language) {
            var results = symbols
                .filter { $0.kind == .function || $0.kind == .method }
                .map { OrganismExtractedFunction(name: $0.name, enclosingType: $0.container, startLine: $0.startLine, endLine: max($0.startLine, $0.endLine)) }
            if language == "objectivec" || language == "objectivecpp" {
                let existingKeys = Set(results.map { "\($0.startLine):\($0.name)" })
                for m in extractObjectiveCMethods(rawLines: source.rawLines) where !existingKeys.contains("\(m.startLine):\(m.name)") {
                    results.append(m)
                }
            }
            return results.sorted { $0.startLine != $1.startLine ? $0.startLine < $1.startLine : $0.name < $1.name }
        }
        guard OrganismModelBuilder.extraFunctionLanguages.contains(language) else { return [] }
        return extractExtraLanguageFunctions(language: language, rawLines: source.rawLines)
    }

    private static func extractObjectiveCMethods(rawLines: [String]) -> [OrganismExtractedFunction] {
        guard let implRegex = OrganismRegex.compile(#"^\s*@implementation\s+([A-Za-z_]\w*)"#),
              let methodRegex = OrganismRegex.compile(#"^\s*[-+]\s*\([^)]+\)\s*([A-Za-z_]\w*)"#) else { return [] }
        var currentClass: String?
        var out: [OrganismExtractedFunction] = []
        for (idx, line) in rawLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("@end") { currentClass = nil; continue }
            if let cls = OrganismRegex.firstGroup(implRegex, in: line) { currentClass = cls; continue }
            if let sel = OrganismRegex.firstGroup(methodRegex, in: line), !trimmed.hasSuffix(";") {
                out.append(OrganismExtractedFunction(name: sel, enclosingType: currentClass, startLine: idx + 1, endLine: findBraceBlockEndLine(lines: rawLines, startIndex: idx)))
            }
        }
        return out
    }

    private static func extractExtraLanguageFunctions(language: String, rawLines: [String]) -> [OrganismExtractedFunction] {
        switch language {
        case "ruby": return extractRubyFunctions(rawLines: rawLines)
        case "php":
            return extractBraceExtraFunctions(
                rawLines: rawLines,
                typePattern: #"^\s*(?:abstract\s+|final\s+|readonly\s+)*(?:class|trait|interface|enum)\s+([A-Za-z_]\w*)"#,
                fnPattern: #"^\s*(?:(?:public|private|protected|static|final|abstract)\s+)*function\s+&?\s*([A-Za-z_]\w*)\s*\("#
            )
        case "scala":
            return extractBraceExtraFunctions(
                rawLines: rawLines,
                typePattern: #"^\s*(?:case\s+|sealed\s+|abstract\s+|final\s+)*(?:class|object|trait)\s+([A-Za-z_]\w*)"#,
                fnPattern: #"^\s*(?:(?:private|protected|override|final|implicit|inline)\s+)*def\s+([A-Za-z_]\w*)"#
            )
        case "dart":
            return extractBraceExtraFunctions(
                rawLines: rawLines,
                typePattern: #"^\s*(?:abstract\s+|base\s+|final\s+|sealed\s+|mixin\s+)*(?:class|mixin|extension)\s+([A-Za-z_]\w*)"#,
                fnPattern: #"^\s*(?:(?:static|external|late|const|final|Future<[^>]+>|[\w<>?]+)\s+)*([A-Za-z_]\w*)\s*\([^;{}]*\)\s*(?:async\s*)?\{"#
            )
        case "lua": return extractLuaFunctions(rawLines: rawLines)
        case "shell": return extractShellFunctions(rawLines: rawLines)
        default: return []
        }
    }

    private static func extractRubyFunctions(rawLines: [String]) -> [OrganismExtractedFunction] {
        guard let typeRegex = OrganismRegex.compile(#"^\s*(?:class|module)\s+([A-Za-z_][\w:]*)"#),
              let defRegex = OrganismRegex.compile(#"^\s*def\s+(?:self\.)?([A-Za-z_][\w?!]*)"#) else { return [] }
        var typeStack: [(name: String, indent: Int)] = []
        var out: [OrganismExtractedFunction] = []
        for (idx, line) in rawLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indent = leadingSpaces(of: line)
            if isRubyEnd(trimmed) {
                while let top = typeStack.last, indent <= top.indent { typeStack.removeLast() }
                continue
            }
            if let typeName = OrganismRegex.firstGroup(typeRegex, in: line) { typeStack.append((typeName, indent)); continue }
            if let fnName = OrganismRegex.firstGroup(defRegex, in: line) {
                out.append(OrganismExtractedFunction(
                    name: fnName, enclosingType: containerName(typeStack.map(\.name)), startLine: idx + 1,
                    endLine: findIndentEndLine(lines: rawLines, startIndex: idx, startIndent: indent, endKeyword: "end")
                ))
            }
        }
        return out
    }

    private static func isRubyEnd(_ trimmed: String) -> Bool {
        trimmed == "end" || trimmed.hasPrefix("end ") || trimmed.hasPrefix("end#")
    }

    /// The dotted name of the types open around a declaration.
    private static func containerName(_ openTypes: [String]) -> String? {
        openTypes.isEmpty ? nil : openTypes.joined(separator: ".")
    }

    private static func extractLuaFunctions(rawLines: [String]) -> [OrganismExtractedFunction] {
        guard let fnRegex = OrganismRegex.compile(#"^\s*(?:local\s+)?function\s+([A-Za-z_][\w.:]*)\s*\("#) else { return [] }
        var out: [OrganismExtractedFunction] = []
        for (idx, line) in rawLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("--") { continue }
            if let rawName = OrganismRegex.firstGroup(fnRegex, in: line) {
                let parts = rawName.split(whereSeparator: { $0 == "." || $0 == ":" }).map(String.init)
                let container = parts.count > 1 ? parts.dropLast().joined(separator: ".") : nil
                out.append(OrganismExtractedFunction(name: parts.last ?? rawName, enclosingType: container, startLine: idx + 1, endLine: findIndentEndLine(lines: rawLines, startIndex: idx, startIndent: leadingSpaces(of: line), endKeyword: "end")))
            }
        }
        return out
    }

    private static func extractShellFunctions(rawLines: [String]) -> [OrganismExtractedFunction] {
        guard let fnRegex = OrganismRegex.compile(#"^\s*(?:function\s+([A-Za-z_]\w*)(?:\s*\(\s*\))?|([A-Za-z_]\w*)\s*\(\s*\))\s*\{"#) else { return [] }
        var out: [OrganismExtractedFunction] = []
        for (idx, line) in rawLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if let match = fnRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let name = OrganismRegex.firstNonEmptyGroup(match, in: line) {
                out.append(OrganismExtractedFunction(name: name, enclosingType: nil, startLine: idx + 1, endLine: findBraceBlockEndLine(lines: rawLines, startIndex: idx)))
            }
        }
        return out
    }

    private static func extractBraceExtraFunctions(rawLines: [String], typePattern: String, fnPattern: String) -> [OrganismExtractedFunction] {
        guard let typeRegex = OrganismRegex.compile(typePattern), let fnRegex = OrganismRegex.compile(fnPattern) else { return [] }
        let skipKeywords: Set<String> = ["if", "for", "while", "switch", "catch", "return", "else", "when", "do"]
        var braceDepth = 0
        var typeStack: [(name: String, openDepth: Int)] = []
        var out: [OrganismExtractedFunction] = []

        for (idx, line) in rawLines.enumerated() {
            if isBlankOrBraceComment(line) { continue }
            let opens = line.filter { $0 == "{" }.count
            let closes = line.filter { $0 == "}" }.count
            if let typeName = OrganismRegex.firstGroup(typeRegex, in: line), opens > 0 {
                typeStack.append((typeName, braceDepth + 1))
            } else if let fnName = OrganismRegex.firstGroup(fnRegex, in: line), !skipKeywords.contains(fnName) {
                out.append(OrganismExtractedFunction(
                    name: fnName, enclosingType: containerName(typeStack.map(\.name)), startLine: idx + 1,
                    endLine: findBraceBlockEndLine(lines: rawLines, startIndex: idx)
                ))
            }
            braceDepth = max(0, braceDepth + opens - closes)
            while let top = typeStack.last, top.openDepth > braceDepth { typeStack.removeLast() }
        }
        return out
    }

    private static func isBlankOrBraceComment(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*")
    }

    /// Brace depth of one block, followed line by line from its declaration.
    private struct BraceBlock {
        private var depth = 0
        private(set) var sawOpen = false

        /// Whether this line closes the block.
        mutating func closes(in line: String) -> Bool {
            for ch in line {
                if ch == "{" {
                    depth += 1
                    sawOpen = true
                } else if ch == "}" {
                    depth -= 1
                    if sawOpen && depth <= 0 { return true }
                }
            }
            return false
        }
    }

    private static func findBraceBlockEndLine(lines: [String], startIndex: Int) -> Int {
        var block = BraceBlock()
        for i in startIndex..<lines.count {
            if block.closes(in: lines[i]) { return i + 1 }
            if !block.sawOpen && i - startIndex > 5 { break }
        }
        return startIndex + 1
    }

    private static func findIndentEndLine(lines: [String], startIndex: Int, startIndent: Int, endKeyword: String) -> Int {
        for i in (startIndex + 1)..<lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if leadingSpaces(of: lines[i]) <= startIndent && (trimmed == endKeyword || trimmed.hasPrefix(endKeyword + " ")) {
                return i + 1
            }
        }
        return startIndex + 1
    }

    private static func leadingSpaces(of line: String) -> Int {
        var count = 0
        for ch in line {
            if ch == " " { count += 1 } else if ch == "\t" { count += 4 } else { break }
        }
        return count
    }
}
