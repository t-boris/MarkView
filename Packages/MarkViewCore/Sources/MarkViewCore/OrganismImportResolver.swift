import Foundation

/// An import that names a file of the source set, and the line it is on.
struct OrganismImportHit {
    let targetPath: String
    let line: Int
}

/// The lookups import statements are resolved against.
struct OrganismImportIndex {
    typealias GoModule = (module: String, dir: String)

    let fileSet: Set<String>
    private(set) var byBasename: [String: [String]] = [:]
    private(set) var filesByDir: [String: [String]] = [:]
    private(set) var swiftModuleDirs: [String: [String]] = [:]
    let goModules: [GoModule]

    init(sources: OrganismSources) {
        fileSet = sources.fileSet
        for path in sources.sortedPaths {
            byBasename[(path as NSString).lastPathComponent, default: []].append(path)
            let dir = (path as NSString).deletingLastPathComponent
            filesByDir[dir, default: []].append(path)
            if sources.languages[path] == "swift", !dir.isEmpty {
                swiftModuleDirs[(dir as NSString).lastPathComponent, default: []].append(path)
            }
        }
        goModules = sources.sortedPaths
            .filter { ($0 as NSString).lastPathComponent == "go.mod" }
            .compactMap { path in
                guard let text = sources.texts[path], let name = Self.goModuleName(inGoMod: text) else { return nil }
                return (name, (path as NSString).deletingLastPathComponent)
            }
    }

    private static func goModuleName(inGoMod text: String) -> String? {
        let lines = text.split(separator: "\n").lazy.map { $0.trimmingCharacters(in: .whitespaces) }
        guard let declaration = lines.first(where: { $0.hasPrefix("module ") }) else { return nil }
        let name = declaration.dropFirst("module ".count).trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))
        return name.isEmpty ? nil : name
    }

    func firstExisting(_ candidates: [String]) -> String? {
        candidates.lazy.map(OrganismModelBuilder.normalizeRelativePath).first { fileSet.contains($0) }
    }
}

/// Reads the import statements of one file in the way its language writes them.
enum OrganismImportResolver {
    static func imports(path: String, language: String, text: String, index: OrganismImportIndex) -> [OrganismImportHit] {
        let dir = (path as NSString).deletingLastPathComponent
        let lines = commentStrippedLines(text, language: language)
        switch language {
        case "javascript", "typescript", "html":
            return OrganismScriptImports.javaScript(lines: lines, dir: dir, isHTML: language == "html", index: index)
        case "python": return OrganismScriptImports.python(lines: lines, dir: dir, index: index)
        case "go": return OrganismNativeImports.go(lines: lines, index: index)
        case "rust": return OrganismNativeImports.rust(lines: lines, path: path, index: index)
        case "c", "cpp", "objectivec", "objectivecpp": return OrganismNativeImports.cIncludes(lines: lines, dir: dir, index: index)
        case "ruby": return OrganismNativeImports.ruby(lines: lines, dir: dir, index: index)
        case "swift": return OrganismNativeImports.swift(lines: lines, sourceDir: dir, index: index)
        default: return []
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
