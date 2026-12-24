import Foundation
import Darwin

/// Resolve terminal text at the native boundary. File IO and process inspection run off-main.
enum TerminalLink: Equatable {
    case web(URL)
    case file(URL, line: Int?)

    static func resolve(_ text: String, directory: URL) -> TerminalLink? {
        guard !text.isEmpty, text.utf8.count <= 8192,
              !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        let scheme = URLComponents(string: text)?.scheme?.lowercased()
        switch scheme {
        case "http", "https":
            guard let url = URL(string: text), let host = url.host, !host.isEmpty else { return nil }
            return .web(url)
        case "file":
            guard let location = fileSchemeLocation(text) else { return nil }
            return existingFile(location.path, line: location.line, directory: directory)
        default:
            return text.contains("://") ? nil : existingFile(text, line: nil, directory: directory)
        }
    }

    /// The path and `#L<line>` of a `file://` address on this Mac.
    private static func fileSchemeLocation(_ text: String) -> (path: String, line: Int?)? {
        guard let url = URL(string: text), url.isFileURL,
              url.host == nil || url.host == "" || url.host == "localhost" else { return nil }
        let line = url.fragment.flatMap { $0.hasPrefix("L") ? Int($0.dropFirst()) : nil }
        return (url.path, line)
    }

    private static func existingFile(_ path: String, line: Int?, directory: URL) -> TerminalLink? {
        // Prefer an actual filename containing a colon over interpreting it as a line suffix.
        let literal = fileURL(path, in: directory)
        if isFile(literal) { return .file(literal, line: line.flatMap { $0 > 0 ? $0 : nil }) }
        let location = splittingLineSuffix(path)
        let url = fileURL(location.path, in: directory)
        return isFile(url) ? .file(url, line: location.line ?? line) : nil
    }

    /// `path:12`, `path:12:3` or `path#L12` without its suffix, and the line it names.
    private static func splittingLineSuffix(_ path: String) -> (path: String, line: Int?) {
        if let suffix = path.range(of: #":[1-9]\d*(?::[1-9]\d*)?$"#, options: .regularExpression) {
            return (String(path[..<suffix.lowerBound]), Int(path[suffix].dropFirst().split(separator: ":")[0]))
        }
        if let fragment = path.range(of: #"#L[1-9]\d*$"#, options: .regularExpression) {
            return (String(path[..<fragment.lowerBound]), Int(path[fragment].dropFirst(2)))
        }
        return (path, nil)
    }

    private static func fileURL(_ path: String, in directory: URL) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        return (expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded)
                : directory.appendingPathComponent(expanded)).standardizedFileURL
    }

    private static func isFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    /// The foreground TUI's cwd, then the shell's cwd (after `cd`), then the launch folder.
    static func workingDirectory(foregroundPID: pid_t, shellPID: pid_t, fallback: URL) -> URL {
        for pid in [foregroundPID, shellPID] where pid > 0 {
            var info = proc_vnodepathinfo()
            let count = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, Int32(MemoryLayout.size(ofValue: info)))
            guard count == MemoryLayout.size(ofValue: info) else { continue }
            let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) {
                String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
            }
            if path.hasPrefix("/") { return URL(fileURLWithPath: path, isDirectory: true) }
        }
        return fallback
    }
}
