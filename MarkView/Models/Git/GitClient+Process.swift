import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension GitClient {
    // MARK: - Helpers

    /// Runs git (through `/usr/bin/env`, which finds it on the PATH) off the main thread with no time limit: the standard
    /// output as text, nil when git could not be started.
    nonisolated func run(_ args: String..., in dir: URL) async -> String? {
        await run(args, in: dir)
    }

    nonisolated func run(_ args: [String], in dir: URL) async -> String? {
        let result = await execute(args, in: dir)
        return result.status == -1 ? nil : result.output
    }

    /// Runs git off the main thread and keeps the exit status (-1 when git could not be started), stdout and stderr.
    nonisolated func execute(_ args: [String], in dir: URL) async -> (status: Int32, output: String, error: String) {
        let result = await Subprocess.run(SubprocessSpec(
            executable: "/usr/bin/env", arguments: args, cwd: dir, timeout: 0, maxOutputBytes: SubprocessSpec.unboundedOutput))
        return (result.exitCode, result.stdout, result.stderr)
    }
}
