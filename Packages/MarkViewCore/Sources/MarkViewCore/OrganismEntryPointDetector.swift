
/// One source file as the scanners see it.
struct OrganismSourceFile {
    let path: String
    let language: String
    let rawLines: [String]

    var modulePath: String { OrganismModelBuilder.modulePath(for: path) }
    var moduleId: String { OrganismModelBuilder.moduleId(for: modulePath) }
    var fileId: String { OrganismModelBuilder.fileId(for: path) }
    var module: OrganismModuleReference { OrganismModuleReference(id: moduleId, path: modulePath) }
}

/// The entry points found so far, each identifier recorded once, grouped by module.
struct OrganismEntryPointRegistry {
    private var seenIds = Set<String>()
    private var byModuleId: [String: [OrganismEntryPoint]] = [:]

    mutating func add(_ entry: OrganismEntryPoint, moduleId: String) {
        guard seenIds.insert(entry.id).inserted else { return }
        byModuleId[moduleId, default: []].append(entry)
    }

    func sortedEntries(moduleId: String) -> [OrganismEntryPoint] {
        (byModuleId[moduleId] ?? []).sorted { $0.line != $1.line ? $0.line < $1.line : $0.id < $1.id }
    }
}

/// Recognizes where execution can enter a source file: program mains, request handlers and script guards.
enum OrganismEntryPointDetector {
    static func swiftAtMainTypes(rawLines: [String]) -> Set<String> {
        guard let typeRegex = OrganismRegex.compile(#"\b(?:struct|class|enum|actor)\s+([A-Za-z_]\w*)"#) else { return [] }
        var mainTypes = Set<String>()
        var pendingAtMain = false
        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("//") { continue }
            if trimmed.contains("@main") {
                if let typeName = OrganismRegex.firstGroup(typeRegex, in: trimmed) { mainTypes.insert(typeName); pendingAtMain = false }
                else { pendingAtMain = true }
            } else if pendingAtMain {
                if let typeName = OrganismRegex.firstGroup(typeRegex, in: trimmed) { mainTypes.insert(typeName); pendingAtMain = false }
                else if !trimmed.hasPrefix("@") { pendingAtMain = false }
            }
        }
        return mainTypes
    }

    /// The entry kind of a declared function (`programEntry`, `handler`), or `nil` when it is an ordinary function.
    static func entryKind(
        of decl: OrganismExtractedFunction, in source: OrganismSourceFile, swiftMainTypes: Set<String>
    ) -> String? {
        let name = decl.name
        if name == "main", isProgramMain(enclosingType: decl.enclosingType, language: source.language, swiftMainTypes: swiftMainTypes) {
            return "programEntry"
        }
        if name == "ServeHTTP" || name == "serveHTTP" { return "handler" }
        if name.hasPrefix("Handle"), name.count > 6, name[name.index(name.startIndex, offsetBy: 6)].isUppercase { return "handler" }
        if hasRouteDecoratorAbove(startLine: decl.startLine, rawLines: source.rawLines) { return "handler" }
        if isNamedRequestHandler(name, rawLines: source.rawLines) { return "handler" }
        return nil
    }

    private static func isProgramMain(enclosingType: String?, language: String, swiftMainTypes: Set<String>) -> Bool {
        switch language {
        case "go", "python", "rust", "c", "cpp", "dart", "ruby", "php", "javascript", "typescript", "shell":
            return enclosingType == nil
        case "swift":
            return enclosingType.map { swiftMainTypes.contains($0) } ?? true
        case "java", "kotlin", "csharp", "scala":
            return true
        default:
            return false
        }
    }

    /// A lowercase handler convention is backed by a request type or registration in the source.
    private static func isNamedRequestHandler(_ name: String, rawLines: [String]) -> Bool {
        guard name.hasPrefix("handle"), let next = name.dropFirst(6).first, next.isUppercase else { return false }
        return rawLines.contains { line in
            (line.contains(name + "(") && line.contains("http.Request"))
                || (line.contains("HandleFunc(") && line.contains(name))
        }
    }

    private static func hasRouteDecoratorAbove(startLine: Int, rawLines: [String]) -> Bool {
        let lowerBound = max(0, startLine - 4), upperBound = max(0, startLine - 1)
        guard lowerBound < upperBound else { return false }
        let markers = [
            "@app.route", "@app.get", "@app.post", "@app.put", "@app.delete", "@app.patch",
            "@router.get", "@router.post", "@router.put", "@router.delete", "@router.patch", "@router.route",
            "@bp.route", "@GetMapping", "@PostMapping", "@PutMapping", "@DeleteMapping", "@RequestMapping",
            "#[get(", "#[post(", "#[put(", "#[delete(",
        ]
        for idx in stride(from: upperBound - 1, through: lowerBound, by: -1) {
            let trimmed = rawLines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if markers.contains(where: { trimmed.contains($0) }) { return true }
            if !trimmed.hasPrefix("@") && !trimmed.hasPrefix("#[") { break }
        }
        return false
    }

    /// The entry point a file has outside any declared function: Python's main guard or a Swift `@main` attribute.
    static func scriptEntryPoint(in source: OrganismSourceFile, fileFunctions: [OrganismFunction]) -> OrganismEntryPoint? {
        if source.language == "python" {
            return programEntry(named: "__main__", in: source) { line in
                line.hasPrefix("if __name__") && (line.contains("\"__main__\"") || line.contains("'__main__'"))
            }
        }
        if source.language == "swift", !fileFunctions.contains(where: { $0.isEntryPoint && $0.name == "main" }) {
            return programEntry(named: "@main", in: source) { $0 == "@main" || $0.hasPrefix("@main ") }
        }
        return nil
    }

    private static func programEntry(
        named name: String, in source: OrganismSourceFile, where isMarker: (String) -> Bool
    ) -> OrganismEntryPoint? {
        guard let index = source.rawLines.firstIndex(where: { isMarker($0.trimmingCharacters(in: .whitespaces)) }) else { return nil }
        return OrganismEntryPoint(
            identity: .init(id: "ep:programEntry|\(source.path)|\(name)", name: name, kind: "programEntry"),
            filePath: source.path, line: index + 1, functionId: nil
        )
    }
}
