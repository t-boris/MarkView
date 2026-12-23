import Foundation

enum GHWorkflowFile {
    /// Whether the workflow can be started by hand, and its inputs. A small reader for the
    /// `on: workflow_dispatch: inputs:` block (indentation-based, no YAML library).
    static func dispatchInputs(_ yaml: String) -> (dispatchable: Bool, inputs: [GHWorkflowInput]) {
        let lines = yaml.components(separatedBy: "\n").map(withoutComment)
        guard let dispatchIndex = lines.firstIndex(where: startsDispatch) else { return (false, []) }
        guard let inputsIndex = inputsLine(in: lines, after: dispatchIndex) else { return (true, []) }
        var reader = InputsReader(blockIndent: indent(lines[inputsIndex]))
        for line in lines[(inputsIndex + 1)...] {
            guard reader.read(line) else { break }
        }
        return (true, reader.finished())
    }

    /// Drop comments that are not inside quotes (good enough for keys and scalars).
    private static func withoutComment(_ line: String) -> String {
        guard let hash = line.range(of: " #") else { return line.hasPrefix("#") ? "" : line }
        return String(line[..<hash.lowerBound])
    }

    private static func startsDispatch(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("workflow_dispatch")
            || line.contains("[") && line.contains("workflow_dispatch")
            || trimmed == "on: workflow_dispatch"
    }

    /// The "inputs:" line inside the workflow_dispatch block.
    private static func inputsLine(in lines: [String], after dispatchIndex: Int) -> Int? {
        let base = indent(lines[dispatchIndex])
        for index in (dispatchIndex + 1)..<lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if indent(lines[index]) <= base { return nil }
            if trimmed.hasPrefix("inputs:") { return index }
        }
        return nil
    }

    private static func indent(_ line: String) -> Int { line.prefix { $0 == " " }.count }

    private static func keyValue(_ line: String) -> (String, String)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let colon = trimmed.firstIndex(of: ":") else { return nil }
        let key = trimmed[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: " \"'-"))
        let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        return (key, unquote(value))
    }

    /// Reads the lines below "inputs:" one at a time: a name at the block's first level, then its keys and options.
    private struct InputsReader {
        let blockIndent: Int
        private var inputs: [GHWorkflowInput] = []
        private var current: GHWorkflowInput?
        private var nameIndent: Int?
        private var inOptions = false

        init(blockIndent: Int) { self.blockIndent = blockIndent }

        /// False once the line is past the inputs block.
        mutating func read(_ line: String) -> Bool {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return true }
            let level = GHWorkflowFile.indent(line)
            if level <= blockIndent { return false }
            if nameIndent == nil || level == nameIndent {
                open(line, at: level)
            } else if inOptions, trimmed.hasPrefix("- ") {
                current?.options.append(GHWorkflowFile.unquote(String(trimmed.dropFirst(2))))
            } else {
                inOptions = false
                setProperty(line)
            }
            return true
        }

        mutating func finished() -> [GHWorkflowInput] {
            if let current { inputs.append(current) }
            current = nil
            return inputs
        }

        private mutating func open(_ line: String, at level: Int) {
            if let current { inputs.append(current) }
            nameIndent = level
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let name = trimmed.hasSuffix(":") ? String(trimmed.dropLast()) : (GHWorkflowFile.keyValue(line)?.0 ?? trimmed)
            current = GHWorkflowInput(name: GHWorkflowFile.unquote(name), description: nil, required: false, defaultValue: nil, type: "string", options: [])
            inOptions = false
        }

        private mutating func setProperty(_ line: String) {
            guard let (key, value) = GHWorkflowFile.keyValue(line) else { return }
            switch key {
            case "description": current?.description = value
            case "required": current?.required = value.lowercased() == "true"
            case "default": current?.defaultValue = value
            case "type": current?.type = value
            case "options": setOptions(value)
            default: break
            }
        }

        /// An inline `[a, b]` list, or a block list on the lines that follow.
        private mutating func setOptions(_ value: String) {
            guard value.hasPrefix("[") else { inOptions = true; return }
            current?.options = value.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                .split(separator: ",").map { GHWorkflowFile.unquote($0.trimmingCharacters(in: .whitespaces)) }
        }
    }

    private static func unquote(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespaces)
        if t.count >= 2, (t.hasPrefix("\"") && t.hasSuffix("\"")) || (t.hasPrefix("'") && t.hasSuffix("'")) {
            t = String(t.dropFirst().dropLast())
        }
        return t
    }
}
