import Foundation

/// The tokens of a GraphQL document.
extension StudioGraphQLParser {
    static func tokens(_ text: String) throws -> [Token] {
        guard text.utf8.count <= maxLength else { throw Failure(message: "The document is longer than \(maxLength) bytes") }
        var lexer = Lexer(scalars: Array(text.unicodeScalars))
        while lexer.index < lexer.scalars.count {
            try lexer.step()
            if lexer.tokens.count > maxTokens { throw Failure(message: "The document has more than \(maxTokens) tokens") }
        }
        return lexer.tokens
    }

    private struct Lexer {
        let scalars: [Unicode.Scalar]
        var index = 0
        var tokens: [Token] = []

        private func at(_ offset: Int) -> Unicode.Scalar? { index + offset < scalars.count ? scalars[index + offset] : nil }

        /// Skips what separates tokens, or reads the token that starts here.
        mutating func step() throws {
            let scalar = scalars[index]
            switch scalar {
            case " ", "\t", "\n", "\r", ",", "\u{FEFF}":
                index += 1
            case "#":
                skipComment()
            case "!", "$", "&", "(", ")", ":", "=", "@", "[", "]", "{", "|", "}":
                tokens.append(.punctuator(Character(scalar)))
                index += 1
            case ".":
                try spread()
            case "\"":
                let isBlock = at(1) == "\"" && at(2) == "\""
                let text = try isBlock ? blockStringValue() : stringValue()
                tokens.append(.string(text))
            case "-", "0"..."9":
                try number()
            case "_", "A"..."Z", "a"..."z":
                name()
            default:
                throw Failure(message: "Syntax Error: unexpected character \"\(Character(scalar))\"")
            }
        }

        private mutating func skipComment() {
            while index < scalars.count, scalars[index] != "\n", scalars[index] != "\r" { index += 1 }
        }

        private mutating func spread() throws {
            guard at(1) == ".", at(2) == "." else { throw Failure(message: "Syntax Error: unexpected \".\"") }
            tokens.append(.spread)
            index += 3
        }

        /// The value of a `"""` string, from its opening quotes.
        private mutating func blockStringValue() throws -> String {
            index += 3
            var raw = ""
            while true {
                guard index < scalars.count else { throw Failure(message: "Syntax Error: an unterminated block string") }
                if scalars[index] == "\"", at(1) == "\"", at(2) == "\"" { index += 3; break }
                if scalars[index] == "\\", at(1) == "\"", at(2) == "\"", at(3) == "\"" {
                    raw += "\"\"\""
                    index += 4
                    continue
                }
                raw.unicodeScalars.append(scalars[index])
                index += 1
            }
            return StudioGraphQLParser.blockString(raw)
        }

        /// The value of a `"` string, from its opening quote.
        private mutating func stringValue() throws -> String {
            index += 1
            var value = ""
            while true {
                guard index < scalars.count, scalars[index] != "\n", scalars[index] != "\r" else {
                    throw Failure(message: "Syntax Error: an unterminated string")
                }
                let character = scalars[index]
                index += 1
                if character == "\"" { return value }
                if character == "\\" { try appendEscape(to: &value) } else { value.unicodeScalars.append(character) }
            }
        }

        /// What follows a backslash in a string.
        private mutating func appendEscape(to value: inout String) throws {
            guard index < scalars.count else { throw Failure(message: "Syntax Error: an unterminated string") }
            let escaped = scalars[index]
            index += 1
            switch escaped {
            case "\"", "\\", "/": value.unicodeScalars.append(escaped)
            case "b": value += "\u{8}"
            case "f": value += "\u{C}"
            case "n": value += "\n"
            case "r": value += "\r"
            case "t": value += "\t"
            case "u": value.unicodeScalars.append(try unicodeEscape())
            default: throw Failure(message: "Syntax Error: a bad escape \\\(escaped)")
            }
        }

        /// The four hexadecimal digits after `\u`.
        private mutating func unicodeEscape() throws -> Unicode.Scalar {
            guard index + 4 <= scalars.count,
                  let code = UInt32(String(String.UnicodeScalarView(scalars[index..<index + 4])), radix: 16) else {
                throw Failure(message: "Syntax Error: a bad unicode escape")
            }
            index += 4
            return Unicode.Scalar(code) ?? "\u{FFFD}"
        }

        private mutating func number() throws {
            var number = ""
            while index < scalars.count, "0123456789-+.eE".unicodeScalars.contains(scalars[index]) {
                number.unicodeScalars.append(scalars[index])
                index += 1
            }
            guard let value = Double(number) else { throw Failure(message: "Syntax Error: a bad number \(number)") }
            tokens.append(.number(value))
        }

        private mutating func name() {
            var name = ""
            while index < scalars.count, Self.isNameScalar(scalars[index]) {
                name.unicodeScalars.append(scalars[index])
                index += 1
            }
            tokens.append(.name(name))
        }

        private static func isNameScalar(_ scalar: Unicode.Scalar) -> Bool {
            scalar == "_" || ("A"..."Z").contains(scalar) || ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar)
        }
    }

    /// A block string's value: common indentation removed, blank first and last lines dropped.
    private static func blockString(_ raw: String) -> String {
        var lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let indents = lines.dropFirst().compactMap { line -> Int? in
            let indent = line.prefix { $0 == " " || $0 == "\t" }.count
            return indent < line.count ? indent : nil
        }
        if let common = indents.min(), common > 0 {
            lines = [lines[0]] + lines.dropFirst().map { String($0.dropFirst(min(common, $0.count))) }
        }
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        return lines.joined(separator: "\n")
    }
}
