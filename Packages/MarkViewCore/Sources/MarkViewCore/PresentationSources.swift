import CryptoKit
import Foundation

/// What a presentation may be generated from (interactive-project-presentation, DEC-010): the files version control does not ignore,
/// less the secret-like ones. Everything a generation request holds about the project comes from `digest`, so a file that is left
/// out here is in no request and on no slide. The caller lists the files (version control decides what is ignored) and reads them.
public enum PresentationSources {
    // MARK: Secret-like files

    /// File names that hold credentials whatever their folder.
    static let secretNames: Set<String> = [
        ".npmrc", ".pypirc", ".netrc", ".htpasswd", ".pgpass", ".git-credentials", "credentials", "token.json", "secrets", "secret",
        "id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", "known_hosts", "authorized_keys"
    ]
    /// Extensions of key stores, certificates with keys and credential files.
    static let secretExtensions: Set<String> = [
        "pem", "key", "p12", "pfx", "jks", "keystore", "ppk", "p8", "der", "kdbx", "mobileprovision", "tfvars", "tfstate", "secret",
        "secrets", "gpg", "asc", "ovpn"
    ]
    /// Folders whose whole content is credentials or MarkView's own local data.
    static let secretFolders: Set<String> = [".ssh", ".aws", ".gnupg", ".azure", ".kube", ".docker", "secrets", ".secrets"]
    /// Words that mark a settings or data file (not source code) as holding credentials.
    static let secretWords = ["secret", "credential", "password", "passwd", "private_key", "privatekey", "private-key", "apikey",
                              "api_key", "api-key", "service-account", "serviceaccount", "auth_token", "access_token"]
    /// The extensions `secretWords` apply to: settings and data, where a name such as `credentials.json` means the content.
    static let settingsExtensions: Set<String> = ["", "json", "yml", "yaml", "toml", "txt", "ini", "cfg", "conf", "plist", "xml",
                                                  "properties", "env", "csv", "pub"]

    /// Whether the file at `path` (relative to the project) looks like it holds keys, tokens or credentials, by its name and place.
    public static func isSecretLike(_ path: String) -> Bool {
        let parts = path.lowercased().split(separator: "/").map(String.init)
        guard let name = parts.last else { return true }
        if parts.dropLast().contains(where: { secretFolders.contains($0) }) { return true }
        // `.env`, `.env.local`, `production.env`, `.envrc`.
        if name == ".env" || name.hasPrefix(".env.") || name == ".envrc" || name.hasSuffix(".env") { return true }
        if secretNames.contains(name) || secretNames.contains(where: { name.hasPrefix($0 + ".") }) { return true }
        let ext = (name as NSString).pathExtension
        if secretExtensions.contains(ext) { return true }
        return settingsExtensions.contains(ext) && secretWords.contains { name.contains($0) }
    }

    /// Whether a file's text holds a private key or looks like a credentials store, whatever the file is called.
    public static func holdsSecret(_ text: String) -> Bool {
        text.contains("PRIVATE KEY-----") || text.contains("-----BEGIN PGP PRIVATE") || text.contains("\"private_key\":")
    }

    // MARK: What a file is

    public enum FileKind: Sendable { case document, manifest, code, image, video, other }

    static let documentExtensions: Set<String> = ["md", "markdown", "mdx", "txt", "rst", "adoc"]
    static let manifestNames: Set<String> = ["package.json", "package.swift", "pyproject.toml", "cargo.toml", "go.mod", "pom.xml",
                                             "build.gradle", "build.gradle.kts", "gemfile", "composer.json", "makefile", "dockerfile",
                                             "docker-compose.yml", "requirements.txt", "setup.py"]
    static let codeExtensions: Set<String> = [
        "swift", "m", "mm", "h", "c", "cc", "cpp", "hpp", "cs", "java", "kt", "kts", "scala", "go", "rs", "py", "rb", "php", "js", "jsx",
        "mjs", "cjs", "ts", "tsx", "vue", "svelte", "dart", "ex", "exs", "erl", "hs", "lua", "sh", "bash", "zsh", "sql", "graphql",
        "proto", "html", "css", "scss", "yaml", "yml", "toml", "tf"
    ]
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff"]
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]
    /// Folders of dependencies, build output and MarkView's own data: never part of a tour, also in a project without version control.
    static let skippedFolders: Set<String> = [
        ".git", ProjectPaths.localFolderName, ProjectPaths.insightFolderName, "node_modules", ".build", "build", "dist", "out", "target",
        "vendor", "Pods", "DerivedData", ".next", ".nuxt", ".venv", "venv", "__pycache__", ".gradle", ".idea", ".vscode", "coverage"
    ]

    public static func kind(of path: String) -> FileKind {
        let name = (path as NSString).lastPathComponent.lowercased()
        let ext = (name as NSString).pathExtension
        if manifestNames.contains(name) { return .manifest }
        if documentExtensions.contains(ext) || name.hasPrefix("readme") { return .document }
        if imageExtensions.contains(ext) { return .image }
        if videoExtensions.contains(ext) { return .video }
        if name.hasSuffix(".min.js") || name.hasSuffix(".min.css") || name.hasSuffix(".bundle.js") || name.hasSuffix(".lock")
            || name == "package-lock.json" { return .other }
        return codeExtensions.contains(ext) ? .code : .other
    }

    /// The files a presentation may use, out of the files version control lists: no secret-like file and nothing under a skipped folder.
    public static func usable(_ paths: [String]) -> [String] {
        paths.filter { path in
            !isSecretLike(path) && !path.split(separator: "/").dropLast().contains { skippedFolders.contains(String($0)) }
        }.sorted()
    }

    // MARK: The digest sent with a request

    public struct MediaFile: Equatable, Sendable {
        public let path: String
        public let isVideo: Bool
    }

    /// What one generation request says about the project.
    public struct Digest: Equatable, Sendable {
        /// The text put into the prompt: the file list, the media list and the content of the chosen files.
        public let text: String
        /// The files whose content is in `text`, with the content that was read.
        public let included: [String: String]
        /// The project's images and videos a slide may show.
        public let media: [MediaFile]
    }

    public struct Limits: Sendable {
        /// Characters of file content in one request.
        public var total = 110_000
        public var perDocument = 9_000
        public var perCodeFile = 3_500
        /// Lines of the file list.
        public var listed = 400
        public var media = 40
        /// Files read while choosing what is relevant.
        public var considered = 1_500

        public init() {}
    }

    /// Builds the digest for an overview (`topic` nil) or for the deck of a topic. `paths` are the files version control lists; `read`
    /// returns a file's text, or nil for a file that is binary, too large or unreadable.
    public static func digest(paths: [String], topic: String?, limits: Limits = Limits(), read: (String) -> String?) -> Digest {
        let files = usable(paths)
        let media = files.compactMap { path -> MediaFile? in
            switch kind(of: path) {
            case .image: return MediaFile(path: path, isVideo: false)
            case .video: return MediaFile(path: path, isVideo: true)
            default: return nil
            }
        }
        let readable = files.filter { [.document, .manifest, .code].contains(kind(of: $0)) }
        var texts: [String: String] = [:]
        for path in ordered(readable).prefix(limits.considered) {
            guard let text = read(path), !holdsSecret(text) else { continue }
            texts[path] = text
        }
        let ranked = rank(Array(texts.keys), texts: texts, topic: topic)
        var included: [String: String] = [:]
        var body = ""
        var left = limits.total
        for path in ranked {
            guard left > 400, let text = texts[path] else { break }
            let share = min(left, kind(of: path) == .code ? limits.perCodeFile : limits.perDocument)
            let part = String(text.prefix(share))
            included[path] = text
            body += "\n=== \(path)\(part.count < text.count ? " (beginning)" : "") ===\n\(part)\n"
            left -= part.count
        }
        let listed = files.filter { texts[$0] != nil || kind(of: $0) == .other }.prefix(limits.listed)
        var text = "PROJECT FILES (\(files.count) files; the first \(listed.count) are listed)\n" + listed.joined(separator: "\n") + "\n"
        let offered = Array(media.prefix(limits.media))
        if !offered.isEmpty {
            text += "\nPROJECT MEDIA (existing images and videos a slide may show, by this exact path)\n"
                + offered.map { "\($0.isVideo ? "video" : "image"): \($0.path)" }.joined(separator: "\n") + "\n"
        }
        text += "\nFILE CONTENTS\n" + body
        return Digest(text: text, included: included, media: offered)
    }

    /// Documents first (the project's own introduction before the rest), then manifests, then code; shallow paths before deep ones.
    private static func ordered(_ paths: [String]) -> [String] {
        func weight(_ path: String) -> Int {
            let depth = path.split(separator: "/").count
            switch kind(of: path) {
            case .document: return ((path as NSString).lastPathComponent.lowercased().hasPrefix("readme") ? 0 : 100) + depth
            case .manifest: return 200 + depth
            default: return 300 + depth
            }
        }
        return paths.sorted { (weight($0), $0) < (weight($1), $1) }
    }

    /// The order files go into a request. For an overview: the reading order. For a topic: the files that speak of the topic most,
    /// by their path and their text, with the project's introduction kept first for context.
    private static func rank(_ paths: [String], texts: [String: String], topic: String?) -> [String] {
        let reading = ordered(paths)
        guard let topic, !PresentationTopics.key(topic).isEmpty else { return reading }
        let words = PresentationTopics.key(topic).split(separator: " ").map(String.init).filter { $0.count > 2 }
        let phrase = PresentationTopics.key(topic)
        func score(_ path: String) -> Int {
            let lowerPath = path.lowercased()
            let text = (texts[path] ?? "").lowercased()
            var total = text.components(separatedBy: phrase).count - 1
            total *= 4
            for word in words {
                if lowerPath.contains(word) { total += 12 }
                total += min(text.components(separatedBy: word).count - 1, 20)
            }
            return total
        }
        let scores = Dictionary(uniqueKeysWithValues: reading.map { ($0, score($0)) })
        // Keep the project's primary introduction plus up to one shallow overview document so topic decks can explain how the
        // topic connects to the rest of the project before diving into topic-specific code.
        var introCount = min(1, reading.count)
        if reading.count > 1, kind(of: reading[1]) == .document, reading[1].split(separator: "/").count <= 2 {
            introCount = 2
        }
        let introduction = reading.prefix(introCount)
        let remaining = reading.dropFirst(introCount)
        let relevant = remaining.filter { (scores[$0] ?? 0) > 0 }.sorted { (scores[$0] ?? 0) > (scores[$1] ?? 0) }
        let rest = remaining.filter { (scores[$0] ?? 0) == 0 }
        return Array(introduction) + relevant + rest
    }

    // MARK: Staleness

    /// What identifies a file's content at the time a deck was generated.
    public static func fingerprint(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The recorded sources that changed or are gone: a deck with any of them is stale (DEC-005). `read` is the same reader as for
    /// the digest.
    public static func changed(_ sources: [DeckSource], read: (String) -> String?) -> [String] {
        sources.filter { source in read(source.path).map(fingerprint) != source.fingerprint }.map(\.path)
    }
}
