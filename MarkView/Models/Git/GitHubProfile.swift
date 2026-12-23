import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The GitHub CLI configuration an open folder belongs to. People who work under more than one
/// GitHub account give each one its own `GH_CONFIG_DIR`, and their shell switches between them
/// per directory. A window has no shell, so the folder's configuration is resolved here and
/// passed to every `gh` it starts; otherwise the Git tab would speak as the default account,
/// which may not even see the repository.
enum GitHubProfile {
    /// A folder names its profile in this file, as the shell helper reads it.
    static let markerFile = ".ghprofile"
    /// Profiles live in `~/.config/gh-profiles/<name>/`, each a `GH_CONFIG_DIR` of its own.
    static func profilesRoot(home: URL = SSHHostAliases.defaultHome) -> URL {
        home.appendingPathComponent(".config/gh-profiles", isDirectory: true)
    }

    /// Where `gh` reads its configuration for a folder, and what the choice was made from.
    struct Resolved: Sendable {
        /// nil: `gh` keeps its own default (`~/.config/gh`).
        var directory: URL?
        var token: String?
        var sshCommand: String?
        /// Profile name, when a `.ghprofile` chose it.
        var name: String?
        /// Short description for the settings pane.
        var source: String
    }

    static func resolve(root: URL?, home: URL = SSHHostAliases.defaultHome, settings: Settings = .standard) -> Resolved {
        let setting = settings.value(Setting.gitHubConfigDirectory)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !setting.isEmpty {
            let directory = URL(fileURLWithPath: expandTilde(setting, home: home))
            return Resolved(directory: directory, source: "Settings")
        }
        guard let root, let name = profileName(near: root) else {
            return Resolved(source: "Default (gh)")
        }
        let directory = profilesRoot(home: home).appendingPathComponent(name, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return Resolved(name: name, source: "Default (gh) — no profile “\(name)”")
        }
        let values = environmentFile(directory.appendingPathComponent("profile.env"))
        let key = values["GHP_SSH_KEY"].map { expandTilde($0, home: home) }
        return Resolved(directory: directory,
                        token: values["GHP_TOKEN"],
                        sshCommand: key.map { "ssh -i \($0) -o IdentitiesOnly=yes" },
                        name: name,
                        source: "\(markerFile): \(name)")
    }

    /// Apply a folder's configuration to the environment of a `gh` or `git` run. A profile
    /// replaces an inherited token: the token of another account would override it.
    static func apply(to environment: inout [String: String], root: URL, home: URL = SSHHostAliases.defaultHome, settings: Settings = .standard) {
        let resolved = resolve(root: root, home: home, settings: settings)
        guard let directory = resolved.directory else { return }
        environment["GH_CONFIG_DIR"] = directory.path
        if let token = resolved.token { environment["GITHUB_TOKEN"] = token } else { environment["GITHUB_TOKEN"] = nil }
        if let command = resolved.sshCommand { environment["GIT_SSH_COMMAND"] = command }
    }

    /// The profile named by the nearest `.ghprofile` at or above `root`.
    private static func profileName(near root: URL) -> String? {
        var directory = root.standardizedFileURL
        while directory.path != "/" {
            let marker = directory.appendingPathComponent(markerFile)
            if let text = try? String(contentsOf: marker, encoding: .utf8) { return profileName(inMarker: text) }
            let parent = directory.deletingLastPathComponent().standardizedFileURL
            guard parent != directory else { break }
            directory = parent
        }
        return nil
    }

    /// The name a `.ghprofile` holds: its first line that is not blank or a comment.
    private static func profileName(inMarker text: String) -> String? {
        let name = text.split(separator: "\n")
            .map { line -> String in
                let body = line.firstIndex(of: "#").map { String(line[line.startIndex..<$0]) } ?? String(line)
                return body.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .first { !$0.isEmpty }
        // A profile is a directory name; anything with a separator is not one.
        guard let name, !name.contains("/") else { return nil }
        return name
    }

    /// A leading `~` stands for the home directory, as it does in a shell.
    private static func expandTilde(_ path: String, home: URL) -> String {
        guard path == "~" || path.hasPrefix("~/") else { return path }
        return home.appendingPathComponent(String(path.dropFirst(1))).path
    }

    /// `KEY=value` lines of a profile's `profile.env`, without quotes and `export`.
    private static func environmentFile(_ url: URL) -> [String: String] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var values: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard let (key, value) = assignment(in: String(line)) else { continue }
            values[key] = value
        }
        return values
    }

    /// The key and value one line assigns; nil for a comment or a line without both.
    private static func assignment(in rawLine: String) -> (key: String, value: String)? {
        var line = rawLine.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("#") { return nil }
        if line.hasPrefix("export ") { line = String(line.dropFirst("export ".count)) }
        guard let equals = line.firstIndex(of: "="), equals > line.startIndex else { return nil }
        let key = String(line[line.startIndex..<equals]).trimmingCharacters(in: .whitespaces)
        let written = String(line[line.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
        guard let value = unquoted(written), !key.isEmpty, !value.isEmpty else { return nil }
        return (key, value)
    }

    /// The value without its quotes or trailing comment; nil when a quote is never closed.
    private static func unquoted(_ value: String) -> String? {
        if let quote = value.first, quote == "\"" || quote == "'" {
            // A quoted value ends at its closing quote; anything after it is a comment.
            let body = value.dropFirst()
            guard let end = body.firstIndex(of: quote) else { return nil }
            return String(body[body.startIndex..<end])
        }
        guard let comment = value.firstIndex(of: "#") else { return value }
        return String(value[value.startIndex..<comment]).trimmingCharacters(in: .whitespaces)
    }
}
