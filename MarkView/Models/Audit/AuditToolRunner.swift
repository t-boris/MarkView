import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Finds and runs the external tools of the Audit (Project Audit, REQ-008). A tool is one that is already on this Mac:
/// in the project's own `node_modules/.bin` for the npm tools, or on the search path the app's commands use. Nothing is
/// installed and no configuration is written; a tool runs in the project folder as the project has it set up.
enum AuditToolRunner {
    static func executable(of tool: AuditTool, root: URL) -> String? {
        if tool.isNodeTool {
            let local = root.appendingPathComponent("node_modules/.bin/\(tool.command)").path
            if FileManager.default.isExecutableFile(atPath: local) { return local }
        }
        return Subprocess.resolveExecutable(tool.command)
    }

    /// Runs the tool and reads what it gave. Cancelling the calling task ends the tool's whole process group.
    static func run(_ tool: AuditTool, root: URL) async -> AuditToolResult {
        guard let executable = executable(of: tool, root: root) else { return AuditToolResult(tool: tool, state: .missing, summary: "") }
        // A tool that writes its report writes it outside the project.
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("markview-audit-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: output) }
        if tool.reportFile != nil { try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true) }
        let result = await Subprocess.run(SubprocessSpec(executable: executable, arguments: tool.arguments(output: output.path), cwd: root,
                                                         timeout: tool.timeout, maxOutputBytes: 32 * 1024 * 1024))
        let report = tool.reportFile.flatMap { try? Data(contentsOf: output.appendingPathComponent($0)) }
        return AuditTools.result(of: tool, exitCode: result.exitCode, stdout: result.stdout, stderr: result.stderr, timedOut: result.timedOut,
                                 truncated: result.truncated, report: report, root: root.path)
    }
}
