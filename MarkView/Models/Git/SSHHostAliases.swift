import Foundation
import os
import Darwin

/// Host aliases of the person's SSH configuration. A Git remote may name an alias rather than
/// a real host (`git@my-github:owner/name.git`, with `HostName github.com` in `~/.ssh/config`),
/// and such a remote still points at GitHub. Reading the configuration keeps that recognition
/// out of a subprocess: it happens while a window loads its Git state.
enum SSHHostAliases {
    /// One `HostName` with the `Host` patterns it belongs to.
    private struct Entry: Sendable {
        let patterns: [String]
        let hostName: String
    }

    /// The person's home directory. A checker passes one of its own.
    static var defaultHome: URL { FileManager.default.homeDirectoryForCurrentUser }

    /// Configuration files, in the order ssh reads them.
    private static func roots(home: URL) -> [URL] {
        [home.appendingPathComponent(".ssh/config"), URL(fileURLWithPath: "/etc/ssh/ssh_config")]
    }
    /// Files `Include` may reach, and how deep it may nest; a broken configuration cannot
    /// turn into an endless walk.
    private static let fileLimit = 64
    private static let depthLimit = 8

    /// Parsed entries with the files they came from and the modification dates seen then.
    private static let cache = OSAllocatedUnfairLock(initialState: Optional<(signature: String, files: [URL], entries: [Entry])>.none)

    /// The host an alias stands for, or `host` itself when no `Host` block matches it.
    static func resolve(_ host: String, home: URL = defaultHome) -> String {
        guard !host.isEmpty else { return host }
        for entry in entries(home: home) where matches(host, entry.patterns) {
            // ssh keeps the first HostName it finds, and %h is the host as given.
            return entry.hostName.replacingOccurrences(of: "%h", with: host)
        }
        return host
    }

    /// True when ssh would apply a `Host` line's patterns to this host: at least one positive
    /// pattern matches and no negated one does.
    private static func matches(_ host: String, _ patterns: [String]) -> Bool {
        var matched = false
        for pattern in patterns {
            if pattern.hasPrefix("!") {
                if fnmatch(String(pattern.dropFirst()), host, 0) == 0 { return false }
            } else if fnmatch(pattern, host, 0) == 0 {
                matched = true
            }
        }
        return matched
    }

    private static func entries(home: URL) -> [Entry] {
        cache.withLock { cache in
            // Unchanged configurations are re-checked, not re-read.
            if let previous = cache, previous.signature == signature(of: previous.files, home: home) { return previous.entries }
            var reading = Reading(home: home)
            for root in roots(home: home) { reading.read(root, depth: 0) }
            cache = (signature(of: reading.files, home: home), reading.files, reading.entries)
            return reading.entries
        }
    }

    private static func signature(of files: [URL], home: URL) -> String {
        // The roots are always part of the signature, files only once they were read: a
        // configuration created after the first lookup has to be noticed too.
        let all = roots(home: home) + files.filter { file in !roots(home: home).contains { $0.path == file.path } }
        return all.map { "\($0.path)@\(modified($0))" }.joined(separator: "|")
    }

    private static func modified(_ url: URL) -> TimeInterval {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
    }

    /// One pass over the configuration and everything it includes: the files read so far and the entries found in them.
    private struct Reading {
        let home: URL
        var files: [URL] = []
        var entries: [Entry] = []
        /// The patterns of the `Host` line a `HostName` belongs to; each file starts with none.
        private var patterns: [String] = []

        init(home: URL) { self.home = home }

        mutating func read(_ url: URL, depth: Int) {
            let path = url.standardizedFileURL.path
            guard depth <= depthLimit, files.count < fileLimit, !files.contains(where: { $0.path == path }) else { return }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
            files.append(url.standardizedFileURL)
            let outer = patterns
            patterns = []
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                apply(String(line), from: url, depth: depth)
            }
            patterns = outer
        }

        private mutating func apply(_ line: String, from url: URL, depth: Int) {
            guard let directive = SSHHostAliases.directive(in: line) else { return }
            switch directive.keyword {
            case "host":
                patterns = directive.values
            case "match":
                // A Match block depends on the connection being made; none of its HostName
                // values can be claimed here, so the block is skipped.
                patterns = []
            case "hostname":
                addHostName(directive.values.first)
            case "include":
                include(directive.values, from: url, depth: depth)
            default:
                break
            }
        }

        private mutating func addHostName(_ name: String?) {
            guard !patterns.isEmpty, let name else { return }
            entries.append(Entry(patterns: patterns, hostName: name))
        }

        private mutating func include(_ values: [String], from parent: URL, depth: Int) {
            for value in values {
                for included in SSHHostAliases.expand(value, home: home, relativeTo: parent) {
                    read(included, depth: depth + 1)
                }
            }
        }
    }

    /// The keyword (lowercased) and values of one configuration line; nil for a comment, a blank line or a bare keyword.
    private static func directive(in rawLine: String) -> (keyword: String, values: [String])? {
        var line = rawLine
        if let comment = line.firstIndex(of: "#") { line = String(line[line.startIndex..<comment]) }
        let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" })
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
        guard let keyword = tokens.first?.lowercased(), tokens.count > 1 else { return nil }
        return (keyword, Array(tokens.dropFirst()))
    }

    /// Files an `Include` value names. Relative paths are read from `~/.ssh` (from `/etc/ssh`
    /// for the system-wide file), and a pattern is matched against the directory it names.
    private static func expand(_ value: String, home: URL, relativeTo parent: URL) -> [URL] {
        var path = value
        if path == "~" || path.hasPrefix("~/") { path = home.appendingPathComponent(String(path.dropFirst(1))).path }
        if !path.hasPrefix("/") {
            let base = parent.path.hasPrefix("/etc/ssh") ? URL(fileURLWithPath: "/etc/ssh") : home.appendingPathComponent(".ssh")
            path = base.appendingPathComponent(path).path
        }
        guard path.contains("*") || path.contains("?") || path.contains("[") else { return [URL(fileURLWithPath: path)] }
        let directory = (path as NSString).deletingLastPathComponent
        let pattern = (path as NSString).lastPathComponent
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
        return names.filter { fnmatch(pattern, $0, 0) == 0 }.sorted()
            .map { URL(fileURLWithPath: directory).appendingPathComponent($0) }
    }
}
