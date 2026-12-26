import Foundation

/// What a type says it inherits or implements, read from its own declaration (or extension) header.
enum SourceSupertypes {
    private static let extensionHeader = OrganismRegex.compile(
        #"^\s*(?:(?:@\w+|public|private|fileprivate|internal|package)\s+)*extension\s+([\w.]+)\s*:\s*([^{]+)"#)
    private static let traitHeader = OrganismRegex.compile(#"^\s*(?:unsafe\s+)?impl(?:<[^>]*>)?\s+([\w:]+)(?:<[^>]*>)?\s+for\s+(\w+)"#)
    private static let ignored: Set<String> = [
        "public", "private", "protected", "virtual", "internal", "where", "final", "sealed", "extends", "implements",
    ]

    /// Qualified type name -> the names it declares as its supertypes.
    static func read(lines: [String], symbols: [StaticSymbol], language: StaticCodeLanguage) -> [String: [String]] {
        var found: [String: Set<String>] = [:]
        for symbol in symbols where symbol.kind == .type {
            let last = min(lines.count, max(symbol.signatureEndLine, symbol.startLine))
            guard symbol.startLine >= 1, symbol.startLine <= last else { continue }
            let header = lines[(symbol.startLine - 1)..<last].joined(separator: " ")
            found[symbol.qualifiedName, default: []].formUnion(names(in: header, language: language))
        }
        for line in lines {
            if language == .swift, line.contains("extension"), let match = groups(extensionHeader, line) {
                found[match.0, default: []].formUnion(list(match.1))
            } else if language == .rust, line.contains("impl"), let match = groups(traitHeader, line) {
                let trait = match.0.components(separatedBy: "::").last ?? match.0
                found[match.1, default: []].insert(trait)
            }
        }
        return found.filter { !$0.value.isEmpty }.mapValues { $0.sorted() }
    }

    private static func names(in header: String, language: StaticCodeLanguage) -> [String] {
        switch language {
        case .python:
            guard let open = header.firstIndex(of: "("), let close = header.lastIndex(of: ")"), open < close else { return [] }
            return list(String(header[header.index(after: open)..<close]))
        case .go, .rust:
            return []
        default:
            var text = withoutGroups(String(header.prefix { $0 != "{" }))
            text = text.replacingOccurrences(of: "::", with: ".")
            if let range = text.range(of: #"\b(extends|implements)\b"#, options: .regularExpression) {
                return list(String(text[range.upperBound...]).replacingOccurrences(of: " implements ", with: ","))
            }
            guard language != .javascript, language != .typescript, let colon = text.firstIndex(of: ":") else { return [] }
            return list(String(text[text.index(after: colon)...]))
        }
    }

    /// Drops generic arguments and constructor arguments, which may hold commas and colons of their own.
    private static func withoutGroups(_ text: String) -> String {
        var depth = 0
        var result = ""
        for character in text {
            if character == "<" || character == "(" { depth += 1 } else if character == ">" || character == ")" {
                depth = max(0, depth - 1)
            } else if depth == 0 { result.append(character) }
        }
        return result
    }

    private static func list(_ text: String) -> [String] {
        text.split(separator: ",").compactMap { part in
            let words = part.split { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == "." || $0 == "=") }
                .map(String.init).filter { !ignored.contains($0) }
            // `metaclass=Meta` in Python is an option, not a base.
            guard let first = words.first, !first.contains("=") else { return nil }
            return first.split(separator: ".").last.map(String.init)
        }
    }

    private static func groups(_ regex: NSRegularExpression?, _ line: String) -> (String, String)? {
        guard let match = regex?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let first = Range(match.range(at: 1), in: line), let second = Range(match.range(at: 2), in: line) else { return nil }
        return (String(line[first]), String(line[second]))
    }
}
