import Foundation
import os

extension WebAppPreview {
    static func nodeTarget(_ package: [String: Any], folder: URL, root: URL, label: String,
                                   fileManager: FileManager) -> WebAppTarget? {
        let scripts = package["scripts"] as? [String: String] ?? [:]
        let dependencies = ((package["dependencies"] as? [String: Any]) ?? [:])
            .merging((package["devDependencies"] as? [String: Any]) ?? [:]) { first, _ in first }
        let app = NodeApp(folder: folder, label: label, manager: packageManager(folder, root: root, fileManager), scripts: scripts,
                          fileManager: fileManager)
        if ["electron", "electron-vite", "@electron-forge/cli", "electron-builder", "vite-plugin-electron"].contains(where: { dependencies[$0] != nil }) {
            // These Vite plugins start Electron from a plain `vite`, so no vite script is web only.
            let pluginStartsElectron = ["vite-plugin-electron", "vite-electron-plugin", "vite-plugin-electron-builder"]
                .contains { dependencies[$0] != nil }
            return electronTarget(app, viteStartsElectron: pluginStartsElectron)
        }
        // A library or a CLI also has "start"; a web app names a web framework, a UI library or a server.
        let web = ["vite", "next", "react-scripts", "@angular/core", "@angular/cli", "@vue/cli-service", "nuxt", "astro",
                   "@sveltejs/kit", "svelte", "@remix-run/dev", "gatsby", "parcel", "webpack-dev-server",
                   "express", "fastify", "koa", "@nestjs/core", "hono", "solid-start", "@builder.io/qwik",
                   "@docusaurus/core", "vitepress", "@storybook/react", "http-server", "serve", "live-server",
                   "@rspack/cli", "@rsbuild/core", "react-dom", "vue", "preact", "solid-js", "lit", "alpinejs", "htmx.org"]
        let usesWeb = web.contains { dependencies[$0] != nil }
        let mentionsWeb = { (script: String) in
            ["vite", "next", "ng serve", "nuxt", "astro", "webpack", "parcel", "remix", "gatsby",
             "rspack serve", "rspack dev", "rsbuild dev"].contains { script.contains($0) }
        }
        // The usual script names first; else any script that runs a web development server (`dev:client`, `ui`), BUG-159.
        let usual = ["dev", "start", "serve", "develop", "preview"].first { name in scripts[name].map { usesWeb || mentionsWeb($0) } == true }
        guard let name = usual ?? scripts.keys.sorted().first(where: { servesWebOnly(scripts[$0] ?? "") }), let script = scripts[name] else { return nil }
        var ports = explicitPorts(in: script) + configPorts(folder: folder, files: webConfigFiles + configFiles(in: script))
        ports += defaultPorts(script: script, dependencies: Set(dependencies.keys))
        return WebAppTarget(folder: folder, label: label, command: runCommand(name, manager: app.manager), ports: unique(ports),
                            script: packageScript(name, of: app))
    }

    /// A package of the project as the recognisers read it.
    private struct NodeApp {
        let folder: URL
        let label: String
        let manager: String
        let scripts: [String: String]
        let fileManager: FileManager
    }

    /// The script `name` of the app as its package manager runs it in its folder.
    private static func packageScript(_ name: String, of app: NodeApp) -> PackageScript? {
        guard let text = app.scripts[name] else { return nil }
        let before = app.manager == "npm" && app.scripts["pre" + name] != nil ? runCommand("pre" + name, manager: app.manager) : nil
        var bins: [String] = []
        var path = app.folder.standardizedFileURL.path
        while true {
            bins.append((path as NSString).appendingPathComponent("node_modules/.bin"))
            guard path != "/" else { break }
            path = (path as NSString).deletingLastPathComponent
        }
        return PackageScript(text: text, before: before, bins: bins)
    }

    /// What starts `target`'s server on `port` instead of the `declared` port (BUG-156). The declared port (`--port 3000`,
    /// `-p 3000`, `--port=3000`, `PORT=3000`) is replaced in the command itself (a preview.json command), else in the package
    /// script the command runs, which MarkView then runs as its package manager does (`PackageScript`). Unchanged when the port
    /// is declared nowhere it can be replaced: a server that reads PORT gets it there (the callers give it), and one whose port
    /// is fixed in a config file is refused beside the other server.
    static func command(of target: WebAppTarget, moving declared: Int, to port: Int) -> String {
        if explicitPorts(in: target.command).contains(declared) { return replacingPort(declared, with: port, in: target.command) }
        guard let script = target.script, explicitPorts(in: script.text).contains(declared) else { return target.command }
        let body = (script.before.map { $0 + " && " } ?? "") + replacingPort(declared, with: port, in: script.text)
        return "PATH=" + (script.bins.map(shellQuoted) + ["\"$PATH\""]).joined(separator: ":") + " /bin/sh -c " + shellQuoted(body)
    }

    private static func replacingPort(_ declared: Int, with port: Int, in text: String) -> String {
        text.replacingOccurrences(of: #"(--port[= ]|-p |PORT=)"# + String(declared) + #"(?!\d)"#, with: "$1" + String(port),
                                  options: .regularExpression)
    }

    private static let webConfigFiles = ["vite.config.ts", "vite.config.js", "vite.config.mjs", "vite.config.mts", "angular.json",
                                         "astro.config.mjs", "astro.config.ts", "nuxt.config.ts", "vue.config.js",
                                         "rspack.config.ts", "rspack.config.js", "rspack.config.mjs", "rsbuild.config.ts",
                                         "rsbuild.config.js", "rsbuild.config.mjs", "rsbuild.config.mts"]

    /// The config file a script names: `rspack serve -c rspack.renderer.config.ts`, `webpack serve --config=x.js`.
    static func configFiles(in script: String) -> [String] {
        let pattern = #"(?:^|\s)(?:-c|--config)(?:=|\s+)(?:"([^"]+)"|'([^']+)'|([^\s"']+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(script.startIndex..., in: script)
        return regex.matches(in: script, range: range).compactMap { match in
            (1...3).lazy.compactMap { Range(match.range(at: $0), in: script).map { String(script[$0]) } }.first
        }.filter { !$0.hasPrefix("/") && !$0.contains("..") }
    }

    // MARK: - Electron

    /// Script names that usually serve an Electron app's renderer on its own, tried first.
    static let webOnlyScriptNames = ["dev:web", "web", "dev:renderer", "renderer", "start:renderer", "dev:vite", "vite",
                                     "start:web", "serve:web", "dev:browser", "browser"]

    /// The web part of an Electron app: a script that serves it without Electron, else its Vite
    /// renderer served by MarkView's launcher (electron-vite, Forge's renderer config, or a Vite
    /// config with the Electron plugins left out). Nil when there is no web dev server to run.
    private static func electronTarget(_ app: NodeApp, viteStartsElectron: Bool) -> WebAppTarget? {
        let folder = app.folder, scripts = app.scripts, fileManager = app.fileManager
        let label = app.label + " (web only)"
        let names = webOnlyScriptNames.filter { scripts[$0] != nil } + scripts.keys.sorted().filter { !webOnlyScriptNames.contains($0) }
        for name in names {
            guard let script = scripts[name], servesWebOnly(script),
                  !(viteStartsElectron && script.lowercased().contains("vite")) else { continue }
            var ports = explicitPorts(in: script)
            ports += configPorts(folder: folder, files: webConfigFiles + configFiles(in: script))
            ports += defaultPorts(script: script, dependencies: [])
            return WebAppTarget(folder: folder, label: label, command: runCommand(name, manager: app.manager), ports: unique(ports), isElectron: true,
                                script: packageScript(name, of: app))
        }
        let existing = { (names: [String]) in names.first { fileManager.fileExists(atPath: folder.appendingPathComponent($0).path) } }
        guard let launcher = webOnlyLauncher?.path else { return nil }
        let node = "node " + shellQuoted(launcher)
        if let config = existing(["electron.vite.config.ts", "electron.vite.config.mts", "electron.vite.config.js",
                                  "electron.vite.config.mjs", "electron.vite.config.cjs"]) {
            return WebAppTarget(folder: folder, label: label, command: node + " electron-vite",
                                ports: unique(configPorts(folder: folder, files: [config]) + [5173, 5174]), isElectron: true)
        }
        if let config = existing(["vite.renderer.config.ts", "vite.renderer.config.mts", "vite.renderer.config.js", "vite.renderer.config.mjs"])
            ?? existing(["vite.config.ts", "vite.config.mts", "vite.config.js", "vite.config.mjs"]) {
            return WebAppTarget(folder: folder, label: label, command: node + " vite " + shellQuoted(config),
                                ports: unique(configPorts(folder: folder, files: [config]) + [5173, 5174]), isElectron: true)
        }
        return nil
    }

    /// A script that runs a web dev server and nothing of Electron (`vite`, `next dev`, `webpack serve`…).
    static func servesWebOnly(_ script: String) -> Bool {
        let text = script.lowercased()
        guard !text.contains("electron"), !text.contains("wait-on") else { return false }
        let servers = [#"(^|[\s&;(])vite(\s+(--|dev\b|serve\b|preview\b)|\s*$|\s*&&|\s*;)"#, #"\bnext\s+dev\b"#,
                       #"\breact-scripts\s+start\b"#, #"\bwebpack\s+serve\b"#, #"\bwebpack-dev-server\b"#, #"\bng\s+serve\b"#,
                       #"\bvue-cli-service\s+serve\b"#, #"\bastro\s+dev\b"#, #"\bnuxt\s+dev\b"#, #"\bparcel\b(?!\s+build)"#,
                       #"\brspack\s+(serve|dev)\b"#, #"\brsbuild\s+dev\b"#, #"\brspack-dev-server\b"#]
        return servers.contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    /// MarkView's renderer launcher (`js/markview-web-only.mjs`; overridable for tests).
    private static let webOnlyLauncherStorage = OSAllocatedUnfairLock(
        initialState: Bundle.main.url(forResource: "markview-web-only", withExtension: "mjs", subdirectory: "Editor/js")
    )
    static var webOnlyLauncher: URL? {
        get { webOnlyLauncherStorage.withLock { $0 } }
        set { webOnlyLauncherStorage.withLock { $0 = newValue } }
    }

    // MARK: - Commands

    /// A fresh checkout needs its packages before its development script can run. Prefer the nearest lockfile and
    /// install at its directory so workspace dependencies are linked by the project's own package manager.
    static func missingDependencies(for target: WebAppTarget, root: URL, retry: Bool = false, fileManager: FileManager = .default) -> (folder: URL, command: String)? {
        guard runsOnPackages(target),
              fileManager.fileExists(atPath: target.folder.appendingPathComponent("package.json").path) else { return nil }
        let top = root.standardizedFileURL.path
        var folder = target.folder.standardizedFileURL
        guard folder.path == top || folder.path.hasPrefix(top + "/") else { return nil }
        while true {
            if !retry && hasInstalledPackages(folder, fileManager) { return nil }
            // A lockfile defines this installation boundary; an unrelated parent project's packages do not satisfy it.
            if let command = lockedInstallCommand(in: folder, fileManager) { return (folder, command) }
            if folder.path == top { break }
            folder.deleteLastPathComponent()
        }
        return (target.folder, "npm install --no-save --package-lock=false --no-audit --no-fund")
    }

    /// Whether the target's command is one that needs the project's installed packages.
    private static func runsOnPackages(_ target: WebAppTarget) -> Bool {
        guard let executable = target.command.split(separator: " ").first else { return false }
        return ["npm", "pnpm", "yarn", "bun"].contains(String(executable)) || (executable == "node" && target.isElectron)
    }

    private static func hasInstalledPackages(_ folder: URL, _ fileManager: FileManager) -> Bool {
        ["node_modules", ".pnp.cjs", ".pnp.js"].contains { fileManager.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }

    /// The command that installs exactly what the lockfile of `folder` names; nil when it has no lockfile.
    private static func lockedInstallCommand(in folder: URL, _ fileManager: FileManager) -> String? {
        let candidates = [("pnpm-lock.yaml", "pnpm install --frozen-lockfile"),
                          ("yarn.lock", "yarn install --frozen-lockfile"),
                          ("bun.lock", "bun install --frozen-lockfile"), ("bun.lockb", "bun install --frozen-lockfile"),
                          ("package-lock.json", "npm ci --no-audit --no-fund"),
                          ("npm-shrinkwrap.json", "npm ci --no-audit --no-fund")]
        return candidates.first { fileManager.fileExists(atPath: folder.appendingPathComponent($0.0).path) }?.1
    }

    /// The package manager of the app's folder, or of the closest folder above it (up to the project root) that has a
    /// lockfile: the packages of a workspace share the lockfile of the workspace root.
    private static func packageManager(_ folder: URL, root: URL, _ fileManager: FileManager) -> String {
        let top = root.standardizedFileURL.path
        var current = folder.standardizedFileURL
        while true {
            let exists = { (name: String) in fileManager.fileExists(atPath: current.appendingPathComponent(name).path) }
            if exists("pnpm-lock.yaml") { return "pnpm" }
            if exists("yarn.lock") { return "yarn" }
            if exists("bun.lockb") || exists("bun.lock") { return "bun" }
            if exists("package-lock.json") || exists("npm-shrinkwrap.json") { return "npm" }
            guard current.path != top, current.path.hasPrefix(top + "/") else { return "npm" }
            current = current.deletingLastPathComponent()
        }
    }

    private static func runCommand(_ script: String, manager: String) -> String {
        manager == "npm" && script == "start" ? "npm start" : "\(manager) run \(shellQuoted(script))"
    }

    /// A word for the shell: plain when safe, else in single quotes.
    static func shellQuoted(_ text: String) -> String {
        if !text.isEmpty, text.allSatisfy({ $0.isLetter || $0.isNumber || "-_./:=@".contains($0) }) { return text }
        return "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func configPorts(folder: URL, files: [String]) -> [Int] {
        files.flatMap { name -> [Int] in
            guard let text = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) else { return [] }
            return configPorts(in: text)
        }
    }

    /// `--port 4000`, `-p 4000`, `--port=4000`, `PORT=4000`.
    static func explicitPorts(in script: String) -> [Int] {
        let pattern = #"(?:--port[= ]|-p |PORT=)(\d{2,5})"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(script.startIndex..., in: script)
        return regex.matches(in: script, range: range).compactMap { match in
            Range(match.range(at: 1), in: script).flatMap { Int(script[$0]) }
        }.filter { (1...65535).contains($0) }
    }

    /// `port: 4000` / `"port": 4000` in a framework config.
    static func configPorts(in text: String) -> [Int] {
        let pattern = #"["']?port["']?\s*:\s*(\d{2,5})"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            Range(match.range(at: 1), in: text).flatMap { Int(text[$0]) }
        }.filter { (1...65535).contains($0) }
    }

    /// What tells a framework from the script's text or the package's dependencies, and the ports its server uses by default.
    private struct PortHint {
        var scriptMentions: [String] = []
        var dependencies: [String] = []
        let ports: [Int]

        func matches(script: String, dependencies installed: Set<String>) -> Bool {
            scriptMentions.contains { script.contains($0) } || dependencies.contains { installed.contains($0) }
        }
    }

    /// In order of precedence: the first hint that matches gives the ports.
    private static let portHints: [PortHint] = [
        PortHint(scriptMentions: ["storybook"], ports: [6006]),
        PortHint(scriptMentions: ["rsbuild"], dependencies: ["@rsbuild/core"], ports: [3000]),
        PortHint(scriptMentions: ["rspack"], dependencies: ["@rspack/cli"], ports: [8080]),
        PortHint(scriptMentions: ["ng serve"], dependencies: ["@angular/core"], ports: [4200]),
        PortHint(dependencies: ["astro"], ports: [4321]),
        PortHint(dependencies: ["@vue/cli-service"], ports: [8080]),
        PortHint(scriptMentions: ["vite"], dependencies: ["vite", "@sveltejs/kit"], ports: [5173, 5174]),
        PortHint(dependencies: ["next", "react-scripts", "nuxt", "@remix-run/dev", "express"], ports: [3000, 3001]),
        PortHint(dependencies: ["gatsby"], ports: [8000]),
        PortHint(dependencies: ["parcel"], ports: [1234]),
    ]

    private static func defaultPorts(script: String, dependencies: Set<String>) -> [Int] {
        portHints.first { $0.matches(script: script, dependencies: dependencies) }?.ports ?? [3000, 5173, 8080]
    }
}
