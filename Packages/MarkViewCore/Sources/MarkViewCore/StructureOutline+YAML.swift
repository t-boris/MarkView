import Foundation

/// The outline of a YAML document, built line by line from its indentation.
struct YAMLOutline {
    /// An open key: the column it starts in and how many list items have appeared under it.
    private struct Level {
        let column: Int
        let name: String
        var dashes = 0
    }

    private(set) var items: [StructureOutline.Item] = []
    private var levels: [Level] = []
    /// The column of the key that opened a block scalar; deeper lines are its text.
    private var skipBelow: Int?

    mutating func read(_ line: String, number: Int) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let indent = line.prefix(while: { $0 == " " || $0 == "\t" }).count
        guard holdsStructure(trimmed, indent: indent) else { return }
        let (rest, column, dashes) = Self.dropDashes(trimmed, indent: indent)
        // A list item (with a key or without) counts among the dashes under its parent key.
        let itemIndex = dashes > 0 ? countListItem(column: column) : nil
        guard let key = StructureOutline.keyOf(rest) else { return }
        add(key, column: column, itemIndex: itemIndex, line: number)
        if Self.opensBlockScalar(rest, key: key) {
            skipBelow = column
        }
    }

    /// Whether the line can hold a key or a list item; blank lines, block scalar text, comments and document markers cannot.
    private mutating func holdsStructure(_ trimmed: String, indent: Int) -> Bool {
        if trimmed.isEmpty { return false }
        if let skip = skipBelow {
            if indent > skip { return false }
            skipBelow = nil
        }
        if trimmed.hasPrefix("#") { return false }
        if trimmed == "---" || trimmed.hasPrefix("--- ") { levels = []; return false }
        return true
    }

    /// "- - key:" style: each dash moves the key two columns right.
    private static func dropDashes(_ trimmed: String, indent: Int) -> (rest: Substring, column: Int, dashes: Int) {
        var rest = Substring(trimmed)
        var column = indent
        var dashes = 0
        while rest.hasPrefix("- ") || rest == "-" {
            dashes += 1
            rest = rest.dropFirst(rest.hasPrefix("- ") ? 2 : 1)
            column += 2
            while rest.hasPrefix(" ") { rest = rest.dropFirst(); column += 1 }
        }
        return (rest, column, dashes)
    }

    private mutating func closeLevels(from column: Int) {
        while let last = levels.last, last.column >= column { levels.removeLast() }
    }

    private mutating func countListItem(column: Int) -> Int? {
        closeLevels(from: column)
        guard !levels.isEmpty else { return nil }
        let index = levels[levels.count - 1].dashes
        levels[levels.count - 1].dashes += 1
        return index
    }

    private mutating func add(_ key: String, column: Int, itemIndex: Int?, line: Int) {
        closeLevels(from: column)
        var path = levels.map { StructureOutline.Step.key($0.name) }
        if let itemIndex { path.append(.index(itemIndex)) }
        path.append(.key(key))
        items.append(StructureOutline.Item(id: items.count, title: key, line: line, depth: levels.count, path: path))
        levels.append(Level(column: column, name: key))
    }

    /// Whether the value after the key is a block scalar header (`|`, `>-`, `|2`).
    private static func opensBlockScalar(_ rest: Substring, key: String) -> Bool {
        let value = rest.dropFirst(key.count)
            .drop(while: { $0 == "\"" || $0 == "'" || $0 == " " })
            .dropFirst()
            .trimmingCharacters(in: .whitespaces)
        guard let first = value.first, "|>".contains(first) else { return false }
        return value.dropFirst().allSatisfy { "+-0123456789 ".contains($0) } || value.count == 1
    }
}
