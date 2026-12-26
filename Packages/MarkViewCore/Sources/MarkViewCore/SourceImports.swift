import Foundation

/// One import statement of a source file, and what it leads to.
public struct SourceImport: Codable, Equatable, Sendable {
    /// What an import statement leads to.
    public enum Target: Codable, Equatable, Sendable {
        case file(String)
        /// A package of the project that is a whole folder (Go): the file that stands for it.
        case folder(String)
        /// A Swift module of the project: the file that stands for it. The types a file names say which files it really uses.
        case module(String)
        /// Something outside the project, under the name a manifest declares it by.
        case package(String)
    }

    public let line: Int
    /// The module as the statement writes it: `@/lib/money`, `api.models`.
    public let name: String
    public let target: Target
    public let binding: String?
    /// The names a script statement brings in, local name to what it is in the target file: the exported name,
    /// `""` for the default export, `"*"` for the whole module. Only for statements that lead to a file.
    public var names: [String: String]?

    init(line: Int, name: String, target: Target, binding: String? = nil) {
        self.line = line
        self.name = name
        self.target = target
        self.binding = binding
    }

    /// The file of the project the statement leads to, or nil for something outside it.
    public var file: String? {
        switch target {
        case .file(let path), .folder(let path), .module(let path): return path
        case .package: return nil
        }
    }
}

/// Reads the import statements of one file in the way its language writes them.
public enum SourceImports {
    /// Languages whose import statements are read.
    public static let languages: Set<String> = [
        "javascript", "typescript", "html", "python", "go", "rust",
        "c", "cpp", "objectivec", "objectivecpp", "ruby", "swift",
    ]

    /// The imports of `text`, the content of `path` or a part of it. A relative import that leads nowhere is left out.
    public static func read(path: String, text: String, index: SourceImportIndex) -> [SourceImport] {
        let language = OrganismModelBuilder.detectLanguage(for: path)
        guard languages.contains(language) else { return [] }
        let lines = commentStrippedLines(text, language: language)
        switch language {
        case "javascript", "typescript", "html":
            return ScriptImports.javaScript(lines: lines, path: path, isHTML: language == "html", index: index)
        case "python": return ScriptImports.python(lines: lines, path: path, index: index)
        case "go": return NativeImports.go(lines: lines, index: index)
        case "rust": return NativeImports.rust(lines: lines, path: path, index: index)
        case "ruby": return NativeImports.ruby(lines: lines, path: path, index: index)
        case "swift": return NativeImports.swift(lines: lines, path: path, index: index)
        default: return NativeImports.cIncludes(lines: lines, path: path, index: index)
        }
    }

    private static func commentStrippedLines(_ text: String, language: String) -> [String] {
        switch language {
        case "html": return stripHTMLComments(text)
        case "ruby", "python": return StaticDependencyTracer.stripCommentsOnly(text, language: .python)
        default: return StaticDependencyTracer.stripCommentsOnly(text, language: OrganismModelBuilder.staticCodeLanguage(for: language))
        }
    }

    private static func stripHTMLComments(_ text: String) -> [String] {
        let chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        var out = ""
        out.reserveCapacity(chars.count)
        var i = 0, inComment = false
        while i < chars.count {
            if !inComment, i + 3 < chars.count, chars[i] == "<", chars[i + 1] == "!", chars[i + 2] == "-", chars[i + 3] == "-" {
                inComment = true; out.append("    "); i += 4; continue
            }
            if inComment {
                if i + 2 < chars.count, chars[i] == "-", chars[i + 1] == "-", chars[i + 2] == ">" {
                    inComment = false; out.append("   "); i += 3
                } else {
                    out.append(chars[i] == "\n" ? "\n" : " "); i += 1
                }
                continue
            }
            out.append(chars[i]); i += 1
        }
        return out.components(separatedBy: "\n")
    }
}
