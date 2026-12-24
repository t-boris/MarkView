import Foundation

/// Bounded Myers O(ND) diff over two line lists that have no common prefix or suffix left.
struct MyersLineDiff {
    private static let maxEdits = 4000

    private let a: [String]
    private let b: [String]

    /// A deterministic 1-based origin -> target line correspondence using common prefix/suffix
    /// trimming followed by the diff. Returns `nil` when the edit distance exceeds `maxEdits`.
    static func correspondence(from origin: [String], to target: [String]) -> [Int: Int]? {
        let n = origin.count
        let m = target.count
        let prefix = sharedLength(origin, target)
        let suffix = sharedLength(origin.dropFirst(prefix).reversed(), target.dropFirst(prefix).reversed())

        var mapping: [Int: Int] = [:]
        mapping.reserveCapacity(min(n, m))
        for i in 0..<prefix {
            mapping[i + 1] = i + 1
        }
        for i in 0..<suffix {
            mapping[n - suffix + i + 1] = m - suffix + i + 1
        }
        if n == prefix + suffix || m == prefix + suffix {
            return mapping
        }

        let middle = MyersLineDiff(a: Array(origin[prefix..<(n - suffix)]), b: Array(target[prefix..<(m - suffix)]))
        guard let trace = middle.trace() else { return nil }
        for match in middle.matches(backtracking: trace) {
            mapping[prefix + match.x + 1] = prefix + match.y + 1
        }
        return mapping
    }

    /// How many leading lines the two lists share.
    private static func sharedLength(_ lhs: some Sequence<String>, _ rhs: some Sequence<String>) -> Int {
        zip(lhs, rhs).prefix(while: { $0 == $1 }).count
    }

    /// The furthest `x` reached on each diagonal for every edit distance up to the one that reaches the end.
    private func trace() -> [[Int32]]? {
        let start = slide(x: 0, y: 0)
        var trace: [[Int32]] = [[Int32(start)]]
        if start == a.count && start == b.count { return trace }

        let maxD = min(a.count + b.count, Self.maxEdits)
        trace.reserveCapacity(min(maxD + 1, 256))
        for d in 1...maxD {
            let step = frontier(after: trace[d - 1], distance: d)
            trace.append(step.values)
            if step.reachedEnd { return trace }
        }
        return nil
    }

    /// One more edit: each diagonal continues from its better neighbor, then follows the matching lines.
    private func frontier(after previous: [Int32], distance d: Int) -> (values: [Int32], reachedEnd: Bool) {
        var values = [Int32](repeating: -1, count: d + 1)
        for index in 0...d {
            guard let down = movesDown(from: previous, index: index, distance: d) else { continue }
            let k = 2 * index - d
            let from = down ? Int(previous[index]) : Int(previous[index - 1]) + 1
            let x = slide(x: from, y: from - k)
            values[index] = Int32(x)
            if x == a.count && x - k == b.count { return (values, true) }
        }
        return (values, false)
    }

    /// Whether diagonal `index` is entered by an insertion (down) or a deletion (right); nil when neither neighbor allows it.
    private func movesDown(from previous: [Int32], index: Int, distance d: Int) -> Bool? {
        let k = 2 * index - d
        let canDown = index < d && previous[index] >= 0 && (Int(previous[index]) - k) <= b.count
        let canRight = index > 0 && previous[index - 1] >= 0 && (Int(previous[index - 1]) + 1) <= a.count
        guard canDown || canRight else { return nil }
        return canDown && (!canRight || previous[index - 1] < previous[index])
    }

    private func slide(x start: Int, y startY: Int) -> Int {
        var x = start
        var y = startY
        while x < a.count && y < b.count && a[x] == b[y] {
            x += 1
            y += 1
        }
        return x
    }

    /// The matching 0-based line pairs along the path the trace found, walked from the end.
    private func matches(backtracking trace: [[Int32]]) -> [(x: Int, y: Int)] {
        var matches: [(x: Int, y: Int)] = []
        var x = a.count
        var y = b.count
        for d in stride(from: trace.count - 1, through: 1, by: -1) {
            let previous = trace[d - 1]
            let k = x - y
            let index = (k + d) / 2
            let down = movesDown(from: previous, index: index, distance: d) ?? false

            let previousK = down ? (k + 1) : (k - 1)
            let previousX = down ? Int(previous[index]) : Int(previous[index - 1])
            let previousY = previousX - previousK

            let snakeX = down ? previousX : (previousX + 1)
            let snakeY = down ? (previousY + 1) : previousY
            while x > snakeX && y > snakeY {
                x -= 1
                y -= 1
                matches.append((x, y))
            }
            x = previousX
            y = previousY
        }
        while x > 0 && y > 0 {
            x -= 1
            y -= 1
            matches.append((x, y))
        }
        return matches
    }
}
