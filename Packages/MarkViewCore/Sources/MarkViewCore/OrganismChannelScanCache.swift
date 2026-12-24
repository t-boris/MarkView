import Foundation

/// What one file holds, read once for all the channels of an analysis: every channel that touches a file looks
/// at the same lines, and matching each line again per channel made a large repository take minutes.
final class OrganismChannelScanCache {
    struct CodeLine {
        let number: Int
        let text: String
        /// The first call on the line, when it has one.
        let callName: String?
    }

    struct ProtocolElement {
        let line: Int
        let text: String
        let name: String
        let kind: String
    }

    private let files: [String: String]
    private var codeLinesByFile: [String: [CodeLine]] = [:]
    private var protocolElementsByFile: [String: [ProtocolElement]] = [:]

    /// Cross-module calls resolved from concrete receivers can lack a package-qualified
    /// call on the invocation line. Keep them separate from evidence of an import.
    private(set) var calls: [String: [String: [OrganismChannelFlowElement]]] = [:]

    init(files: [String: String], functions: [OrganismFunction]) {
        self.files = files
        let declarations = Dictionary(uniqueKeysWithValues: functions.map { ($0.id, $0) })
        for caller in functions {
            for call in caller.directCalls ?? [] {
                guard let id = call.functionId, let target = declarations[id], caller.moduleId != target.moduleId else { continue }
                calls[caller.moduleId, default: [:]][target.moduleId, default: []].append(
                    .init(name: target.name + "()", kind: "call", sourceFilePath: caller.filePath,
                          targetFilePath: target.filePath, line: call.source.line, snippet: call.expression)
                )
            }
        }
    }

    /// The lines of code of a file: no blank lines, imports or comments.
    func codeLines(of path: String) -> [CodeLine] {
        if let cached = codeLinesByFile[path] { return cached }
        var result: [CodeLine] = []
        if let text = files[path], !text.isEmpty {
            for (index, rawLine) in RevisionFileContent.normalizedLines(text).enumerated() {
                let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard Self.isCode(trimmed) else { continue }
                // A call needs a parenthesis: most lines are settled without the regular expression.
                let callName = trimmed.contains("(") ? OrganismSnippetReader.extractCallName(from: trimmed) : nil
                result.append(CodeLine(number: index + 1, text: trimmed, callName: callName))
            }
        }
        codeLinesByFile[path] = result
        return result
    }

    private static func isCode(_ trimmed: String) -> Bool {
        guard !trimmed.isEmpty, !OrganismSnippetReader.isPureImportSnippet(trimmed) else { return false }
        return !["//", "#", "/*", "*"].contains { trimmed.hasPrefix($0) }
    }

    /// The endpoints, queries and commands a file names, in line order.
    func protocolElements(of path: String, primary: OrganismTransportProtocol) -> [ProtocolElement] {
        // Only a storage channel reads plain storage calls as elements; every other protocol sees the same list.
        let key = (primary == .storage ? "s|" : "n|") + path
        if let cached = protocolElementsByFile[key] { return cached }
        var result: [ProtocolElement] = []
        if let text = files[path], !text.isEmpty {
            for (index, rawLine) in RevisionFileContent.normalizedLines(text).enumerated() {
                let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || trimmed.hasPrefix("//") || trimmed.hasPrefix("#") { continue }
                if let found = OrganismSnippetReader.extractProtocolSpecificElement(from: trimmed, primary: primary) {
                    result.append(ProtocolElement(line: index + 1, text: trimmed, name: found.name, kind: found.kind))
                }
            }
        }
        protocolElementsByFile[key] = result
        return result
    }
}
