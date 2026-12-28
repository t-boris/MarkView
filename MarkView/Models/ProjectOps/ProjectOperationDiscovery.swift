import CryptoKit
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Native file selection is the security boundary for discovery. The assistant receives
/// excerpts, not a readable folder, so every backend sees the same bounded inputs.
enum ProjectOperationDiscovery {
    struct InputFile {
        var location: String
        var text: String
        var external: Bool
        var url: URL
    }

    struct Inputs {
        var files: [InputFile]
        var grantedFolders: [String]
        var rejectedReferences: [String]
        var signature: String

        func prompt(limit: Int = 180_000) -> String {
            var remaining = limit
            var chunks: [String] = []
            // Build definitions first, so the overall limit never drops them.
            let ordered = files.filter { ProjectOperationDiscovery.isBuildDefinition($0.location) }
                + files.filter { !ProjectOperationDiscovery.isBuildDefinition($0.location) }
            for file in ordered {
                let header = "\n[FILE \(file.location)]\n"
                if remaining < header.utf8.count + 100 { break }
                let cap = ProjectOperationDiscovery.isBuildDefinition(file.location) ? 40_000 : 12_000
                let excerpt = String(file.text.prefix(min(remaining - header.utf8.count, cap)))
                chunks.append(header + excerpt)
                remaining -= header.utf8.count + excerpt.utf8.count
            }
            return chunks.joined(separator: "\n")
        }
    }

    /// Files that define targets (Makefile, justfile, package.json, workflows): excerpts of other
    /// files are clipped sooner, since a cut-off target list left operations undetermined.
    static func isBuildDefinition(_ location: String) -> Bool {
        let name = (location as NSString).lastPathComponent.lowercased()
        return ["makefile", "justfile", "package.json", "taskfile.yml", "taskfile.yaml", "procfile", "pom.xml", "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts", "cargo.toml", "pyproject.toml", "package.swift", "gemfile", "rakefile", "go.mod", "composer.json", "deno.json", "deno.jsonc", "bun.lock", "cmakelists.txt", "meson.build", "build.xml", "build.toml", "build.zig", "mix.exs", "pubspec.yaml", "flake.nix", "shell.nix", "earthfile"].contains(name)
            || ["csproj", "fsproj", "sln", "slnx"].contains((name as NSString).pathExtension)
            || location.contains(".github/workflows/")
    }

    private static let deniedNames: Set<String> = [
        ".ssh", ".aws", ".gnupg", ".kube", ".docker", ".netrc", ".npmrc", ".env",
    ]
    private static let deniedExtensions: Set<String> = ["pem", "key"]
    private static let ignoredFolders: Set<String> = [
        ".git", ProjectPaths.localFolderName, "node_modules", "vendor", ".build", "build", "dist", "DerivedData", ".next",
    ]

    static func scan(root: URL) -> Inputs {
        var scan = Scan(root: canonical(root))
        for url in walk(scan.root, maxFiles: 10_000) {
            let relative = String(url.path.dropFirst(scan.root.path.count + 1))
            if isProjectInput(relative) { scan.read(url) }
        }
        scan.resolveReferences(scan.files, depth: 0)
        return Inputs(files: scan.files, grantedFolders: scan.granted, rejectedReferences: scan.rejected,
                      signature: signature(of: scan.files))
    }

    /// Changes when a project file that discovery read changes; referenced external files are not part of it.
    private static func signature(of files: [InputFile]) -> String {
        let source = files.filter { !$0.external }
            .map { $0.location + ":" + String(SHA256.hash(data: Data($0.text.utf8)).map { String(format: "%02x", $0) }.joined()) }
            .sorted().joined(separator: "\n")
        return SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// What one scan has read so far, and the external folders the project's files led it to.
    private struct Scan {
        let root: URL
        var files: [InputFile] = []
        var granted: [String] = []
        var rejected: [String] = []
        private var externalBytes = 0
        private var externalFiles = 0
        /// Granted folders may overlap (one named folder inside another, or a folder holding the project itself), so the same
        /// file can be reached more than once. Each real file is listed once: callers key their data by file path (BUG-114).
        private var readPaths: Set<String> = []

        init(root: URL) { self.root = root }

        private var externalBudgetSpent: Bool { externalFiles >= 200 || externalBytes >= 2_000_000 }

        /// Reads a file of the project, or of `folder` when it is a granted external one.
        mutating func read(_ url: URL, granted folder: URL? = nil) {
            let resolved = canonical(url)
            let external = folder != nil
            guard !isDenied(resolved), !readPaths.contains(resolved.path), isInside(resolved, folder ?? root),
                  !(external && externalBudgetSpent),
                  let contents = Self.textContents(of: resolved) else { return }
            let (data, text) = contents
            if external {
                guard externalBytes + data.count <= 2_000_000 else { return }
                externalFiles += 1
                externalBytes += data.count
            }
            let location = external ? resolved.path : String(resolved.path.dropFirst(root.path.count + 1))
            readPaths.insert(resolved.path)
            files.append(InputFile(location: location, text: text, external: external, url: resolved))
        }

        /// A small UTF-8 text file's bytes and text; nil for anything else.
        private static func textContents(of url: URL) -> (Data, String)? {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = attributes[.size] as? NSNumber, size.intValue > 0, size.intValue <= 128_000 else { return nil }
            guard let data = try? Data(contentsOf: url), !data.contains(0),
                  let text = String(data: data, encoding: .utf8) else { return nil }
            return (data, text)
        }

        /// Follows the paths the files of `source` name outside the project; one level of further references.
        mutating func resolveReferences(_ source: [InputFile], depth: Int) {
            for file in source {
                for reference in references(in: file.text) { follow(reference, from: file, depth: depth) }
            }
        }

        private mutating func follow(_ reference: String, from file: InputFile, depth: Int) {
            let resolved = canonical(Self.target(of: reference, from: file))
            if isInside(resolved, root) { return }
            guard let folder = grant(resolved, label: file.location + " → " + reference) else { return }
            let before = files.count
            for externalURL in walk(folder, maxFiles: 500) where isExternalInput(externalURL) {
                if externalBudgetSpent { break }
                read(externalURL, granted: folder)
            }
            if depth == 0 { resolveReferences(Array(files.dropFirst(before)), depth: 1) }
        }

        private static func target(of reference: String, from file: InputFile) -> URL {
            if reference.hasPrefix("~/") {
                return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(String(reference.dropFirst(2)))
            } else if reference.hasPrefix("/") {
                return URL(fileURLWithPath: reference)
            }
            return file.url.deletingLastPathComponent().appendingPathComponent(reference)
        }

        /// The folder a referenced path newly grants; nil when it is refused (and noted) or already granted.
        private mutating func grant(_ resolved: URL, label: String) -> URL? {
            if isDenied(resolved) || isBroadRoot(resolved) {
                rejected.append(label + " (restricted location)")
                return nil
            }
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &directory) else {
                rejected.append(label + " (not found)")
                return nil
            }
            let folder = directory.boolValue ? resolved : resolved.deletingLastPathComponent()
            if isDenied(folder) || isBroadRoot(folder) {
                rejected.append(label + " (restricted folder)")
                return nil
            }
            if granted.contains(folder.path) { return nil }
            if granted.count >= 5 {
                rejected.append(label + " (five-folder limit)")
                return nil
            }
            granted.append(folder.path)
            return folder
        }
    }

    private static func isInside(_ url: URL, _ folder: URL) -> Bool {
        ProjectPaths.contains(url, root: folder)
    }

    static func canonical(_ url: URL) -> URL {
        let path = url.standardizedFileURL.path
        var resolved = [CChar](repeating: 0, count: Int(PATH_MAX))
        if realpath(path, &resolved) != nil { return URL(fileURLWithPath: String(cString: resolved)) }
        return url.standardizedFileURL
    }

    private static func isBroadRoot(_ url: URL) -> Bool {
        let path = url.path
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        return path == "/" || path == home || path == "/Users" || path == "/Volumes" || path == "/tmp"
    }

    private static func isDenied(_ url: URL) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let path = url.path
        if path.hasPrefix(home + "/Library/") { return true }
        if path == home + "/.config/gcloud" || path.hasPrefix(home + "/.config/gcloud/") { return true }
        return url.pathComponents.contains { isDeniedName($0.lowercased()) }
    }

    /// Whether a path component names credentials or keys.
    private static func isDeniedName(_ name: String) -> Bool {
        deniedNames.contains(name) || name.hasPrefix(".env.") || name.hasPrefix("id_rsa")
            || name.hasPrefix("id_ed25519") || deniedExtensions.contains((name as NSString).pathExtension)
            || name.contains("keychain")
    }

    private static func walk(_ folder: URL, maxFiles: Int) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                                                              options: [.skipsPackageDescendants]) else { return [] }
        var result: [URL] = []
        for case let url as URL in enumerator {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDenied(url) {
                if isDirectory { enumerator.skipDescendants() }
                continue
            }
            if isDirectory {
                if ignoredFolders.contains(url.lastPathComponent) { enumerator.skipDescendants() }
                continue
            }
            result.append(url)
            if result.count >= maxFiles { break }
        }
        return result
    }

    /// Whether `path` is a file that says how the project is built or deployed (Dockerfile, compose and CI files, platform manifests, Terraform, ...).
    static func isDeploymentHint(_ path: String) -> Bool {
        let lower = path.lowercased()
        let name = (lower as NSString).lastPathComponent
        if isDeploymentFileName(name) || lower.hasPrefix(".github/workflows/") { return true }
        return isDeploymentFolderConfig(lower, name: name)
    }

    /// Whether the file builds or ships the project, by what it declares or by the commands in it: release and
    /// deploy scripts, packaging scripts of package.json, and the configs of CI and hosting services.
    static func shipsSoftware(_ path: String, root: URL) -> Bool {
        let lower = path.lowercased()
        let parts = lower.split(separator: "/").map(String.init)
        guard let name = parts.last, parts.dropLast().allSatisfy({ !notShippedFolders.contains($0) }) else { return false }
        if pipelineFileNames.contains(name) || lower == ".circleci/config.yml" { return true }
        if name == "package.json" { return declaresShippingScript(root.appendingPathComponent(path)) }
        let ext = (name as NSString).pathExtension
        let isShell = ["sh", "bash", "zsh", "ps1"].contains(ext)
        guard isShell || ["py", "rb", "js", "mjs", "cjs", "ts", ""].contains(ext) else { return false }
        let named = name.range(of: #"^(build|release|deploy|publish|ship|package|dist|upload)([-_.]|$)"#,
                               options: .regularExpression) != nil
        if isShell && named { return true }
        guard let handle = try? FileHandle(forReadingFrom: root.appendingPathComponent(path)) else { return false }
        defer { try? handle.close() }
        let text = String(decoding: (try? handle.read(upToCount: 64 * 1024)) ?? Data(), as: UTF8.self)
        // A source file is a script only when it says so itself.
        guard isShell || text.hasPrefix("#!") else { return false }
        return named || withShorthands(text).range(of: shippingCommand, options: .regularExpression) != nil
    }

    /// The script with its own one-line shorthands written out: after `g() { gcloud --quiet "$@"; }` a line that starts
    /// with `g run deploy` is a `gcloud` command, and reads as one.
    static func withShorthands(_ text: String) -> String {
        guard let declaration = try? NSRegularExpression(
            pattern: #"(?m)^\s*(?:function\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*\(\)\s*\{\s*([^;\n{}]+?)\s+"\$@"\s*;?\s*\}"#) else { return text }
        var out = text
        for match in declaration.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let name = Range(match.range(at: 1), in: text), let command = Range(match.range(at: 2), in: text) else { continue }
            let call = #"(?m)^(\s*(?:if\s+|!\s+|sudo\s+|exec\s+)?)"# + NSRegularExpression.escapedPattern(for: String(text[name])) + #"(?=\s)"#
            out = out.replacingOccurrences(of: call, with: "$1" + NSRegularExpression.escapedTemplate(for: String(text[command])),
                                           options: .regularExpression)
        }
        return out
    }

    private static let notShippedFolders: Set<String> = ["test", "tests", "__tests__", "fixtures", "testdata", "examples",
                                                         "vendor", "node_modules", "third_party", "docs"]
    private static let pipelineFileNames: Set<String> = [
        ".gitlab-ci.yml", ".travis.yml", "azure-pipelines.yml", "bitbucket-pipelines.yml", "appveyor.yml", "jenkinsfile",
        "amplify.yml", "wrangler.toml", "wrangler.json", "wrangler.jsonc", "firebase.json", ".goreleaser.yml", ".goreleaser.yaml",
        "goreleaser.yaml", "fastfile", "justfile", "taskfile.yml", "taskfile.yaml", "snapcraft.yaml", "electron-builder.yml",
    ]
    /// A command that builds, packages or publishes, at the start of a line.
    private static let shippingCommand = #"(?m)^\s*(if\s+|!\s+|sudo\s+|exec\s+)?(xcrun\s+)?"#
        + #"(xcodebuild\b.*\b(archive|build)\b|notarytool|hdiutil\s+create|docker\s+(build|buildx|push)|gh\s+release|"#
        + #"(npm|pnpm|yarn|cargo)\s+publish|twine\s+upload|goreleaser|vercel\b|wrangler\s+deploy|fly\s+deploy|"#
        + #"kubectl\s+apply|terraform\s+apply|helm\s+(upgrade|push)|aws\s+s3\s+(sync|cp)|gcloud\b.*\bdeploy|codesign\s)"#

    private static func declaresShippingScript(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let scripts = object["scripts"] as? [String: Any] else { return false }
        return scripts.keys.contains {
            ["build", "deploy", "release", "publish", "dist", "package"].contains(String($0.prefix { $0 != ":" }))
        }
    }

    private static func isDeploymentFileName(_ name: String) -> Bool {
        if ["dockerfile", "containerfile", "docker-compose", "compose."].contains(where: name.hasPrefix) { return true }
        // "Journal.Dockerfile" and "cloudbuild-backup.yaml": the kind of the file is the other end of its name.
        if name.hasSuffix(".dockerfile") || name.hasSuffix(".containerfile") { return true }
        if name.hasPrefix("cloudbuild"), [".yaml", ".yml", ".json"].contains(where: name.hasSuffix) { return true }
        if ["procfile", "fly.toml", "vercel.json", "netlify.toml", "serverless.yml", "serverless.yaml",
            "app.yaml", "render.yaml", "railway.json", "skaffold.yaml", "chart.yaml", "project.yml",
            "info.plist", "buildspec.yml", "nginx.conf", "makefile"].contains(name) { return true }
        return [".tf", ".entitlements", ".xcconfig"].contains(where: name.hasSuffix)
    }

    /// A configuration file inside a folder that is about deployment.
    private static func isDeploymentFolderConfig(_ lower: String, name: String) -> Bool {
        let folders: Set<String> = ["k8s", "kubernetes", "helm", "charts", "deploy", "deployment", "infra", "terraform"]
        return lower.split(separator: "/").contains { folders.contains(String($0)) }
            && [".yml", ".yaml", ".json"].contains(where: name.hasSuffix)
    }

    private static func isProjectInput(_ path: String) -> Bool {
        if isDeploymentHint(path) || isBuildDefinition(path) { return true }
        let name = (path as NSString).lastPathComponent.lowercased()
        if ["package.json", "justfile", "taskfile.yml", "taskfile.yaml", "fastfile"].contains(name)
            || name.hasPrefix("readme") { return true }
        if path.lowercased().hasPrefix("docs/") && ["runbook", "deploy", "install", "operations"].contains(where: name.contains) { return true }
        return name.hasSuffix(".sh") && isScriptLocation(path)
    }

    /// A shell script counts at the project root and in the usual script folders.
    private static func isScriptLocation(_ path: String) -> Bool {
        let components = path.split(separator: "/")
        return components.count == 1 || ["scripts", "bin", "deploy"].contains(String(components.first ?? ""))
    }

    private static func isExternalInput(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()
        return ["md", "sh", "json", "yaml", "yml", "toml", "txt"].contains(ext)
            || ["makefile", "justfile", "dockerfile", "procfile", "fastfile"].contains(name)
    }

    private static func references(in text: String) -> [String] {
        let pattern = #"(?<![A-Za-z0-9_])(?:\.\./|~/|/(?:Users|Volumes|opt|srv|private|tmp)/)[A-Za-z0-9_./+~-]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).map { range in
                var value = String(text[range])
                while let last = value.last, ".,;:)'\"".contains(last) { value.removeLast() }
                return value
            }
        }
    }
}
