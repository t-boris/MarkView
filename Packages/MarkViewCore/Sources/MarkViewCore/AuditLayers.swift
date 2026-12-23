import Foundation

// MARK: - The rules file

/// One layer of a project (Project Audit, REQ-004): a name, the folders that belong to it, and whether it is pure.
public struct AuditLayer: Codable, Equatable, Sendable {
    public var name: String
    /// Folder patterns relative to the project: `App/UI/**`, `src/*/model/**`, or a plain folder (`App/UI`).
    public var paths: [String]
    /// A pure layer must not use UI, storage, network or process frameworks.
    public var pure: Bool?

    public init(name: String, paths: [String], pure: Bool? = nil) {
        self.name = name
        self.paths = paths
        self.pure = pure
    }
}

/// The layers of a project, inner first: a layer must not depend on a layer below it in the list.
public struct AuditRules: Codable, Equatable, Sendable {
    /// The one rules file, in the project folder, so that it is read, edited and committed with the project.
    public static let fileName = "audit-rules.json"

    public var layers: [AuditLayer]

    public init(layers: [AuditLayer]) {
        self.layers = layers
    }

    public struct Problem: Error, Equatable, Sendable {
        public let message: String
    }

    /// Reads the file's content. A file that is not the expected JSON, or declares nothing to check, is a problem with
    /// its reason, never an empty rule set.
    public static func parse(_ data: Data) -> Result<AuditRules, Problem> {
        let rules: AuditRules
        do {
            rules = try JSONDecoder().decode(AuditRules.self, from: data)
        } catch let DecodingError.keyNotFound(key, context) {
            let place = (context.codingPath.map(\.stringValue) + [key.stringValue]).joined(separator: ".")
            return .failure(Problem(message: "\(fileName) has no \"\(place)\"."))
        } catch let DecodingError.typeMismatch(_, context), let DecodingError.valueNotFound(_, context) {
            return .failure(Problem(message: "\(fileName): \"\(context.codingPath.map(\.stringValue).joined(separator: "."))\" has the wrong type."))
        } catch {
            return .failure(Problem(message: "\(fileName) is not valid JSON."))
        }
        guard !rules.layers.isEmpty else { return .failure(Problem(message: "\(fileName) declares no layers.")) }
        var names: Set<String> = []
        for layer in rules.layers {
            let name = layer.name.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return .failure(Problem(message: "\(fileName) has a layer without a name.")) }
            guard names.insert(name).inserted else { return .failure(Problem(message: "\(fileName) names the layer \(name) twice.")) }
            guard layer.paths.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
                return .failure(Problem(message: "\(fileName): the layer \(name) has no paths."))
            }
        }
        return .success(rules)
    }

    /// The file as MarkView writes it: one layer a line, so that the order reads top to bottom.
    public func text() -> String {
        func quoted(_ text: String) -> String {
            let data = try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes])
            return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        }
        let rows = layers.map { layer -> String in
            var row = "    { \"name\": \(quoted(layer.name)), \"paths\": [\(layer.paths.map(quoted).joined(separator: ", "))]"
            if layer.pure == true { row += ", \"pure\": true" }
            return row + " }"
        }
        return "{\n  \"about\": \(quoted(Self.about)),\n  \"layers\": [\n\(rows.joined(separator: ",\n"))\n  ]\n}\n"
    }

    static let about = "Layers for MarkView's Audit, inner first: a layer must not depend on a layer below it in this list. "
        + "A file belongs to the layer of the longest path pattern that matches it. "
        + "A layer with \"pure\": true must not use UI, storage, network or process frameworks."
}

/// Matches paths against the layers' patterns. A file belongs to the layer of the longest pattern that matches it, so
/// `App/**` in one layer and `App/UI/**` in another say "the UI folder, and the rest of App"; of two equal ones the
/// layer that comes first takes it.
struct AuditLayerMatcher {
    private let patterns: [(layer: Int, length: Int, expression: NSRegularExpression)]

    init(_ rules: AuditRules) {
        patterns = rules.layers.enumerated().flatMap { index, layer in
            layer.paths.compactMap { pattern in Self.expression(pattern).map { (index, pattern.count, $0) } }
        }
        .sorted { ($1.length, $0.layer) < ($0.length, $1.layer) }
    }

    func layer(of path: String) -> Int? {
        let range = NSRange(path.startIndex..., in: path)
        return patterns.first { $0.expression.firstMatch(in: path, options: [], range: range) != nil }?.layer
    }

    /// `**` is any number of folders, `*` and `?` stay inside one name; a pattern without them is a folder or a file.
    static func expression(_ pattern: String) -> NSRegularExpression? {
        var pattern = pattern.trimmingCharacters(in: .whitespaces)
        while pattern.hasPrefix("./") { pattern.removeFirst(2) }
        while pattern.hasPrefix("/") { pattern.removeFirst() }
        guard !pattern.isEmpty else { return nil }
        if pattern.hasSuffix("/") { pattern += "**" }
        var out = "^"
        var index = pattern.startIndex
        while index < pattern.endIndex {
            let rest = pattern[index...]
            if rest.hasPrefix("**/") {
                out += "(?:.*/)?"
                index = pattern.index(index, offsetBy: 3)
            } else if rest.hasPrefix("**") {
                out += ".*"
                index = pattern.index(index, offsetBy: 2)
            } else {
                let character = pattern[index]
                out += character == "*" ? "[^/]*" : character == "?" ? "[^/]" : NSRegularExpression.escapedPattern(for: String(character))
                index = pattern.index(after: index)
            }
        }
        if !pattern.contains("*"), !pattern.contains("?") { out += "(?:/.*)?" }
        return try? NSRegularExpression(pattern: out + "$")
    }
}

// MARK: - What the files use

/// One file using another file of the project.
public struct AuditDependency: Equatable, Hashable, Sendable {
    public let path: String
    public let line: Int
    public let target: String
    /// "uses PriceCache", "imports ../components/Toast".
    public let what: String
}

/// One file using a framework a pure layer must not use.
public struct AuditFrameworkUse: Equatable, Hashable, Sendable {
    public let path: String
    public let line: Int
    /// "UI", "storage", "network" or "process".
    public let kind: String
    public let what: String
}

/// What reading the project's imports and references gives.
public struct AuditDependencies: Equatable, Sendable {
    public var uses: [AuditDependency] = []
    public var frameworks: [AuditFrameworkUse] = []
    /// Languages of the project whose imports MarkView does not resolve: the check does not cover their files.
    public var notCovered: [String] = []

    public init() {}
}

// MARK: - The result of the check

public struct AuditViolation: Codable, Equatable, Hashable, Sendable, Identifiable {
    public enum Rule: String, Codable, Sendable {
        /// An inner layer depends on an outer one.
        case outward
        /// A pure layer uses a UI, storage, network or process framework.
        case pure
    }

    public let path: String
    public let line: Int
    public let from: String
    /// The layer depended on; nil for a pure-layer violation.
    public let to: String?
    public let rule: Rule
    public let what: String
    /// The file depended on; nil for a pure-layer violation.
    public let target: String?

    public var id: String { key }
    /// The same violation in another run or revision, wherever its line moved.
    public var key: String { "\(path)|\(rule.rawValue)|\(to ?? "")|\(what)" }
    public var layers: String { to.map { "\(from) → \($0)" } ?? from }
    public var ruleTitle: String { rule == .pure ? "pure layer" : "depends outward" }
}

public struct AuditLayerCheck: Codable, Equatable, Sendable {
    /// The layers' names, inner first.
    public var layers: [String]
    public var violations: [AuditViolation]
    /// Pairs of layers that depend on each other.
    public var cycles: [[String]]
    /// Production source files that match no layer.
    public var unassigned: [String]
    public var notCovered: [String]

    public init(layers: [String], violations: [AuditViolation], cycles: [[String]] = [], unassigned: [String] = [], notCovered: [String] = []) {
        self.layers = layers
        self.violations = violations
        self.cycles = cycles
        self.unassigned = unassigned
        self.notCovered = notCovered
    }

    /// Violations per pair of layers, most first.
    public var pairs: [(layers: String, count: Int)] {
        Dictionary(grouping: violations, by: \.layers).map { ($0.key, $0.value.count) }
            .sorted { ($1.count, $0.layers) < ($0.count, $1.layers) }
    }

    /// The violations that start or end in one of `paths` (a module scope, REQ-010).
    public func violations(in paths: Set<String>) -> [AuditViolation] {
        violations.filter { paths.contains($0.path) || $0.target.map(paths.contains) == true }
    }
}

// MARK: - Reading, checking, proposing

public enum AuditLayers {
    private enum Family: Hashable {
        case swift, jvm, dotnet, script, python, cInclude
    }

    private static func family(of path: String) -> Family? {
        switch (path as NSString).pathExtension.lowercased() {
        case "swift": return .swift
        case "java", "kt", "kts": return .jvm
        case "cs": return .dotnet
        case "js", "mjs", "cjs", "jsx", "ts", "tsx", "mts", "cts": return .script
        case "py", "pyi": return .python
        case "c", "cc", "cpp", "cxx", "h", "hh", "hpp", "hxx", "m", "mm": return .cInclude
        default: return nil
        }
    }

    /// Reads what every source file uses: other files of the project (with the line of the first use) and the frameworks
    /// a pure layer must not use. Swift, Java, Kotlin and C# files are tied by the types they name (a type declared in
    /// exactly one file of the project); JavaScript, TypeScript, Python and C-family files by the files they import.
    /// `only` limits the files whose uses are read (the files of a change); the types of every file still count.
    public static func read(texts: [String: String], types: [AuditType], only: Set<String>? = nil) -> AuditDependencies {
        var result = AuditDependencies()
        let known = Set(texts.keys)
        var uncovered: Set<String> = []

        // Type name -> the one file that declares it, per family. An extension declares nothing.
        var declared: [Family: [String: Set<String>]] = [:]
        var strippedCache: [String: [String]] = [:]
        func stripped(_ path: String) -> [String] {
            if let lines = strippedCache[path] { return lines }
            let lines = texts[path].map { StaticDependencyTracer.stripCommentsAndStrings($0, language: .detect(path: path)) } ?? []
            strippedCache[path] = lines
            return lines
        }
        for type in types {
            guard let family = family(of: type.path), [.swift, .jvm, .dotnet].contains(family), texts[type.path] != nil else { continue }
            let lines = stripped(type.path)
            if family == .swift, type.line >= 1, type.line <= lines.count, words(lines[type.line - 1]).contains("extension") { continue }
            guard let name = type.name.split(separator: ".").last.map(String.init), name.first?.isUppercase == true else { continue }
            declared[family, default: [:]][name, default: []].insert(type.path)
        }
        let unique = declared.mapValues { names in names.compactMapValues { $0.count == 1 ? $0.first : nil } }

        for path in texts.keys.sorted() where only?.contains(path) != false {
            guard let described = AuditLanguage.describe(path: path) else { continue }
            guard let family = family(of: path) else {
                uncovered.insert(described.name)
                continue
            }
            let text = texts[path] ?? ""
            switch family {
            case .swift, .jvm, .dotnet:
                let lines = stripped(path)
                references(path: path, lines: lines, names: unique[family] ?? [:], swift: family == .swift, into: &result)
                moduleImports(path: path, lines: lines, family: family, into: &result)
            case .script:
                let lines = StaticDependencyTracer.stripCommentsOnly(text, language: .detect(path: path))
                scriptImports(path: path, lines: lines, known: known, into: &result)
            case .python:
                let lines = StaticDependencyTracer.stripCommentsOnly(text, language: .python)
                pythonImports(path: path, lines: lines, known: known, into: &result)
            case .cInclude:
                let lines = StaticDependencyTracer.stripCommentsOnly(text, language: .cFamily)
                includes(path: path, lines: lines, known: known, into: &result)
            }
        }
        result.notCovered = uncovered.sorted()
        return result
    }

    // MARK: Type references (Swift, Java, Kotlin, C#)

    private static func words(_ line: String) -> [Substring] {
        line.split { !($0.isLetter || $0.isNumber || $0 == "_") }
    }

    /// Foundation types that are storage, network or process work, which `import Foundation` does not show.
    private static let swiftFoundationUses: [String: String] = [
        "URLSession": "network", "FileManager": "storage", "UserDefaults": "storage", "Process": "process",
    ]

    private static func references(path: String, lines: [String], names: [String: String], swift: Bool, into result: inout AuditDependencies) {
        var seenTargets: Set<String> = []
        var seenKinds: Set<String> = []
        for (index, line) in lines.enumerated() {
            // An identifier starts with an ASCII letter here; a line without an uppercase letter names no type.
            guard line.utf8.contains(where: { $0 >= 0x41 && $0 <= 0x5A }) else { continue }
            for word in words(line) {
                guard let first = word.utf8.first, first >= 0x41, first <= 0x5A else { continue }
                let name = String(word)
                if let target = names[name], target != path, seenTargets.insert(target).inserted {
                    result.uses.append(AuditDependency(path: path, line: index + 1, target: target, what: "uses \(name)"))
                }
                if swift, let kind = swiftFoundationUses[name], seenKinds.insert(name).inserted {
                    result.frameworks.append(AuditFrameworkUse(path: path, line: index + 1, kind: kind, what: "uses \(name)"))
                }
            }
        }
    }

    // MARK: Frameworks

    private static let frameworks: [Family: [String: String]] = [
        .swift: ["SwiftUI": "UI", "UIKit": "UI", "AppKit": "UI", "WebKit": "UI", "Cocoa": "UI", "WatchKit": "UI",
                 "CoreData": "storage", "SwiftData": "storage", "SQLite3": "storage", "GRDB": "storage", "RealmSwift": "storage",
                 "CloudKit": "storage", "Network": "network", "Alamofire": "network"],
        .script: ["react": "UI", "react-dom": "UI", "react-native": "UI", "vue": "UI", "svelte": "UI", "@angular/core": "UI",
                  "electron": "UI", "fs": "storage", "fs/promises": "storage", "pg": "storage", "mysql": "storage", "mysql2": "storage",
                  "sqlite3": "storage", "better-sqlite3": "storage", "mongodb": "storage", "mongoose": "storage", "redis": "storage",
                  "@prisma/client": "storage", "http": "network", "https": "network", "net": "network", "axios": "network",
                  "node-fetch": "network", "express": "network", "ws": "network", "child_process": "process"],
        .python: ["tkinter": "UI", "PyQt5": "UI", "PyQt6": "UI", "PySide6": "UI", "sqlite3": "storage", "sqlalchemy": "storage",
                  "psycopg2": "storage", "pymongo": "storage", "redis": "storage", "requests": "network", "urllib": "network",
                  "http": "network", "socket": "network", "aiohttp": "network", "httpx": "network", "flask": "network",
                  "fastapi": "network", "django": "network", "subprocess": "process"],
        .jvm: ["javax.swing": "UI", "java.awt": "UI", "javafx": "UI", "android.view": "UI", "android.widget": "UI",
               "androidx.compose": "UI", "java.sql": "storage", "javax.persistence": "storage", "jakarta.persistence": "storage",
               "androidx.room": "storage", "java.net": "network", "okhttp3": "network", "retrofit2": "network"],
        .dotnet: ["System.Windows": "UI", "Microsoft.Maui": "UI", "System.Data": "storage", "Microsoft.EntityFrameworkCore": "storage",
                  "System.IO": "storage", "System.Net": "network", "System.Diagnostics.Process": "process"],
        .cInclude: ["Cocoa/Cocoa.h": "UI", "UIKit/UIKit.h": "UI", "AppKit/AppKit.h": "UI", "sqlite3.h": "storage",
                    "curl/curl.h": "network", "sys/socket.h": "network"],
    ]

    /// Records the use of a framework named exactly, or (dotted names) by a prefix.
    private static func framework(_ name: String, family: Family, path: String, line: Int, into result: inout AuditDependencies) {
        guard let table = frameworks[family] else { return }
        var candidate = name
        while true {
            if let kind = table[candidate] {
                result.frameworks.append(AuditFrameworkUse(path: path, line: line, kind: kind, what: "imports \(candidate)"))
                return
            }
            guard [.jvm, .dotnet].contains(family), let dot = candidate.lastIndex(of: ".") else { return }
            candidate = String(candidate[..<dot])
        }
    }

    /// `import SwiftUI`, `@testable import X`, `import struct X.Y`; `import a.b.C;`; `using A.B;`.
    private static func moduleImports(path: String, lines: [String], family: Family, into result: inout AuditDependencies) {
        for (index, line) in lines.enumerated() {
            var parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == ";" }).map(String.init)
            if parts.first?.hasPrefix("@") == true { parts.removeFirst() }
            guard parts.count >= 2, parts[0] == (family == .dotnet ? "using" : "import") else { continue }
            var name = parts[1]
            if ["struct", "class", "enum", "protocol", "func", "var", "let", "typealias", "static"].contains(name), parts.count >= 3 { name = parts[2] }
            if family == .swift { name = String(name.split(separator: ".").first ?? "") }
            framework(name, family: family, path: path, line: index + 1, into: &result)
        }
    }

    // MARK: File imports (JavaScript, TypeScript, Python, C family)

    private static let scriptImport = try? NSRegularExpression(
        pattern: #"(?:\bfrom\s*|\bimport\s*\(?\s*|\brequire\s*\(\s*)(['"])([^'"\n]+)\1"#)

    private static func scriptImports(path: String, lines: [String], known: Set<String>, into result: inout AuditDependencies) {
        guard let expression = scriptImport else { return }
        var seen: Set<String> = []
        for (index, line) in lines.enumerated() where line.contains("from") || line.contains("import") || line.contains("require") {
            let whole = NSRange(line.startIndex..., in: line)
            for match in expression.matches(in: line, options: [], range: whole) {
                guard let range = Range(match.range(at: 2), in: line) else { continue }
                let specifier = String(line[range])
                guard seen.insert(specifier).inserted else { continue }
                if let target = StaticImportParser.resolveJSTSPath(specifier: specifier, fromPath: path, knownPaths: known) {
                    if target != path { result.uses.append(AuditDependency(path: path, line: index + 1, target: target, what: "imports \(specifier)")) }
                } else if !specifier.hasPrefix(".") {
                    var name = specifier.hasPrefix("node:") ? String(specifier.dropFirst(5)) : specifier
                    if frameworks[.script]?[name] == nil {
                        // A package's subpath: `react-dom/client` is `react-dom`, `@scope/name/x` is `@scope/name`.
                        let parts = name.split(separator: "/")
                        name = parts.prefix(name.hasPrefix("@") ? 2 : 1).joined(separator: "/")
                    }
                    framework(name, family: .script, path: path, line: index + 1, into: &result)
                }
            }
        }
    }

    private static func pythonImports(path: String, lines: [String], known: Set<String>, into result: inout AuditDependencies) {
        var seen: Set<String> = []
        func take(_ module: String, line: Int) {
            guard !module.isEmpty, seen.insert(module).inserted else { return }
            if let target = StaticImportParser.resolvePythonModule(moduleSpec: module, fromPath: path, knownPaths: known) {
                if target != path { result.uses.append(AuditDependency(path: path, line: line, target: target, what: "imports \(module)")) }
            } else if !module.hasPrefix(".") {
                framework(String(module.split(separator: ".").first ?? ""), family: .python, path: path, line: line, into: &result)
            }
        }
        for (index, line) in lines.enumerated() {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard parts.count >= 2 else { continue }
            if parts[0] == "from", parts.count >= 4, parts[2] == "import" {
                take(parts[1], line: index + 1)
            } else if parts[0] == "import" {
                // `import a.b, c as d`
                for item in line.trimmingCharacters(in: .whitespaces).dropFirst("import".count).split(separator: ",") {
                    take(String(item.split(whereSeparator: { $0 == " " || $0 == "\t" }).first ?? ""), line: index + 1)
                }
            }
        }
    }

    private static let include = try? NSRegularExpression(pattern: #"^\s*#\s*(?:include|import)\s*(["<])([^">\n]+)[">]"#)

    private static func includes(path: String, lines: [String], known: Set<String>, into result: inout AuditDependencies) {
        guard let expression = include else { return }
        let folder = (path as NSString).deletingLastPathComponent
        var seen: Set<String> = []
        for (index, line) in lines.enumerated() where line.contains("#") {
            guard let match = expression.firstMatch(in: line, options: [], range: NSRange(line.startIndex..., in: line)),
                  let opener = Range(match.range(at: 1), in: line), let named = Range(match.range(at: 2), in: line) else { continue }
            let file = String(line[named])
            guard seen.insert(file).inserted else { continue }
            if line[opener] == "<" {
                framework(file, family: .cInclude, path: path, line: index + 1, into: &result)
                continue
            }
            let beside = ((folder as NSString).appendingPathComponent(file) as NSString).standardizingPath
            let matches = known.contains(beside) ? [beside] : known.filter { $0 == file || $0.hasSuffix("/" + file) }
            if matches.count == 1, let target = matches.first, target != path {
                result.uses.append(AuditDependency(path: path, line: index + 1, target: target, what: "includes \(file)"))
            }
        }
    }

    // MARK: The check

    /// Checks the dependency rule. Test files are neither checked nor counted as unassigned.
    public static func check(_ rules: AuditRules, files: [AuditFile], dependencies: AuditDependencies) -> AuditLayerCheck {
        let matcher = AuditLayerMatcher(rules)
        var layerOf: [String: Int] = [:]
        var unassigned: [String] = []
        for file in files where !file.isTest && family(of: file.path) != nil {
            if let layer = matcher.layer(of: file.path) { layerOf[file.path] = layer } else { unassigned.append(file.path) }
        }
        var violations: [AuditViolation] = []
        var edges: Set<[Int]> = []
        for use in dependencies.uses {
            guard let from = layerOf[use.path], let to = layerOf[use.target], from != to else { continue }
            edges.insert([from, to])
            if from < to {
                violations.append(AuditViolation(path: use.path, line: use.line, from: rules.layers[from].name, to: rules.layers[to].name,
                                                 rule: .outward, what: use.what, target: use.target))
            }
        }
        for use in dependencies.frameworks {
            guard let layer = layerOf[use.path], rules.layers[layer].pure == true else { continue }
            violations.append(AuditViolation(path: use.path, line: use.line, from: rules.layers[layer].name, to: nil, rule: .pure,
                                             what: "\(use.what) (\(use.kind))", target: nil))
        }
        let cycles = edges.filter { $0[0] < $0[1] && edges.contains([$0[1], $0[0]]) }.sorted { ($0[0], $0[1]) < ($1[0], $1[1]) }
            .map { [rules.layers[$0[0]].name, rules.layers[$0[1]].name] }
        return AuditLayerCheck(layers: rules.layers.map(\.name),
                               violations: violations.sorted { ($0.path, $0.line, $0.what) < ($1.path, $1.line, $1.what) },
                               cycles: cycles, unassigned: unassigned.sorted(), notCovered: dependencies.notCovered)
    }

    // MARK: The proposal

    private static let domainWords: Set<String> = ["domain", "model", "models", "entity", "entities", "core", "common", "shared", "types",
                                                   "util", "utils", "helpers"]
    private static let interfaceWords: Set<String> = ["ui", "view", "views", "component", "components", "page", "pages", "screen", "screens",
                                                      "widget", "widgets", "presentation", "frontend"]
    private static let infrastructureWords: Set<String> = ["infrastructure", "infra", "storage", "network", "networking", "api", "db",
                                                           "database", "persistence", "repository", "repositories", "bridge", "client",
                                                           "clients", "adapter", "adapters", "gateway", "gateways"]

    /// A layering to start from (REQ-004): the project's folders (three levels deep) sorted into Domain, Application,
    /// Infrastructure and UI by their names, and where the name says nothing, by what their files import. Folders of one
    /// parent that land in the same layer are named by the parent. The person accepts or edits it.
    public static func propose(files: [AuditFile], dependencies: AuditDependencies) -> AuditRules {
        func folder(of path: String) -> String { path.split(separator: "/").dropLast().prefix(3).joined(separator: "/") }
        let production = files.filter { !$0.isTest && family(of: $0.path) != nil }
        let folderOf = Dictionary(uniqueKeysWithValues: production.map { ($0.path, folder(of: $0.path)) })
        var fileCount: [String: Int] = [:]
        for folder in folderOf.values { fileCount[folder, default: 0] += 1 }
        var interfaceFiles: [String: Set<String>] = [:], outsideFiles: [String: Set<String>] = [:]
        for use in dependencies.frameworks {
            guard let folder = folderOf[use.path] else { continue }
            if use.kind == "UI" { interfaceFiles[folder, default: []].insert(use.path) } else { outsideFiles[folder, default: []].insert(use.path) }
        }
        var dependsOnOthers: Set<String> = []
        for use in dependencies.uses {
            if let from = folderOf[use.path], let to = folderOf[use.target], from != to { dependsOnOthers.insert(from) }
        }
        var tierOf: [String: Int] = [:]
        for folder in fileCount.keys where !folder.isEmpty {
            let words = folder.lowercased().split(separator: "/").map(String.init)
            let count = fileCount[folder] ?? 1
            if !interfaceWords.isDisjoint(with: words) {
                // `Views/Shared` is UI: a UI folder anywhere above decides.
                tierOf[folder] = 3
            } else if let last = words.last, domainWords.contains(last) {
                tierOf[folder] = 0
            } else if !infrastructureWords.isDisjoint(with: words) {
                tierOf[folder] = 2
            } else if (interfaceFiles[folder]?.count ?? 0) * 10 >= count * 3 {
                tierOf[folder] = 3
            } else if (outsideFiles[folder]?.count ?? 0) * 10 >= count * 3 {
                tierOf[folder] = 2
            } else {
                // Nothing says what it is: a folder the others build on is inner, one that builds on others is application code.
                tierOf[folder] = dependsOnOthers.contains(folder) ? 1 : 0
            }
        }
        // Several folders of one parent in the same layer are the parent; a parent with files of its own stays as it is.
        var merged = true
        while merged {
            merged = false
            let byParent = Dictionary(grouping: tierOf.keys.filter { $0.contains("/") }) { String($0[..<$0.lastIndex(of: "/")!]) }
            for (parent, children) in byParent where children.count > 1 {
                let tiers = Set(children.compactMap { tierOf[$0] } + [tierOf[parent]].compactMap { $0 })
                guard tiers.count == 1, let tier = tiers.first else { continue }
                for child in children { tierOf[child] = nil }
                tierOf[parent] = tier
                merged = true
            }
        }
        let names = ["Domain", "Application", "Infrastructure", "UI"]
        let layers = names.enumerated().compactMap { tier, name -> AuditLayer? in
            let paths = tierOf.filter { $0.value == tier }.keys.sorted().map { $0 + "/**" }
            return paths.isEmpty ? nil : AuditLayer(name: name, paths: paths, pure: tier == 0 ? true : nil)
        }
        return AuditRules(layers: layers.isEmpty ? [AuditLayer(name: "Application", paths: ["**"])] : layers)
    }
}

extension AuditRun {
    /// The dependency rule for this run (REQ-004). With a rules file the rule is checked; with a file that cannot be used
    /// the reason is kept and nothing is checked; without one a layering is proposed and nothing is checked.
    public mutating func checkLayers(rulesFile: Data?, texts: [String: String]) {
        checkLayers(rulesFile: rulesFile, dependencies: AuditLayers.read(texts: texts, types: types))
    }

    /// The same check from dependencies that were already read.
    public mutating func checkLayers(rulesFile: Data?, dependencies: AuditDependencies) {
        layers = nil
        proposal = nil
        proposalUnassigned = nil
        rulesProblem = nil
        guard let rulesFile else {
            let proposed = AuditLayers.propose(files: files, dependencies: dependencies)
            proposal = proposed
            proposalUnassigned = AuditLayers.check(proposed, files: files, dependencies: dependencies).unassigned.count
            return
        }
        switch AuditRules.parse(rulesFile) {
        case .success(let rules): layers = AuditLayers.check(rules, files: files, dependencies: dependencies)
        case .failure(let problem): rulesProblem = problem.message
        }
    }
}
