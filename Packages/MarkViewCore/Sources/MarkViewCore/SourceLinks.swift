import Foundation
import os

/// A use of a type another file of the project declares.
public struct SourceTypeReference: Codable, Equatable, Sendable {
    public let line: Int
    /// The type as the line names it: `PriceCache`, `Codec.Decoder`.
    public let name: String
    /// The one file that declares it.
    public let file: String
}

/// The links between the files of a project: what each file imports, and in languages whose files are tied by the types
/// they name, the types it uses. The one reader behind the X-Ray, the Audit and the Code Organism.
public struct SourceLinks: Codable, Sendable {
    public private(set) var imports: [String: [SourceImport]] = [:]
    public private(set) var references: [String: [SourceTypeReference]] = [:]

    /// Languages whose files' links are read.
    public static let languages = SourceImports.languages.union(SourceTypeNames.languages)

    /// Whether links are read from a file of this kind.
    public static func covers(_ path: String) -> Bool {
        languages.contains(OrganismModelBuilder.detectLanguage(for: path))
    }

    /// Reads the links of the project's files. `texts` holds the sources and the configuration files that say how imports
    /// are resolved (`SourceImportIndex.isConfiguration`). `only` limits the files whose links are read (the files of a
    /// change); every file still counts as something to link to.
    public static func read(texts: [String: String], only: Set<String>? = nil) -> SourceLinks {
        return SourceLinks().replacing(texts: texts, paths: only, names: nil)
    }

    /// Re-resolves the selected files against the entire snapshot. The previous result supplies untouched rows.
    func replacing(texts: [String: String], paths: Set<String>?, names: [String: SourceTypeNames]?) -> SourceLinks {
        let index = SourceImportIndex(files: texts.keys, configurations: texts.filter { SourceImportIndex.isConfiguration($0.key) })
        let read = texts.filter { paths?.contains($0.key) != false }
        var next = SourceLinks()
        if let paths {
            next.imports = imports.filter { texts[$0.key] != nil && !paths.contains($0.key) }
            next.references = references.filter { texts[$0.key] != nil && !paths.contains($0.key) }
        }
        next.imports.merge(Self.concurrently(read) { path, text in
            let found = SourceImports.read(path: path, text: text, index: index)
            return found.isEmpty ? nil : found
        }, uniquingKeysWith: { _, latest in latest })
        next.readReferences(texts: texts, only: paths, parsedNames: names)
        next.readScriptGlobals(texts: texts)
        return next
    }

    /// Page scripts that share names through `window`. A name another file starts or stops declaring changes the links of
    /// files that did not change, so every script is read again.
    private mutating func readScriptGlobals(texts: [String: String]) {
        let scripts = texts.filter { ["javascript", "typescript"].contains(OrganismModelBuilder.detectLanguage(for: $0.key)) }
        guard !scripts.isEmpty else { return }
        var pages: [String: Set<String>] = [:]
        for (page, items) in imports where OrganismModelBuilder.detectLanguage(for: page) == "html" {
            for item in items { if let script = item.file { pages[script, default: []].insert(page) } }
        }
        for path in scripts.keys { references[path] = nil }
        references.merge(ScriptGlobals.references(Self.concurrently(scripts) { _, text in ScriptGlobals.facts(of: text) },
                                                  pages: pages)) { _, latest in latest }
    }

    private mutating func readReferences(texts: [String: String], only: Set<String>?, parsedNames: [String: SourceTypeNames]?) {
        let languages = Dictionary(uniqueKeysWithValues: texts.keys.map { ($0, OrganismModelBuilder.detectLanguage(for: $0)) })
            .filter { SourceTypeNames.languages.contains($0.value) }
        let names = parsedNames ?? Self.concurrently(texts.filter { languages[$0.key] != nil }) { path, text in
            let language = languages[path] ?? ""
            let lines = StaticDependencyTracer.stripCommentsAndStrings(text, language: OrganismModelBuilder.staticCodeLanguage(for: language))
            return SourceTypeNames(lines: lines, language: language)
        }
        guard !names.isEmpty else { return }
        let packages = Set(texts.keys.filter { ($0 as NSString).lastPathComponent == "Package.swift" }.map { ($0 as NSString).deletingLastPathComponent })
        let spaces = languages.reduce(into: [String: String]()) { $0[$1.key] = Self.space(of: $1.key, language: $1.value, packages: packages) }
        let types = DeclaredTypes(names: names, spaces: spaces)
        for (path, named) in names where only?.contains(path) != false {
            let imported = Set((imports[path] ?? []).map { Self.swiftSpace($0.name) })
            let found = named.uses.compactMap { use -> SourceTypeReference? in
                let file = types.file(of: use, in: named, from: (spaces[path] ?? "", imported))
                guard let file, file != path else { return nil }
                // A package name in front of a type (`java.util.List`) is not part of it.
                let isNested = use.qualifier?.first?.isUppercase == true
                return SourceTypeReference(line: use.line, name: isNested ? "\(use.qualifier ?? "").\(use.name)" : use.name, file: file)
            }
            if !found.isEmpty { references[path] = found }
        }
    }

    /// What `read` gives for each text, read on all cores: a file is read without looking at the others.
    private static func concurrently<Value: Sendable>(_ texts: [String: String], _ read: @Sendable (String, String) -> Value?) -> [String: Value] {
        let files = Array(texts)
        let found = OSAllocatedUnfairLock(initialState: [String: Value]())
        DispatchQueue.concurrentPerform(iterations: files.count) { index in
            guard let value = read(files[index].key, files[index].value) else { return }
            found.withLock { $0[files[index].key] = value }
        }
        return found.withLock { $0 }
    }

    private static func swiftSpace(_ module: String) -> String { "swift:" + module }

    /// Where a file's types are seen without an import: its target in a Swift package (`Sources/<target>/`), else all the
    /// files of its language family.
    private static func space(of path: String, language: String, packages: Set<String>) -> String {
        switch language {
        case "java", "kotlin": return "jvm"
        case "objectivec", "objectivecpp": return "objc"
        case "swift": break
        default: return language
        }
        let parts = path.split(separator: "/").map(String.init)
        for index in parts.indices where ["Sources", "Tests"].contains(parts[index]) && index + 2 < parts.count {
            if packages.contains(parts[..<index].joined(separator: "/")) { return swiftSpace(parts[index + 1]) }
        }
        return swiftSpace("")
    }
}

/// Where the types of the project are declared.
private struct DeclaredTypes {
    /// Where a use stands: the space of its file and the spaces the file imports.
    typealias Origin = (space: String, imported: Set<String>)

    /// Space -> type (`Codec`, or `Codec.Decoder` for a nested one) -> the files that declare it.
    private var files: [String: [String: Set<String>]] = [:]

    init(names: [String: SourceTypeNames], spaces: [String: String]) {
        for (path, named) in names {
            for type in named.declarations {
                let key = type.parent.map { $0 + "." + type.name } ?? type.name
                files[spaces[path] ?? "", default: [:]][key, default: []].insert(path)
            }
        }
    }

    /// The one file that declares the type a use names, or nil: for a type of the language or a library, for a name of the
    /// file itself, and for a name that more than one file declares.
    func file(of use: SourceTypeNames.Use, in named: SourceTypeNames, from origin: Origin) -> String? {
        if let qualifier = use.qualifier {
            if let file = file(declaring: qualifier + "." + use.name, from: origin) { return file }
            // `Module.Type`, and `package.name.Type` where packages are written in lowercase.
            if origin.space.hasPrefix("swift:") {
                return origin.imported.contains("swift:" + qualifier) ? only(files["swift:" + qualifier]?[use.name]) : nil
            }
            return qualifier.first?.isLowercase == true ? file(declaring: use.name, from: origin) : nil
        }
        guard !named.own.contains(use.name) else { return nil }
        let nested = Set(named.opened.compactMap { file(declaring: $0 + "." + use.name, from: origin) })
        return nested.isEmpty ? file(declaring: use.name, from: origin) : only(nested)
    }

    private func file(declaring type: String, from origin: Origin) -> String? {
        if let here = files[origin.space]?[type] { return only(here) }
        return only(origin.imported.reduce(into: Set<String>()) { $0.formUnion(files[$1]?[type] ?? []) })
    }

    private func only(_ files: Set<String>?) -> String? {
        files.flatMap { $0.count == 1 ? $0.first : nil }
    }
}
