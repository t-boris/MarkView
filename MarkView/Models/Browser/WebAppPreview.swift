import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// A web application of the project that can be previewed: where it is, the command that
/// starts its development server, and the ports it is expected to answer on.
struct WebAppTarget: Equatable {
    /// The folder of the app (the project root or one of its packages).
    var folder: URL
    /// Shown when the project holds several apps ("web", "apps/site").
    var label: String
    /// Typed into a terminal in `folder`, e.g. `npm run dev`.
    var command: String
    /// Ports named by the scripts or the config first, then the framework's default.
    var ports: [Int]
    /// An Electron app run as a web page only: Electron is never started, and the browser tab
    /// stands in for its preload APIs (`window.electron`, `window.api`, …).
    var isElectron = false
    /// Isolated servers must be started by this session, never attached to another process.
    var reuseRunningServer = true
    /// The target owns a separate test database and its same-origin API may use it.
    var usesIsolatedBackend = false
    /// The package script `command` runs (`npm run dev` runs `next dev --port 3000`), when it runs one: MarkView runs it itself
    /// to start the server on another port (BUG-156).
    var script: PackageScript? = nil

    /// The target with its server on `port` instead of the port it expects (BUG-156): `port` expected first, and the port the
    /// project declares replaced by `port` in what is run (`WebAppPreview.command(of:moving:to:)`).
    func expecting(_ port: Int) -> WebAppTarget {
        var target = self
        if let declared = ports.first, declared != port { target.command = WebAppPreview.command(of: self, moving: declared, to: port) }
        target.ports = [port] + ports.filter { $0 != port }
        return target
    }
}

/// A package.json script as its package manager runs it: by `/bin/sh` in the package's folder, with the `node_modules/.bin`
/// of that folder and of every folder above it first on PATH.
struct PackageScript: Equatable {
    /// Its text: `next dev --port 3000`.
    var text: String
    /// What the package manager runs before it: npm runs `pre<name>` (`npm run predev`); nil when there is none, and for the
    /// other package managers, which differ on it.
    var before: String?
    /// The `node_modules/.bin` folders the package manager puts first on PATH, nearest first.
    var bins: [String]
}

/// Finds the project's web apps and their development servers (Preview Web App).
enum WebAppPreview {
    /// Ports tried when the project gives no hint: Vite, Next / CRA / Rails, Angular,
    /// Vue CLI / webpack, Astro, Django, Flask, Storybook, Parcel.
    static let commonPorts = [5173, 3000, 4200, 8080, 4321, 8000, 5000, 6006, 1234, 3001, 5174, 8081]

    // MARK: - Discovery

    /// Apps in the project root and up to two levels down (`web/`, `apps/site/`), the root first, then the packages of
    /// the JavaScript workspaces declared deeper in the tree (`workspacePackages`, BUG-055).
    static func targets(root: URL, fileManager: FileManager = .default) -> [WebAppTarget] {
        var folders = [root]
        for child in subfolders(of: root, fileManager) {
            folders.append(child)
            folders.append(contentsOf: subfolders(of: child, fileManager))
        }
        var known = Set(folders.map { $0.standardizedFileURL.path })
        for member in workspacePackages(root: root, fileManager: fileManager) where known.insert(member.standardizedFileURL.path).inserted {
            folders.append(member)
        }
        return folders.compactMap { target(in: $0, root: root, fileManager: fileManager) }
    }

    /// Folders that never hold a project's own apps.
    private static let skippedFolders: Set<String> = ["node_modules", "build", "dist", "out", "target", "vendor", "Pods", ".git", "DerivedData"]

    static func subfolders(of folder: URL, _ fileManager: FileManager) -> [URL] {
        ((try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                                               options: [.skipsHiddenFiles])) ?? [])
            .filter { !skippedFolders.contains($0.lastPathComponent) && isFolder($0) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func isFolder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    /// The app in `folder`, when it has a recognised development server.
    static func target(in folder: URL, root: URL, fileManager: FileManager = .default) -> WebAppTarget? {
        let relative = folder.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let label = relative.isEmpty ? root.lastPathComponent : relative
        if let configured = configuredTarget(in: folder, label: label) { return configured }
        if let package = readJSON(folder.appendingPathComponent("package.json")),
           let target = nodeTarget(package, folder: folder, root: root, label: label, fileManager: fileManager) {
            return target
        }
        return frameworkTarget(in: folder, label: label, isRoot: folder == root, fileManager: fileManager)
    }

    /// The server of a project that is not a JavaScript package: Django, Python, PHP, .NET, Rails or a static site.
    private static func frameworkTarget(in folder: URL, label: String, isRoot: Bool, fileManager: FileManager) -> WebAppTarget? {
        let exists = { (name: String) in fileManager.fileExists(atPath: folder.appendingPathComponent(name).path) }
        let server = { (command: String, port: Int) in WebAppTarget(folder: folder, label: label, command: command, ports: [port]) }
        if exists("manage.py") { return server(python(folder, fileManager) + " manage.py runserver", 8000) }
        if let target = pythonTarget(in: folder, label: label, fileManager: fileManager) { return target }
        if exists("artisan") { return server("php artisan serve --host=127.0.0.1 --port=8000", 8000) }
        if let target = dotnetTarget(in: folder, label: label, fileManager: fileManager) { return target }
        if exists("bin/rails") { return server("bin/rails server", 3000) }
        // A static site: serve the folder.
        if exists("index.html") && !exists("package.json") && isRoot { return server("python3 -m http.server 8000", 8000) }
        return nil
    }

    private static func python(_ folder: URL, _ fileManager: FileManager) -> String {
        for path in [".venv/bin/python", "venv/bin/python"] where fileManager.isExecutableFile(atPath: folder.appendingPathComponent(path).path) {
            return "./" + path
        }
        return "python3"
    }

    /// Recognise common Python entry points only when their source declares an application instance. A project that
    /// needs a factory, nonstandard module, or extra arguments can declare its command in .markview/preview.json.
    private static func pythonTarget(in folder: URL, label: String, fileManager: FileManager) -> WebAppTarget? {
        let interpreter = python(folder, fileManager)
        // Titanium's console command opens the operator's real database by default and starts background jobs. Give
        // this particular application its own persisted workshop and an OS-assigned port, never attach to the real one.
        let manifest = (try? String(contentsOf: folder.appendingPathComponent("pyproject.toml"), encoding: .utf8)) ?? ""
        let titanium = folder.appendingPathComponent(".venv/bin/titanium-platform")
        if manifest.range(of: #"(?m)^\s*name\s*=\s*["']titanium-color-engraving-platform["']\s*$"#, options: .regularExpression) != nil,
           fileManager.isExecutableFile(atPath: titanium.path) {
            return WebAppTarget(folder: folder, label: label,
                                command: "./.venv/bin/titanium-platform --data-dir \(ProjectPaths.studioTitaniumDataRelativePath) --port 0",
                                ports: [], reuseRunningServer: false, usesIsolatedBackend: true)
        }
        for module in ["app", "main", "server", "wsgi"] {
            let url = folder.appendingPathComponent(module + ".py")
            guard let text = try? String(contentsOf: url, encoding: .utf8), text.utf8.count <= 1_000_000 else { continue }
            if text.range(of: #"(?m)^app\s*(?::[^=\n]+)?=\s*(?:\w+\.)?(?:FastAPI|Starlette)\s*\("#, options: .regularExpression) != nil {
                return WebAppTarget(folder: folder, label: label,
                                    command: interpreter + " -m uvicorn " + module + ":app --host 127.0.0.1 --port 8000", ports: [8000])
            }
            if text.range(of: #"(?m)^app\s*(?::[^=\n]+)?=\s*(?:\w+\.)?Flask\s*\("#, options: .regularExpression) != nil {
                return WebAppTarget(folder: folder, label: label,
                                    command: interpreter + " -m flask --app " + module + " run --host 127.0.0.1 --port 5000", ports: [5000])
            }
        }
        return nil
    }

    /// A single ASP.NET Web SDK project is unambiguous. Multiple projects need an explicit command.
    private static func dotnetTarget(in folder: URL, label: String, fileManager: FileManager) -> WebAppTarget? {
        let files = ((try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "csproj" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let projects = files.filter { url in
            guard let text = try? String(contentsOf: url, encoding: .utf8), text.utf8.count <= 1_000_000 else { return false }
            return text.contains("Microsoft.NET.Sdk.Web")
        }
        guard projects.count == 1, let project = projects.first else { return nil }
        let command = "dotnet run --project " + shellQuoted(project.lastPathComponent)
            + " --no-launch-profile --urls http://127.0.0.1:5000"
        return WebAppTarget(folder: folder, label: label, command: command, ports: [5000])
    }

    // MARK: - Helpers

    static func readJSON(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func unique(_ ports: [Int]) -> [Int] {
        var seen = Set<Int>()
        return ports.filter { seen.insert($0).inserted }
    }
}
