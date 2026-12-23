import Foundation

/// Finds the file or function of a snapshot that a traced path or symbol name refers to.
enum OrganismSymbolMatcher {
    static func matchUniqueFile(rawPath: String, in files: [OrganismFile]) -> OrganismFile? {
        let slashNormalized = rawPath.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\", with: "/")
        guard !slashNormalized.isEmpty else { return nil }
        let relNormalized = OrganismModelBuilder.normalizeRelativePath(slashNormalized)
        if let exact = files.first(where: { $0.filePath == relNormalized }) { return exact }

        let anchored = slashNormalized.hasPrefix("/") ? slashNormalized : "/" + slashNormalized
        let prefixed = files.filter { anchored.hasSuffix("/" + $0.filePath) }
        if !prefixed.isEmpty {
            let maxLen = prefixed.map { $0.filePath.count }.max() ?? 0
            let longest = prefixed.filter { $0.filePath.count == maxLen }
            return longest.count == 1 ? longest[0] : nil
        }

        if !slashNormalized.hasPrefix("/"), !relNormalized.isEmpty {
            let suffixMatches = files.filter { $0.filePath.hasSuffix("/" + relNormalized) }
            if suffixMatches.count == 1 { return suffixMatches[0] }
        }
        return nil
    }

    static func matchUniqueFunction(
        rawName: String,
        namespace: String?,
        lineNumber: Int?,
        in functions: [OrganismFunction],
        allowModulePrefixFallback: Bool
    ) -> OrganismFunction? {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let hit = pickUnique(functions.filter { $0.qualifiedName == trimmed }, line: lineNumber) { return hit }

        let parsed = parseCodeFunctionIdentifier(trimmed, namespace: namespace)
        if let enclosing = parsed.enclosingType,
           let hit = memberFunction(
            named: parsed.name, of: enclosing, in: functions,
            line: lineNumber, allowModulePrefixFallback: allowModulePrefixFallback
           ) {
            return hit
        }
        guard parsed.enclosingType == nil || allowModulePrefixFallback else { return nil }
        return pickUnique(functions.filter { $0.name == parsed.name || $0.name == trimmed }, line: lineNumber)
    }

    /// The function a `Type.name` form refers to: a method of that type, else a free function of that package.
    private static func memberFunction(
        named name: String,
        of enclosing: String,
        in functions: [OrganismFunction],
        line: Int?,
        allowModulePrefixFallback: Bool
    ) -> OrganismFunction? {
        let typed = functions.filter { $0.enclosingType == enclosing && $0.name == name }
        if let hit = pickUnique(typed, line: line) { return hit }
        // A free function may be written with its package or module as the prefix.
        let pkgMatches = functions.filter { fn in
            fn.enclosingType == nil && fn.name == name
                && (allowModulePrefixFallback || fn.modulePath.split(separator: "/").last == Substring(enclosing))
        }
        return pickUnique(pkgMatches, line: line)
    }

    /// The single match, or the single innermost one around `line` when there are several.
    private static func pickUnique(_ matches: [OrganismFunction], line: Int?) -> OrganismFunction? {
        if matches.count == 1 { return matches[0] }
        if matches.count > 1, let line {
            let narrowed = innermostFunctionsContaining(line: line, in: matches)
            if narrowed.count == 1 { return narrowed[0] }
        }
        return nil
    }

    static func parseCodeFunctionIdentifier(_ raw: String, namespace: String?) -> (enclosingType: String?, name: String) {
        let working = bareSymbol(raw)
        if let method = receiverMethod(working) { return method }

        let parts = working.split(separator: ".").map(String.init).filter { !$0.isEmpty }
        if parts.count >= 2 {
            let typeName = cleanTypeToken(parts[parts.count - 2])
            return (typeName.isEmpty ? nil : typeName, parts.last ?? working)
        }
        let fnName = parts.first ?? working
        return (namespaceType(namespace), fnName)
    }

    /// The symbol without its argument list and path, with `::` written as `.`.
    private static func bareSymbol(_ raw: String) -> String {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if working.hasSuffix(")"), let openIdx = working.lastIndex(of: "(") {
            let lastSep = working.lastIndex(where: { $0 == "." || $0 == ":" || $0 == "/" })
            if lastSep.map({ openIdx > $0 }) ?? true { working = String(working[..<openIdx]) }
        }
        if let slashIdx = working.lastIndex(of: "/") { working = String(working[working.index(after: slashIdx)...]) }
        working = working.replacingOccurrences(of: "::", with: ".")
        return working
    }

    /// Reads the Go form `(*Type).method`.
    private static func receiverMethod(_ working: String) -> (enclosingType: String?, name: String)? {
        guard let closeParenDot = working.range(of: ")."),
              let openParen = working[..<closeParenDot.lowerBound].lastIndex(of: "(") else { return nil }
        let receiver = cleanTypeToken(String(working[working.index(after: openParen)..<closeParenDot.lowerBound]))
        let method = String(working[closeParenDot.upperBound...])
        guard !method.isEmpty else { return nil }
        return (receiver.isEmpty ? nil : receiver, method)
    }

    private static func namespaceType(_ namespace: String?) -> String? {
        guard let ns = namespace.flatMap(OrganismTraceJSON.nonEmpty) else { return nil }
        let nsParts = ns.replacingOccurrences(of: "::", with: ".").split(separator: ".").map(String.init)
        guard let lastNS = nsParts.last, !lastNS.isEmpty else { return nil }
        return cleanTypeToken(lastNS)
    }

    private static func cleanTypeToken(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t*()&"))
        if let bracketIdx = s.firstIndex(of: "[") { s = String(s[..<bracketIdx]) }
        if let angleIdx = s.firstIndex(of: "<") { s = String(s[..<angleIdx]) }
        return s.trimmingCharacters(in: CharacterSet(charactersIn: " \t*"))
    }

    static func innermostFunctionsContaining(line: Int, in functions: [OrganismFunction]) -> [OrganismFunction] {
        let containing = functions.filter { fn in
            fn.sourceLocation.line <= line && line <= (fn.sourceLocation.endLine ?? fn.sourceLocation.line)
        }
        guard containing.count > 1 else { return containing }
        let minSpan = containing.map { ($0.sourceLocation.endLine ?? $0.sourceLocation.line) - $0.sourceLocation.line }.min() ?? 0
        return containing.filter { (($0.sourceLocation.endLine ?? $0.sourceLocation.line) - $0.sourceLocation.line) == minSpan }
    }
}
