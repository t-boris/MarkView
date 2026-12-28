import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Finds and runs the external tools of the Audit (Project Audit, REQ-008). A tool is one that is already on this Mac:
/// in the `node_modules/.bin` of the folder it runs in or of a folder above it, for the npm tools, or on the search path.
/// Nothing is installed and no configuration is written; a tool runs where the project has it set up (`AuditTool.plan`).
enum AuditToolRunner {
    /// Where commands are looked for: the search path of the app's commands, then the folders the assistants' commands
    /// are found in, among them every installed Node version (where `npm install -g` puts a tool under nvm).
    static func searchPaths() -> [String] {
        var seen = Set<String>()
        return (Subprocess.effectiveSearchPaths() + CLIToolLocator.searchDirectories()).filter { seen.insert($0).inserted }
    }

    /// The tool for a run in the project-relative `folder`: the project's own one first, from that folder up to the root.
    static func executable(of tool: AuditTool, root: URL, folder: String = "") -> (path: String, own: Bool)? {
        if tool.isNodeTool {
            var parts = folder.split(separator: "/").map(String.init)
            while true {
                let local = root.appendingPathComponent((parts + ["node_modules", ".bin", tool.command]).joined(separator: "/")).path
                if FileManager.default.isExecutableFile(atPath: local) { return (local, true) }
                if parts.isEmpty { break }
                parts.removeLast()
            }
        }
        return Subprocess.resolveExecutable(tool.command, searchPaths: searchPaths()).map { ($0, false) }
    }

    /// Whether the tool is on this Mac for at least one of the folders it would run in.
    static func isInstalled(_ tool: AuditTool, root: URL, plan: AuditToolPlan) -> Bool {
        (plan.folders.isEmpty ? [""] : plan.folders).contains { executable(of: tool, root: root, folder: $0) != nil }
    }

    /// Runs the tool in every folder of its plan and reads what it gave. Cancelling the calling task ends the tool's
    /// whole process group. `paths` are the files of the project; what a tool finds in one of the `generated` ones is
    /// left out, as the audit's own rules leave those files out.
    static func run(_ tool: AuditTool, root: URL, paths: [String], generated: Set<String>) async -> AuditToolResult {
        let plan = tool.plan(in: paths)
        guard !plan.folders.isEmpty else { return AuditToolResult(tool: tool, state: .notSetUp, summary: plan.note) }
        var parts: [AuditToolPart] = []
        let files = Set(paths).subtracting(generated)
        for folder in plan.folders where !Task.isCancelled {
            parts.append(AuditToolPart(folder: folder, result: await run(tool, root: root, folder: folder, files: files)))
        }
        return AuditTools.merged(tool, parts, note: plan.note)
    }

    private static func run(_ tool: AuditTool, root: URL, folder: String, files: Set<String>) async -> AuditToolResult {
        guard let executable = executable(of: tool, root: root, folder: folder) else { return AuditToolResult(tool: tool, state: .missing, summary: "") }
        let cwd = folder.isEmpty ? root : root.appendingPathComponent(folder, isDirectory: true)
        // A linter the folder asks for by name comes with its plugins: one from elsewhere cannot load the configuration.
        if tool == .eslint, !executable.own, declares(tool, in: cwd) {
            return AuditToolResult(tool: tool, state: .notSetUp, summary: "its packages are not installed: run the project's install (npm, pnpm or yarn) there")
        }
        // A tool that writes its report writes it outside the project.
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("markview-audit-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: output) }
        if tool.reportFile != nil { try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true) }
        var spec = SubprocessSpec(executable: executable.path, arguments: tool.arguments(output: output.path), cwd: cwd,
                                  timeout: tool.timeout, maxOutputBytes: 32 * 1024 * 1024)
        // A tool installed with npm is a script: `node` has to be found beside it.
        spec.environment = ["PATH": ([(executable.path as NSString).deletingLastPathComponent] + searchPaths()).joined(separator: ":")]
        let result = await Subprocess.run(spec)
        let report = tool.reportFile.flatMap { try? Data(contentsOf: output.appendingPathComponent($0)) }
        return AuditTools.result(of: tool, run: result, report: report, root: root.path, folder: folder, files: files)
    }

    /// Whether the `package.json` of the folder names the tool among what it needs.
    private static func declares(_ tool: AuditTool, in folder: URL) -> Bool {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("package.json")),
              let package = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return ["dependencies", "devDependencies"].contains { (package[$0] as? [String: Any])?[tool.command] != nil }
    }
}
