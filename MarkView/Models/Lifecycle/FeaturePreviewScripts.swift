import Foundation
import JavaScriptCore
import os

/// Whether the scripts of a feature's HTML preview parse (BUG-151). A preview whose script has a syntax error opens as a blank
/// page, and nothing reported it: the link check only saw that the file opens. The classic scripts a page runs (inline
/// `<script>` blocks and local `<script src>` files) are parsed with the system JavaScriptCore, without running them. Module
/// scripts and scripts of other types are not parsed: a classic parse would refuse `import` and `export`.
enum FeaturePreviewScripts {
    /// A script that does not parse: the file it is in, relative to the folder the check was given, the line in that file, and
    /// the parser's message.
    struct Problem: Equatable, Sendable {
        var file: String
        var line: Int
        var message: String

        var text: String { "\(file) line \(line): \(message)" }
    }

    /// The scripts of `files` (relative path → text, as an assistant returned them) that do not parse, in page order.
    static func problems(in files: [(path: String, content: String)]) -> [Problem] {
        let byPath = Dictionary(files.map { ($0.path, $0.content) }, uniquingKeysWith: { first, _ in first })
        return problems(pages: files.filter { isPage($0.path) }, read: { byPath[$0] })
    }

    /// The scripts of the HTML pages in `folder` and below that do not parse, with paths relative to `base`. A result is kept
    /// while no file of the folder changed, so the panel can ask on every redraw.
    static func problems(inFolder folder: URL, base: URL) -> [Problem] {
        let files = listing(folder)
        let signature = files.map { "\($0.path)|\($0.modified)|\($0.size)" }.joined(separator: "\n")
        let key = folder.standardizedFileURL.path + "\n" + base.standardizedFileURL.path
        if let cached = cache.withLock({ $0[key] }), cached.signature == signature { return cached.problems }
        let prefix = relative(folder, to: base)
        let pages = files.filter { isPage($0.path) && $0.size <= maxFileSize }.compactMap { page in
            (try? String(contentsOf: folder.appendingPathComponent(page.path), encoding: .utf8)).map { (page.path, $0) }
        }
        let found = problems(pages: pages, read: { path in
            guard files.contains(where: { $0.path == path && $0.size <= maxFileSize }) else { return nil }
            return try? String(contentsOf: folder.appendingPathComponent(path), encoding: .utf8)
        }).map { Problem(file: prefix + $0.file, line: $0.line, message: $0.message) }
        cache.withLock { $0[key] = (signature, found) }
        return found
    }

    // MARK: Pages and their scripts

    /// A script a page runs: inline (its text, the page line it starts on) or a local file it loads.
    private enum Script {
        case inline(String, line: Int)
        case file(String)
    }

    private static let maxFileSize = 4_000_000
    private static let maxPages = 60
    private static let scriptPattern = try? NSRegularExpression(pattern: #"<script\b([^>]*)>([\s\S]*?)</script\s*>"#, options: [.caseInsensitive])
    private static let srcPattern = try? NSRegularExpression(pattern: #"\bsrc\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#, options: [.caseInsensitive])
    private static let typePattern = try? NSRegularExpression(pattern: #"\btype\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#, options: [.caseInsensitive])
    /// The types a browser runs as a classic script; none is the default.
    private static let classicTypes: Set<String> = ["", "text/javascript", "application/javascript", "application/x-javascript",
                                                     "text/ecmascript", "application/ecmascript"]

    private static func isPage(_ path: String) -> Bool { ["html", "htm"].contains((path as NSString).pathExtension.lowercased()) }

    private static func problems(pages: [(path: String, content: String)], read: (String) -> String?) -> [Problem] {
        guard let context = JSContext() else { return [] }
        var found: [Problem] = []
        var parsedFiles: Set<String> = []
        for page in pages.prefix(maxPages) {
            for script in scripts(of: page.content) {
                if let problem = problem(of: script, on: page.path, parsedFiles: &parsedFiles, read: read, in: context) {
                    found.append(problem)
                }
            }
        }
        return found
    }

    /// The problem of one script of `page`; a file several pages load is parsed once.
    private static func problem(of script: Script, on page: String, parsedFiles: inout Set<String>,
                                read: (String) -> String?, in context: JSContext) -> Problem? {
        switch script {
        case .inline(let source, let line):
            return syntaxProblem(source, file: page, firstLine: line, in: context)
        case .file(let src):
            guard let path = resolve(src, from: page), parsedFiles.insert(path).inserted, let source = read(path) else { return nil }
            return syntaxProblem(source, file: path, firstLine: 1, in: context)
        }
    }

    private static func scripts(of html: String) -> [Script] {
        guard let scriptPattern else { return [] }
        let text = html as NSString
        return scriptPattern.matches(in: html, range: NSRange(location: 0, length: text.length)).compactMap { match in
            let attributes = text.substring(with: match.range(at: 1))
            let type = attribute(typePattern, in: attributes)?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
            guard classicTypes.contains(type) else { return nil }
            if let src = attribute(srcPattern, in: attributes) { return .file(src) }
            let body = match.range(at: 2)
            let source = text.substring(with: body)
            guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let line = text.substring(to: body.location).reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
            return .inline(source, line: line)
        }
    }

    private static func attribute(_ pattern: NSRegularExpression?, in attributes: String) -> String? {
        let text = attributes as NSString
        guard let match = pattern?.firstMatch(in: attributes, range: NSRange(location: 0, length: text.length)) else { return nil }
        for group in 1...3 where match.range(at: group).location != NSNotFound { return text.substring(with: match.range(at: group)) }
        return nil
    }

    /// The path of a local script relative to the folder of the pages, or nil for a URL, an absolute path or a path that leaves it.
    private static func resolve(_ src: String, from page: String) -> String? {
        var target = src.trimmingCharacters(in: .whitespaces)
        if let cut = target.firstIndex(where: { $0 == "?" || $0 == "#" }) { target = String(target[..<cut]) }
        target = target.removingPercentEncoding ?? target
        guard !target.isEmpty, !target.hasPrefix("/"), !target.contains(":") else { return nil }
        var parts = page.split(separator: "/").dropLast().map(String.init)
        for part in target.split(separator: "/").map(String.init) {
            switch part {
            case ".", "": continue
            case "..": guard !parts.isEmpty else { return nil }; parts.removeLast()
            default: parts.append(part)
            }
        }
        return parts.joined(separator: "/")
    }

    // MARK: Parsing

    /// The parser's complaint about `source`, or nil when it parses. Nothing is run.
    private static func syntaxProblem(_ source: String, file: String, firstLine: Int, in context: JSContext) -> Problem? {
        let script = JSStringCreateWithCFString(source as CFString)
        defer { JSStringRelease(script) }
        var exception: JSValueRef?
        guard !JSCheckScriptSyntax(context.jsGlobalContextRef, script, nil, Int32(clamping: firstLine), &exception),
              let exception, let error = JSValue(jsValueRef: exception, in: context) else { return nil }
        let line = error.forProperty("line").flatMap { $0.isNumber ? Int($0.toInt32()) : nil } ?? firstLine
        return Problem(file: file, line: line, message: error.toString() ?? "SyntaxError")
    }

    // MARK: The folder

    private struct Entry { var path: String; var modified: TimeInterval; var size: Int }

    private static let cache = OSAllocatedUnfairLock<[String: (signature: String, problems: [Problem])]>(initialState: [:])

    /// The files of `folder` and below (relative path, modification time, size), hidden ones left out, in path order.
    private static func listing(_ folder: URL) -> [Entry] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let root = folder.standardizedFileURL.path + "/"
        var entries: [Entry] = []
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(root) else { continue }
            entries.append(Entry(path: String(path.dropFirst(root.count)), modified: values.contentModificationDate?.timeIntervalSince1970 ?? 0,
                                 size: values.fileSize ?? 0))
            if entries.count >= 2_000 { break }
        }
        return entries.sorted { $0.path < $1.path }
    }

    private static func relative(_ folder: URL, to base: URL) -> String {
        let path = folder.standardizedFileURL.path, root = base.standardizedFileURL.path
        guard path.hasPrefix(root + "/") else { return "" }
        return String(path.dropFirst(root.count + 1)) + "/"
    }
}
