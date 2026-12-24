import Foundation

// MARK: - Reading what files use

extension AuditLayers {
    /// Reads what every source file uses: other files of the project (with the line of the first use) and the frameworks
    /// a pure layer must not use. Swift, Java, Kotlin and C# files are tied by the types they name (a type declared in
    /// exactly one file of the project); JavaScript, TypeScript, Python and C-family files by the files they import.
    /// `only` limits the files whose uses are read (the files of a change); the types of every file still count.
    public static func read(texts: [String: String], types: [AuditType], only: Set<String>? = nil) -> AuditDependencies {
        var reader = DependencyReader(texts: texts, types: types)
        var uncovered: Set<String> = []
        for path in texts.keys.sorted() where only?.contains(path) != false {
            guard let described = AuditLanguage.describe(path: path) else { continue }
            guard let family = family(of: path) else {
                uncovered.insert(described.name)
                continue
            }
            reader.read(path, family: family)
        }
        reader.found.notCovered = uncovered.sorted()
        return reader.found
    }
}

/// Collects what each file uses. Holds what every file is read against: the project's paths and type names.
private struct DependencyReader {
    typealias Family = AuditLayers.Family

    /// A line of a file, where a use is recorded.
    private struct Place {
        let path: String
        let line: Int
    }

    var found = AuditDependencies()
    private let texts: [String: String]
    private let known: Set<String>
    /// Type name -> the one file that declares it, per family.
    private var names: [Family: [String: String]] = [:]
    private var strippedCache: [String: [String]] = [:]

    init(texts: [String: String], types: [AuditType]) {
        self.texts = texts
        known = Set(texts.keys)
        names = uniqueNames(types)
    }

    private mutating func stripped(_ path: String) -> [String] {
        if let lines = strippedCache[path] { return lines }
        let lines = texts[path].map { StaticDependencyTracer.stripCommentsAndStrings($0, language: .detect(path: path)) } ?? []
        strippedCache[path] = lines
        return lines
    }

    /// The types declared in exactly one file of their family. An extension declares nothing.
    private mutating func uniqueNames(_ types: [AuditType]) -> [Family: [String: String]] {
        var declared: [Family: [String: Set<String>]] = [:]
        for type in types {
            guard let family = AuditLayers.family(of: type.path), [.swift, .jvm, .dotnet].contains(family), texts[type.path] != nil else { continue }
            let lines = stripped(type.path)
            if family == .swift, type.line >= 1, type.line <= lines.count, Self.words(lines[type.line - 1]).contains("extension") { continue }
            guard let name = type.name.split(separator: ".").last.map(String.init), name.first?.isUppercase == true else { continue }
            declared[family, default: [:]][name, default: []].insert(type.path)
        }
        return declared.mapValues { names in names.compactMapValues { $0.count == 1 ? $0.first : nil } }
    }

    mutating func read(_ path: String, family: Family) {
        let text = texts[path] ?? ""
        switch family {
        case .swift, .jvm, .dotnet:
            let lines = stripped(path)
            references(path: path, lines: lines, family: family)
            moduleImports(path: path, lines: lines, family: family)
        case .script:
            scriptImports(path: path, lines: StaticDependencyTracer.stripCommentsOnly(text, language: .detect(path: path)))
        case .python:
            pythonImports(path: path, lines: StaticDependencyTracer.stripCommentsOnly(text, language: .python))
        case .cInclude:
            includes(path: path, lines: StaticDependencyTracer.stripCommentsOnly(text, language: .cFamily))
        }
    }

    private mutating func use(_ target: String, what: String, at place: Place) {
        found.uses.append(AuditDependency(path: place.path, line: place.line, target: target, what: what))
    }

    // MARK: Type references (Swift, Java, Kotlin, C#)

    private static func words(_ line: String) -> [Substring] {
        line.split { !($0.isLetter || $0.isNumber || $0 == "_") }
    }

    /// Foundation types that are storage, network or process work, which `import Foundation` does not show.
    private static let swiftFoundationUses: [String: String] = [
        "URLSession": "network", "FileManager": "storage", "UserDefaults": "storage", "Process": "process",
    ]

    private mutating func references(path: String, lines: [String], family: Family) {
        let declared = names[family] ?? [:]
        var seenTargets: Set<String> = []
        var seenKinds: Set<String> = []
        for (index, line) in lines.enumerated() {
            // An identifier starts with an ASCII letter here; a line without an uppercase letter names no type.
            guard line.utf8.contains(where: { $0 >= 0x41 && $0 <= 0x5A }) else { continue }
            for word in Self.words(line) {
                guard let first = word.utf8.first, first >= 0x41, first <= 0x5A else { continue }
                let name = String(word)
                if let target = declared[name], target != path, seenTargets.insert(target).inserted {
                    use(target, what: "uses \(name)", at: Place(path: path, line: index + 1))
                }
                if family == .swift, let kind = Self.swiftFoundationUses[name], seenKinds.insert(name).inserted {
                    found.frameworks.append(AuditFrameworkUse(path: path, line: index + 1, kind: kind, what: "uses \(name)"))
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
    private mutating func framework(_ name: String, family: Family, at place: Place) {
        guard let table = Self.frameworks[family] else { return }
        var candidate = name
        while true {
            if let kind = table[candidate] {
                found.frameworks.append(AuditFrameworkUse(path: place.path, line: place.line, kind: kind, what: "imports \(candidate)"))
                return
            }
            guard [.jvm, .dotnet].contains(family), let dot = candidate.lastIndex(of: ".") else { return }
            candidate = String(candidate[..<dot])
        }
    }

    /// `import SwiftUI`, `@testable import X`, `import struct X.Y`; `import a.b.C;`; `using A.B;`.
    private mutating func moduleImports(path: String, lines: [String], family: Family) {
        for (index, line) in lines.enumerated() {
            var parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == ";" }).map(String.init)
            if parts.first?.hasPrefix("@") == true { parts.removeFirst() }
            guard parts.count >= 2, parts[0] == (family == .dotnet ? "using" : "import") else { continue }
            var name = parts[1]
            if ["struct", "class", "enum", "protocol", "func", "var", "let", "typealias", "static"].contains(name), parts.count >= 3 { name = parts[2] }
            if family == .swift { name = String(name.split(separator: ".").first ?? "") }
            framework(name, family: family, at: Place(path: path, line: index + 1))
        }
    }

    // MARK: File imports (JavaScript, TypeScript, Python, C family)

    private static let scriptImport = try? NSRegularExpression(
        pattern: #"(?:\bfrom\s*|\bimport\s*\(?\s*|\brequire\s*\(\s*)(['"])([^'"\n]+)\1"#)

    private mutating func scriptImports(path: String, lines: [String]) {
        guard let expression = Self.scriptImport else { return }
        var seen: Set<String> = []
        for (index, line) in lines.enumerated() where line.contains("from") || line.contains("import") || line.contains("require") {
            let whole = NSRange(line.startIndex..., in: line)
            let specifiers = expression.matches(in: line, options: [], range: whole)
                .compactMap { Range($0.range(at: 2), in: line).map { String(line[$0]) } }
            for specifier in specifiers where seen.insert(specifier).inserted {
                scriptImport(specifier, at: Place(path: path, line: index + 1))
            }
        }
    }

    /// A specifier that names a file of the project is a use of it; a bare one may name a framework.
    private mutating func scriptImport(_ specifier: String, at place: Place) {
        if let target = StaticImportParser.resolveJSTSPath(specifier: specifier, fromPath: place.path, knownPaths: known) {
            if target != place.path { use(target, what: "imports \(specifier)", at: place) }
            return
        }
        guard !specifier.hasPrefix(".") else { return }
        var name = specifier.hasPrefix("node:") ? String(specifier.dropFirst(5)) : specifier
        if Self.frameworks[.script]?[name] == nil {
            // A package's subpath: `react-dom/client` is `react-dom`, `@scope/name/x` is `@scope/name`.
            let parts = name.split(separator: "/")
            name = parts.prefix(name.hasPrefix("@") ? 2 : 1).joined(separator: "/")
        }
        framework(name, family: .script, at: place)
    }

    private mutating func pythonImports(path: String, lines: [String]) {
        var seen: Set<String> = []
        for (index, line) in lines.enumerated() {
            for module in Self.pythonModules(in: line) where !module.isEmpty && seen.insert(module).inserted {
                pythonImport(module, at: Place(path: path, line: index + 1))
            }
        }
    }

    /// The modules one line imports: `from a.b import c`, or `import a.b, c as d`.
    private static func pythonModules(in line: String) -> [String] {
        let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard parts.count >= 2 else { return [] }
        if parts[0] == "from", parts.count >= 4, parts[2] == "import" { return [parts[1]] }
        guard parts[0] == "import" else { return [] }
        return line.trimmingCharacters(in: .whitespaces).dropFirst("import".count).split(separator: ",")
            .map { String($0.split(whereSeparator: { $0 == " " || $0 == "\t" }).first ?? "") }
    }

    private mutating func pythonImport(_ module: String, at place: Place) {
        if let target = StaticImportParser.resolvePythonModule(moduleSpec: module, fromPath: place.path, knownPaths: known) {
            if target != place.path { use(target, what: "imports \(module)", at: place) }
        } else if !module.hasPrefix(".") {
            framework(String(module.split(separator: ".").first ?? ""), family: .python, at: place)
        }
    }

    private static let include = try? NSRegularExpression(pattern: #"^\s*#\s*(?:include|import)\s*(["<])([^">\n]+)[">]"#)

    private mutating func includes(path: String, lines: [String]) {
        guard let expression = Self.include else { return }
        var seen: Set<String> = []
        for (index, line) in lines.enumerated() where line.contains("#") {
            guard let match = expression.firstMatch(in: line, options: [], range: NSRange(line.startIndex..., in: line)),
                  let opener = Range(match.range(at: 1), in: line), let named = Range(match.range(at: 2), in: line) else { continue }
            let file = String(line[named])
            guard seen.insert(file).inserted else { continue }
            let place = Place(path: path, line: index + 1)
            if line[opener] == "<" {
                framework(file, family: .cInclude, at: place)
            } else {
                localInclude(file, at: place)
            }
        }
    }

    /// A quoted include: the file beside the including one, else the only file of the project with that path ending.
    private mutating func localInclude(_ file: String, at place: Place) {
        let folder = (place.path as NSString).deletingLastPathComponent
        let beside = ((folder as NSString).appendingPathComponent(file) as NSString).standardizingPath
        let matches = known.contains(beside) ? [beside] : known.filter { $0 == file || $0.hasSuffix("/" + file) }
        if matches.count == 1, let target = matches.first, target != place.path { use(target, what: "includes \(file)", at: place) }
    }
}
