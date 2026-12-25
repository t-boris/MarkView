import Foundation

/// The types one source file declares and names, read from its text without comments and strings.
struct SourceTypeNames: Codable, Sendable {
    /// A type the file declares for others to use.
    struct Declaration: Codable, Equatable {
        let name: String
        /// The type it is declared in, or nil at the top level.
        let parent: String?
    }

    /// A type the file names.
    struct Use: Codable {
        let name: String
        /// What stands before the dot: `Codec` in `Codec.Decoder`; empty for a member of something that has no name.
        let qualifier: String?
        let line: Int
    }

    private(set) var declarations: [Declaration] = []
    private(set) var uses: [Use] = []
    /// The types whose bodies are in this file, declared or extended here: inside them their nested types need no qualifier.
    private(set) var opened: Set<String> = []
    /// Names that mean something of the file itself: private, local and nested types, generic parameters.
    private(set) var own: Set<String> = []

    /// Languages whose files are tied by the types they name.
    static let languages: Set<String> = ["swift", "java", "kotlin", "scala", "csharp", "dart", "objectivec", "objectivecpp"]

    init(lines: [String], language: String) {
        var scanner = Scanner(language: language)
        for (index, line) in lines.enumerated() { scanner.read(line, number: index + 1) }
        self = scanner.names
    }

    private init() {}

    private struct Scanner {
        private enum Scope { case type(String), transparent, body }
        private enum Expected { case declaration(isPrivate: Bool, opensScope: Bool), extended }

        var names = SourceTypeNames()
        private let language: String
        private let declaring: Set<String>
        private var scopes: [Scope] = []
        /// The scope the next `{` opens.
        private var pending: Scope?
        private var expected: Expected?
        private var isPrivate = false
        /// The word before a dot, while one was just read.
        private var word: String?
        private var isAfterDot = false
        /// Set after a declared name, while `<` would open its generic parameters.
        private var mayOpenGenerics = false
        private var genericDepth = 0
        private var expectsGenericName = false

        init(language: String) {
            self.language = language
            let common: Set<String> = ["class", "enum"]
            switch language {
            case "swift": declaring = common.union(["struct", "protocol", "actor", "typealias", "associatedtype"])
            case "java": declaring = common.union(["interface", "record"])
            case "kotlin": declaring = common.union(["interface", "object", "typealias"])
            case "scala": declaring = common.union(["trait", "object"])
            case "csharp": declaring = common.union(["interface", "struct", "record"])
            case "dart": declaring = common.union(["mixin", "typedef"])
            default: declaring = common.union(["interface", "implementation", "protocol", "struct"])
            }
        }

        mutating func read(_ line: String, number: Int) {
            isPrivate = false
            let bytes = Array(line.utf8)
            var i = 0
            while i < bytes.count {
                let byte = bytes[i]
                if StaticLexer.isIdentContinue(byte), !(byte >= 0x30 && byte <= 0x39) {
                    let start = i
                    while i < bytes.count, StaticLexer.isIdentContinue(bytes[i]) { i += 1 }
                    let rest = bytes[i...].first { $0 != 0x20 }
                    take(String(decoding: bytes[start..<i], as: UTF8.self), next: rest, line: number)
                    continue
                }
                if byte >= 0x30 && byte <= 0x39 {
                    while i < bytes.count, StaticLexer.isIdentContinue(bytes[i]) { i += 1 }
                    word = nil
                    isAfterDot = false
                    continue
                }
                if byte != 0x20 && byte != 0x09 { symbol(byte) }
                i += 1
            }
        }

        private mutating func symbol(_ byte: UInt8) {
            isAfterDot = byte == UInt8(ascii: ".")
            if !isAfterDot {
                word = nil
                // `object : Listener {` and `protocol P: class {` name nothing.
                expected = nil
            }
            readGenerics(byte)
            switch byte {
            case UInt8(ascii: "{"):
                scopes.append(pending ?? .body)
                pending = nil
            case UInt8(ascii: "}"):
                _ = scopes.popLast()
                pending = nil
            case UInt8(ascii: ";"):
                pending = nil
            default: break
            }
        }

        private mutating func readGenerics(_ byte: UInt8) {
            switch byte {
            case UInt8(ascii: "<") where mayOpenGenerics || genericDepth > 0:
                genericDepth += 1
                expectsGenericName = genericDepth == 1
            case UInt8(ascii: ">") where genericDepth > 0: genericDepth -= 1
            case UInt8(ascii: ",") where genericDepth == 1: expectsGenericName = true
            default: break
            }
            mayOpenGenerics = false
        }

        private mutating func take(_ text: String, next: UInt8?, line: Int) {
            defer { word = text; isAfterDot = false }
            let isTypeName = text.utf8.first.map { $0 >= 0x41 && $0 <= 0x5A } ?? false
            if expectsGenericName {
                expectsGenericName = false
                if isTypeName { names.own.insert(text); return }
            }
            guard isTypeName else { return keyword(text) }
            if case .extended = expected, isAfterDot {
                pending = .type(text)
                names.opened.insert(text)
                if next != UInt8(ascii: ".") { expected = nil }
                names.uses.append(Use(name: text, qualifier: word ?? "", line: line))
                return
            }
            guard let expected, !isAfterDot else {
                names.uses.append(Use(name: text, qualifier: isAfterDot ? word ?? "" : nil, line: line))
                return
            }
            named(text, expected: expected, next: next, line: line)
        }

        /// The name an expected declaration, extension or namespace was waiting for.
        private mutating func named(_ text: String, expected: Expected, next: UInt8?, line: Int) {
            // The name of an extension goes on after a dot: `extension Outer.Inner`.
            if case .extended = expected {} else { self.expected = nil }
            switch expected {
            case .extended:
                names.uses.append(Use(name: text, qualifier: nil, line: line))
                pending = .type(text)
                names.opened.insert(text)
                if next != UInt8(ascii: ".") { self.expected = nil }
            case .declaration(let isPrivate, let opensScope):
                let isObjectiveC = language.hasPrefix("objective")
                // `@protocol Name;` only announces a type, and `@interface Name (Category)` extends one.
                if isObjectiveC, next == UInt8(ascii: ";") || next == UInt8(ascii: ",") || next == UInt8(ascii: "(") { return }
                declare(text, isPrivate: isPrivate)
                if opensScope { pending = .type(text) }
                mayOpenGenerics = true
            }
        }

        private mutating func declare(_ name: String, isPrivate: Bool) {
            var parent: String?
            var isLocal = false
            for scope in scopes.reversed() {
                switch scope {
                case .transparent: continue
                case .type(let name): parent = name
                case .body: isLocal = true
                }
                break
            }
            names.opened.insert(name)
            if isPrivate || isLocal || parent != nil { names.own.insert(name) }
            if !isPrivate, !isLocal { names.declarations.append(Declaration(name: name, parent: parent)) }
        }

        private mutating func keyword(_ text: String) {
            guard !isAfterDot else { return }
            switch text {
            case "private", "fileprivate": isPrivate = true
            case "extension": expected = .extended
            case "namespace", "package": pending = .transparent
            case "companion": pending = .transparent
            case "func", "fun", "def", "init", "var", "let", "val":
                expected = nil
                pending = nil
                mayOpenGenerics = text == "init"
            default:
                if declaring.contains(text) {
                    // An Objective-C class is declared by its interface; the implementation repeats it.
                    if text == "implementation" { expected = .extended; return }
                    if text == "associatedtype" { expected = .declaration(isPrivate: true, opensScope: false); return }
                    expected = .declaration(isPrivate: isPrivate, opensScope: text != "typealias" && text != "typedef")
                } else if expected != nil {
                    expected = nil
                } else if word == "func" || word == "fun" {
                    mayOpenGenerics = true
                }
            }
        }
    }
}
