import Foundation

/// What the sources of the app say about the variables it reads (REQ-007).
extension StudioConnections {
    struct SourceScan {
        var referenced = Set<String>()
        /// Quoted names of URL variables (`urlEnv: "API_URL"`): a registry that reads them through `process.env[name]`.
        var literalURLVariables = Set<String>()
        var defaults: [String: (value: String, file: String)] = [:]
        var firstSeen: [String: String] = [:]
        var disclosures: [String] = []
    }

    private static let referencePatterns: [NSRegularExpression] = [
        #"process\.env\.([A-Z_][A-Z0-9_]*)"#, #"process\.env\[\s*["'`]([A-Z_][A-Z0-9_]*)["'`]\s*\]"#, #"import\.meta\.env\.([A-Z_][A-Z0-9_]*)"#,
        #"\bDeno\.env\.get\(\s*["']([A-Z_][A-Z0-9_]*)["']"#, #"\bBun\.env\.([A-Z_][A-Z0-9_]*)"#,
        #"os\.environ(?:\.get)?\s*[\[(]\s*["']([A-Z_][A-Z0-9_]*)["']"#, #"os\.getenv\(\s*["']([A-Z_][A-Z0-9_]*)["']"#,
        #"\bENV(?:\.fetch)?\s*[\[(]\s*["']([A-Z_][A-Z0-9_]*)["']"#, #"\bgetenv\(\s*["']([A-Z_][A-Z0-9_]*)["']"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }
    private static let literalPattern = try? NSRegularExpression(pattern: #"["'`]([A-Z][A-Z0-9_]*_(?:URL|URI|ENDPOINT|ORIGIN))["'`]"#)
    private static let urlPattern = try? NSRegularExpression(pattern: #"["'`](https?://[^"'`\s$]+)["'`]"#)
    private static let overridePattern = try? NSRegularExpression(
        pattern: #"(dotenv[^\n]{0,80}override\s*:\s*true|override\s*:\s*true[^\n]{0,80}dotenv|Dotenv\.overload|load_dotenv\([^)]*override\s*=\s*True)"#)

    static func scanSources(in folders: [URL], root: URL) -> SourceScan {
        var scan = SourceScan()
        var files = 0
        for folder in folders {
            guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                                                                  options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in enumerator {
                if skippedFolders.contains(url.lastPathComponent) { enumerator.skipDescendants(); continue }
                guard sourceExtensions.contains(url.pathExtension.lowercased()),
                      let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= maxFileSize,
                      !url.lastPathComponent.contains(".test."), !url.lastPathComponent.contains(".spec."),
                      !url.pathComponents.contains("__tests__"),
                      let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                files += 1
                if files > maxFiles { return scan }
                scanFile(text, file: relative(url, root), into: &scan)
            }
        }
        return scan
    }

    static func scanFile(_ text: String, file: String, into scan: inout SourceScan) {
        let lines = text.components(separatedBy: "\n")
        for (index, line) in lines.enumerated() where line.count < 4_000 {
            var found: [String] = []
            for pattern in referencePatterns { found += captured(pattern, in: line) }
            let literals = captured(literalPattern, in: line)
            scan.referenced.formUnion(found)
            scan.literalURLVariables.formUnion(literals)
            for name in found + literals where scan.firstSeen[name] == nil { scan.firstSeen[name] = "\(file):\(index + 1)" }
            for name in Set(found + literals) where isURLVariable(name) && scan.defaults[name] == nil {
                scan.defaults[name] = defaultURL(from: index, in: lines, file: file)
            }
            noteEnvOverride(line, at: "\(file):\(index + 1)", into: &scan)
        }
    }

    /// The first capture group of every match of `regex` in `line`.
    private static func captured(_ regex: NSRegularExpression?, in line: String) -> [String] {
        guard let regex else { return [] }
        let range = NSRange(line.startIndex..., in: line)
        return regex.matches(in: line, range: range).compactMap { Range($0.range(at: 1), in: line).map { String(line[$0]) } }
    }

    /// A URL variable's default: an http literal on the line of its use or within five lines after it.
    private static func defaultURL(from index: Int, in lines: [String], file: String) -> (value: String, file: String)? {
        for offset in 0...5 where index + offset < lines.count {
            if let url = captured(urlPattern, in: lines[index + offset]).first { return (url, "\(file):\(index + offset + 1)") }
        }
        return nil
    }

    private static func noteEnvOverride(_ line: String, at place: String, into scan: inout SourceScan) {
        guard let overridePattern, overridePattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil else { return }
        let note = "\(place) loads env files over the process environment, so simulated connections may not apply there."
        if !scan.disclosures.contains(note) { scan.disclosures.append(note) }
    }
}
