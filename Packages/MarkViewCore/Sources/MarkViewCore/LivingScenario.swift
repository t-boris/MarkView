import Foundation

/// The path the source code allows from one block: the calls in the order they are written, depth first, each with the
/// condition it stands under. It is read from the text, not from a run: which branch is taken stays open.
public struct LivingScenario: Codable, Equatable, Sendable {
    public struct Step: Codable, Equatable, Sendable {
        public let from: Int
        public let to: Int
        public let depth: Int
        /// The line of the call in the caller's file; nil for a block that is only handed over to be called back.
        public let line: Int?
        /// The line that decides whether the call happens, e.g. `if total > 0 {`.
        public let condition: String?
    }

    public let start: Int
    public var steps: [Step] = []
    /// The walk stopped before the path ended.
    public var cut = false

    static let maxSteps = 120
    static let maxDepth = 6

    public static func walk(_ map: LivingMap, from start: Int, lines: (String) -> [String]) -> LivingScenario? {
        guard map.bricks.indices.contains(start) else { return nil }
        var callees: [Int: Set<Int>] = [:]
        for link in map.reach { callees[link.from, default: []].insert(link.to) }
        var sources: [Int: [String]] = [:]
        var result = LivingScenario(start: start)
        var seen: Set<Int> = [start]

        func visit(_ caller: Int, depth: Int) {
            let brick = map.bricks[caller]
            let source = sources[brick.file] ?? lines(map.files[brick.file])
            sources[brick.file] = source
            let calls = (callees[caller] ?? []).map { callee -> (callee: Int, line: Int?) in
                (callee, site(of: map.bricks[callee].name, in: source, from: brick.line, to: brick.end))
            }.sorted { ($0.line ?? .max, $0.callee) < ($1.line ?? .max, $1.callee) }
            for call in calls {
                guard result.steps.count < maxSteps else { result.cut = true; return }
                result.steps.append(.init(from: caller, to: call.callee, depth: depth, line: call.line,
                                          condition: call.line.flatMap { condition(at: $0, in: source, from: brick.line) }))
                guard seen.insert(call.callee).inserted else { continue }
                if depth < maxDepth { visit(call.callee, depth: depth + 1) } else if callees[call.callee] != nil { result.cut = true }
            }
        }
        visit(start, depth: 1)
        return result
    }

    /// The first line after the declaration on which the name is called.
    private static func site(of name: String, in source: [String], from first: Int, to last: Int) -> Int? {
        let bare = name.split(separator: "(").first.map(String.init) ?? name
        guard !bare.isEmpty, first < min(last, source.count) else { return nil }
        let pattern = "(?<![A-Za-z0-9_])" + NSRegularExpression.escapedPattern(for: bare) + "\\s*[({<]"
        for number in (first + 1)...min(last, source.count)
        where source[number - 1].range(of: pattern, options: .regularExpression) != nil {
            return number
        }
        return nil
    }

    /// The nearest branching line that is indented less than the call and encloses it.
    private static func condition(at line: Int, in source: [String], from first: Int) -> String? {
        func indent(_ text: String) -> Int { text.prefix { $0 == " " || $0 == "\t" }.count }
        var depth = indent(source[line - 1])
        let words = ["if", "guard", "else", "} else", "elif", "switch", "case", "for", "while", "catch", "} catch", "except"]
        for number in stride(from: line - 1, to: first, by: -1) {
            let text = source[number - 1]
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, indent(text) < depth else { continue }
            depth = indent(text)
            if words.contains(where: { trimmed == $0 || trimmed.hasPrefix($0 + " ") || trimmed.hasPrefix($0 + "(") }) {
                return String(trimmed.prefix(90))
            }
        }
        return nil
    }
}
