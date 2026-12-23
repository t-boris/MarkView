import Foundation

// MARK: - Route handlers found in the code (BUG-089, BUG-090)

/// A route handler of the application's own server, found by reading folder names and exported functions: no assistant is
/// involved, so the list is complete and instant.
struct StudioRouteHandler: Codable, Equatable, Hashable, Sendable {
    /// Upper-case HTTP methods the file exports; empty when the file does not name them (a pages-router API route takes any).
    var methods: [String]
    /// The request path with `:name` for a dynamic segment and `:name*` for a catch-all, e.g. `/api/admin/users/:id`.
    var path: String
    /// Relative to the project folder.
    var file: String
}

/// Next.js route handlers (`app/**/route.ts` and `pages/api/**`), the commonest BFF layer of the applications UI Studio shows.
enum StudioRouteScanner {
    static let appRoutes: Set<String> = ["route.ts", "route.tsx", "route.js", "route.jsx", "route.mjs"]
    static let pageExtensions: Set<String> = ["ts", "tsx", "js", "jsx", "mjs"]
    static let methodNames = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]
    static let maxFiles = 3_000, maxFileBytes = 400_000

    /// Every route handler under `appFolder` (relative to `project`), sorted by path then file.
    static func scan(project: URL, appFolder: URL) -> [StudioRouteHandler] {
        let projectPath = project.standardizedFileURL.path
        var found: [StudioRouteHandler] = []
        var visited = 0
        for (folder, isApp) in [("app", true), ("src/app", true), ("pages/api", false), ("src/pages/api", false)] {
            let base = appFolder.appendingPathComponent(folder, isDirectory: true)
            for url in files(under: base, visited: &visited) {
                guard var handler = isApp ? appHandler(url, under: base) : pagesHandler(url, under: base) else { continue }
                let path = url.standardizedFileURL.path
                handler.file = path.hasPrefix(projectPath + "/") ? String(path.dropFirst(projectPath.count + 1)) : path
                found.append(handler)
            }
        }
        return found.sorted { ($0.path, $0.file) < ($1.path, $1.file) }
    }

    /// The regular files under `base` outside `node_modules`; `visited` counts entries over all folders, up to `maxFiles`.
    private static func files(under base: URL, visited: inout Int) -> [URL] {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: base.path, isDirectory: &isDirectory), isDirectory.boolValue,
              let walker = fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }
        var files: [URL] = []
        for case let url as URL in walker {
            if url.lastPathComponent == "node_modules" { walker.skipDescendants(); continue }
            visited += 1
            if visited > maxFiles { break }
            // An entry whose kind cannot be read is left out, like a folder: it is no route file to open.
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { files.append(url) }
        }
        return files
    }

    /// The handler of an app-router `route` file, its `file` not yet set.
    private static func appHandler(_ url: URL, under base: URL) -> StudioRouteHandler? {
        guard appRoutes.contains(url.lastPathComponent),
              let segments = appSegments(Array(relativeParts(of: url, under: base).dropLast())) else { return nil }
        return StudioRouteHandler(methods: exportedMethods(url), path: "/" + segments.joined(separator: "/"), file: "")
    }

    /// The handler of a `pages/api` file, its `file` not yet set.
    private static func pagesHandler(_ url: URL, under base: URL) -> StudioRouteHandler? {
        let name = url.lastPathComponent, ext = url.pathExtension
        guard pageExtensions.contains(ext), !name.hasSuffix(".d.ts"), !name.contains(".test."), !name.contains(".spec.") else { return nil }
        var segments = Array(relativeParts(of: url, under: base).dropLast()) + [String(name.dropLast(ext.count + 1))]
        if segments.last == "index" { segments.removeLast() }
        return StudioRouteHandler(methods: [], path: "/api" + (segments.isEmpty ? "" : "/" + segments.map(pageSegment).joined(separator: "/")),
                                  file: "")
    }

    private static func relativeParts(of url: URL, under base: URL) -> [String] {
        let full = url.standardizedFileURL.pathComponents, root = base.standardizedFileURL.pathComponents
        return Array(full.dropFirst(root.count))
    }

    /// The path segments of an app-router folder: a route group `(name)` is no segment, a parallel-route slot `@name` has no
    /// route of its own (nil), `[id]` is `:id`, `[...path]` is `:path*` and `[[...path]]` is `:path*` too.
    static func appSegments(_ folders: [String]) -> [String]? {
        var segments: [String] = []
        for folder in folders {
            if folder.hasPrefix("@") { return nil }
            if folder.hasPrefix("("), folder.hasSuffix(")") { continue }
            segments.append(pageSegment(folder))
        }
        return segments
    }

    private static func pageSegment(_ folder: String) -> String {
        if folder.hasPrefix("[["), folder.hasSuffix("]]"), folder.count > 6 { return ":" + folder.dropFirst(5).dropLast(2) + "*" }
        if folder.hasPrefix("[..."), folder.hasSuffix("]") { return ":" + folder.dropFirst(4).dropLast() + "*" }
        if folder.hasPrefix("["), folder.hasSuffix("]"), folder.count > 2 { return ":" + folder.dropFirst().dropLast() }
        return folder
    }

    /// The HTTP methods a route file exports (`export async function GET`, `export const POST =`, `export { handler as PUT }`).
    static func exportedMethods(_ file: URL) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: maxFileBytes)) ?? Data()
        let text = String(decoding: data, as: UTF8.self)
        var methods = Set<String>()
        for method in methodNames {
            let direct = "export\\s+(?:async\\s+)?(?:function|const|let|var)\\s+\(method)\\b"
            let listed = "export\\s*\\{[^}]*\\b(?:as\\s+)?\(method)\\b[^}]*\\}"
            if text.range(of: direct, options: .regularExpression) != nil || text.range(of: listed, options: .regularExpression) != nil {
                methods.insert(method)
            }
        }
        return methodNames.filter(methods.contains)
    }

    /// The handler that serves a request to `path` with `method`: static segments beat `:param`, and a catch-all comes last.
    static func handler(for method: String, path: String, in handlers: [StudioRouteHandler]) -> StudioRouteHandler? {
        let wanted = path.split(separator: "/").map(String.init)
        var best: (handler: StudioRouteHandler, score: Int)?
        for handler in handlers where handler.methods.isEmpty || handler.methods.contains(method.uppercased()) {
            let pattern = handler.path.split(separator: "/").map(String.init)
            guard let score = match(pattern, wanted) else { continue }
            let adjusted = score + (handler.methods.isEmpty ? 0 : 1)
            if let current = best, adjusted <= current.score { continue }
            best = (handler, adjusted)
        }
        return best?.handler
    }

    /// nil when `pattern` does not serve `wanted`; else a score that grows with the static segments matched.
    private static func match(_ pattern: [String], _ wanted: [String]) -> Int? {
        var score = 0
        for (index, segment) in pattern.enumerated() {
            if segment.hasPrefix(":"), segment.hasSuffix("*") { return wanted.count > index ? score : nil }
            guard index < wanted.count else { return nil }
            if segment.hasPrefix(":") { score += 1 } else if segment == wanted[index] { score += 10 } else { return nil }
        }
        return pattern.count == wanted.count ? score + 5 : nil
    }
}
