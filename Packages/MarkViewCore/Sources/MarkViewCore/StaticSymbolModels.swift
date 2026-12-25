import Foundation

// MARK: - Language Detection

/// Source code language classification used by `StaticDependencyTracer`.
public enum StaticCodeLanguage: String, Equatable, Hashable, Sendable {
    case swift
    case javascript
    case typescript
    case python
    case go
    case rust
    case cFamily
    case other

    /// Infer the programming language from a project-relative file path.
    public static func detect(path: String) -> StaticCodeLanguage {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        switch ext {
        case "swift":
            return .swift
        case "js", "mjs", "cjs", "jsx":
            return .javascript
        case "ts", "tsx", "mts", "cts":
            return .typescript
        case "py", "pyi":
            return .python
        case "go":
            return .go
        case "rs":
            return .rust
        case "java", "kt", "kts", "cs", "c", "cc", "cpp", "cxx", "h", "hh", "hpp", "hxx", "m", "mm":
            return .cFamily
        default:
            return .other
        }
    }

    /// True for languages where cross-file unqualified calls require explicit file imports (JS/TS, Python).
    public var isFileImportScoped: Bool {
        switch self {
        case .javascript, .typescript, .python:
            return true
        case .swift, .go, .rust, .cFamily, .other:
            return false
        }
    }

    var supportsNestedBlockComments: Bool {
        self == .swift || self == .rust
    }

    var usesHashLineComments: Bool {
        self == .python
    }

    var usesIndentationBlocks: Bool {
        self == .python
    }
}

// MARK: - Static Symbol & Edge Candidate Models

/// A statically extracted symbol declaration with exact 1-based line bounds.
public struct StaticSymbol: Codable, Equatable, Hashable, Sendable {
    /// What sort of declaration the symbol is.
    public enum Kind: String, Codable, Equatable, Hashable, Sendable {
        case function
        case method
        case type
        case property
    }

    public let id: String
    public let name: String
    public let qualifiedName: String
    public let container: String?
    public let kind: Kind
    public let path: String
    public let startLine: Int
    public let endLine: Int
    public let signatureEndLine: Int
    let bodyStartColumn: Int
    let isDefaultExport: Bool

    /// A symbol at `lines` of `path`; its id and qualified name follow from the declaration.
    public init(declaration: StaticSymbolDeclaration, path: String, lines: StaticSymbolLines) {
        let container = declaration.container
        let qualified = container.map { "\($0).\(declaration.name)" } ?? declaration.name
        let startLine = lines.start
        let endLine = max(startLine, lines.end)
        self.id = "\(path):\(startLine):\(qualified)"
        self.name = declaration.name
        self.qualifiedName = qualified
        self.container = container
        self.kind = declaration.kind
        self.path = path
        self.startLine = startLine
        self.endLine = endLine
        self.signatureEndLine = max(startLine, min(lines.signatureEnd ?? startLine, endLine))
        self.bodyStartColumn = max(0, lines.bodyStartColumn)
        self.isDefaultExport = declaration.isDefaultExport
    }
}

/// What a declaration says about a symbol, apart from where it stands.
public struct StaticSymbolDeclaration: Equatable, Hashable, Sendable {
    let name: String
    let container: String?
    let kind: StaticSymbol.Kind
    let isDefaultExport: Bool

    /// A declaration of `name` inside `container` (nil at the top level).
    public init(name: String, container: String?, kind: StaticSymbol.Kind) {
        self.init(name: name, container: container, kind: kind, isDefaultExport: false)
    }

    init(name: String, container: String?, kind: StaticSymbol.Kind, isDefaultExport: Bool) {
        self.name = name
        self.container = container
        self.kind = kind
        self.isDefaultExport = isDefaultExport
    }
}

/// The 1-based lines a declaration covers.
public struct StaticSymbolLines: Equatable, Hashable, Sendable {
    let start: Int
    let end: Int
    let signatureEnd: Int?
    let bodyStartColumn: Int

    /// Lines `start` through `end`; without `signatureEnd` the signature is the first line.
    public init(start: Int, end: Int, signatureEnd: Int? = nil) {
        self.init(start: start, end: end, signatureEnd: signatureEnd, bodyStartColumn: 0)
    }

    init(start: Int, end: Int, signatureEnd: Int?, bodyStartColumn: Int) {
        self.start = start
        self.end = end
        self.signatureEnd = signatureEnd
        self.bodyStartColumn = bodyStartColumn
    }
}

/// A syntactic call or reference candidate extracted from a specific source line.
public struct StaticEdgeCandidate: Equatable, Hashable, Sendable {
    public let line: Int
    public let receiver: String?
    public let receiverChain: [String]
    public let isMemberAccess: Bool
    public let targetName: String
    public let kind: StaticChainLink.LinkKind
    public let expression: String

    /// A use of `targetName` on `line`, reached through `access`.
    public init(line: Int, access: StaticMemberAccess = .bare, targetName: String, kind: StaticChainLink.LinkKind,
                expression: String) {
        self.line = line
        self.receiver = access.receiver
        self.receiverChain = access.receiverChain
        self.isMemberAccess = access.isMemberAccess
        self.targetName = targetName
        self.kind = kind
        self.expression = expression
    }
}

/// How a candidate's target name is reached: on its own, or as a member of something.
public struct StaticMemberAccess: Equatable, Hashable, Sendable {
    let receiver: String?
    let receiverChain: [String]
    let isMemberAccess: Bool

    /// A name used on its own.
    public static let bare = StaticMemberAccess(receiver: nil, receiverChain: [], isMemberAccess: false)
    /// A member of an unnamed value, such as `getEngine().run()`.
    public static let chained = StaticMemberAccess(receiver: nil, receiverChain: [], isMemberAccess: true)

    /// A member of the last name of `chain`.
    public static func member(of chain: [String]) -> StaticMemberAccess {
        StaticMemberAccess(receiver: chain.last, receiverChain: chain, isMemberAccess: true)
    }
}

// MARK: - Parsed File Imports (Used strictly for scoping/resolution, never file-level edges)

struct ImportedSymbolBinding: Equatable, Hashable, Sendable {
    let targetPath: String
    let originalName: String?
    let isDefault: Bool
}

struct FileImports: Equatable, Sendable {
    /// Local identifier -> imported symbol binding (e.g., `import { a as b } from './x'`).
    let namedBindings: [String: ImportedSymbolBinding]
    /// Local module/namespace alias -> resolved target file path (e.g., `import * as ns from './x'`).
    let namespaceBindings: [String: String]
    /// 1-based line numbers belonging to import/require statements (skipped during call/reference extraction).
    let importLines: Set<Int>

    static let empty = FileImports(namedBindings: [:], namespaceBindings: [:], importLines: [])
}
