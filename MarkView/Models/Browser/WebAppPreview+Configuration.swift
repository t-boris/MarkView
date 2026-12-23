import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension WebAppPreview {
    /// How a project declares its own server in `.markview/preview.json`, shown wherever that file is asked for.
    static let configurationExample = #"{"command": "npm run dev", "port": 3000}"#

    /// Why a `.markview/preview.json` cannot be used.
    struct ConfigurationProblem: Error, Equatable {
        let reason: String
    }

    /// An explicit project-local command makes other servers available without guessing how to start them.
    /// The command is trusted project code, just like a package.json development script.
    static func configuredTarget(in folder: URL, label: String) -> WebAppTarget? {
        do {
            return try configuration(in: folder, label: label)
        } catch {
            // A file that cannot be used names no server here: discovery goes on with the project's other hints, and
            // `configurationProblem` tells the person why the file is not used (BUG-155).
            AppLog.browser.notice("A .markview/preview.json cannot be used: \((error as? ConfigurationProblem)?.reason ?? "unknown reason")")
            return nil
        }
    }

    /// Why the project root's `.markview/preview.json` cannot be used, or nil when there is none or it can (BUG-155).
    static func configurationProblem(root: URL) -> ConfigurationProblem? {
        do {
            _ = try configuration(in: root, label: root.lastPathComponent)
            return nil
        } catch {
            return error as? ConfigurationProblem
        }
    }

    /// The server `.markview/preview.json` in `folder` declares: nil when there is no such file. Its port is `"port": 3000`
    /// or `"ports": [3000, 3001]`, both accepted; a server that prints its own address declares `"ports": []` with
    /// `"reuseRunningServer": false`.
    private static func configuration(in folder: URL, label: String) throws -> WebAppTarget? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(".markview/preview.json")) else { return nil }
        guard let config = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ConfigurationProblem(reason: "it is not a JSON object")
        }
        let command = try declaredCommand(config)
        let values = try declaredPorts(config)
        let reuse = config["reuseRunningServer"] as? Bool ?? true
        guard !values.isEmpty || !reuse else { throw ConfigurationProblem(reason: "it has no \"port\"") }
        return WebAppTarget(folder: folder, label: label, command: command, ports: unique(values), reuseRunningServer: reuse)
    }

    private static func declaredCommand(_ config: [String: Any]) throws -> String {
        guard let command = config["command"] as? String, !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ConfigurationProblem(reason: "it has no \"command\"")
        }
        guard command.utf8.count <= 4096 else { throw ConfigurationProblem(reason: "its \"command\" is longer than 4096 bytes") }
        return command
    }

    /// The ports of `"port"` and `"ports"` together, all of them valid.
    private static func declaredPorts(_ config: [String: Any]) throws -> [Int] {
        var values: [Int] = []
        if let port = config["port"] {
            guard let port = port as? Int else { throw ConfigurationProblem(reason: "its \"port\" is not a number") }
            values.append(port)
        }
        if let ports = config["ports"] {
            guard let ports = ports as? [Int] else { throw ConfigurationProblem(reason: "its \"ports\" is not a list of numbers") }
            guard ports.count <= 20 else { throw ConfigurationProblem(reason: "it lists more than 20 ports") }
            values += ports
        }
        guard values.allSatisfy({ (1...65535).contains($0) }) else {
            throw ConfigurationProblem(reason: "a port is outside 1-65535")
        }
        return values
    }
}
