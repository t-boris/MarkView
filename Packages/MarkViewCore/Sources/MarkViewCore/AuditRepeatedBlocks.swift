import Foundation

// MARK: - Repeated blocks

extension AuditScan {
    /// Two places of the project that hold the same lines of code.
    public struct RepeatedBlock: Equatable, Sendable {
        public let path: String
        public let line: Int
        public let otherPath: String
        public let otherLine: Int
        /// Lines of code the two places share, blank and punctuation-only lines not counted.
        public let lines: Int
    }

    /// Blocks of at least `minimum` identical code lines that occur in two places. Each pair is reported once, at the
    /// place that sorts first. Lines are compared trimmed; blank, comment and punctuation-only lines are skipped.
    public static func repeatedBlocks(_ texts: [String: String], minimum: Int) -> [RepeatedBlock] {
        guard minimum > 1 else { return [] }
        return RepeatSearch(texts, minimum: minimum).blocks()
    }
}

/// The search for repeated blocks: the code lines of every file, and where each run of `minimum` lines occurs.
private struct RepeatSearch {
    private struct Line {
        let number: Int
        let hash: Int
    }

    /// A run of lines, by its file and the index of its first code line.
    private struct Place: Hashable {
        let file: Int
        let index: Int
    }

    private let minimum: Int
    private var files: [(path: String, lines: [Line])] = []
    private var windows: [Int: [Place]] = [:]

    init(_ texts: [String: String], minimum: Int) {
        self.minimum = minimum
        for path in texts.keys.sorted() {
            guard let text = texts[path] else { continue }
            let lines = Self.codeLines(text, path: path)
            if lines.count >= minimum { files.append((path, lines)) }
        }
        for (fileIndex, file) in files.enumerated() {
            for start in 0...(file.lines.count - minimum) {
                let place = Place(file: fileIndex, index: start)
                windows[windowHash(place), default: []].append(place)
            }
        }
    }

    /// The lines that are compared.
    private static func codeLines(_ text: String, path: String) -> [Line] {
        let code = StaticDependencyTracer.stripCommentsOnly(text, language: StaticCodeLanguage.detect(path: path))
        return code.enumerated().compactMap { index, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
            // An import list repeats in every file and is not a block of logic.
            guard !["import ", "#include", "from ", "using "].contains(where: trimmed.hasPrefix) else { return nil }
            return Line(number: index + 1, hash: trimmed.hashValue)
        }
    }

    private func windowHash(_ place: Place) -> Int {
        var hasher = Hasher()
        for offset in 0..<minimum { hasher.combine(files[place.file].lines[place.index + offset].hash) }
        return hasher.finalize()
    }

    /// The first other place after this one with the same window: a pair is reported from its first place only.
    private func partner(of here: Place) -> Place? {
        (windows[windowHash(here)] ?? []).first {
            ($0.file, $0.index) > (here.file, here.index) && ($0.file != here.file || $0.index >= here.index + minimum)
        }
    }

    /// How many lines the two places share, without the first block running into the second.
    private func sharedLength(_ here: Place, _ other: Place) -> Int {
        let lines = files[here.file].lines, otherLines = files[other.file].lines
        var length = 0
        while here.index + length < lines.count, other.index + length < otherLines.count,
              lines[here.index + length].hash == otherLines[other.index + length].hash,
              other.file != here.file || here.index + length < other.index { length += 1 }
        return length
    }

    func blocks() -> [AuditScan.RepeatedBlock] {
        var found: [AuditScan.RepeatedBlock] = []
        var covered: Set<Place> = []
        for (fileIndex, file) in files.enumerated() {
            var start = 0
            while start <= file.lines.count - minimum {
                let here = Place(file: fileIndex, index: start)
                guard !covered.contains(here), let other = partner(of: here) else { start += 1; continue }
                let length = sharedLength(here, other)
                guard length >= minimum else { start += 1; continue }
                for offset in 0..<length { covered.insert(Place(file: other.file, index: other.index + offset)) }
                found.append(AuditScan.RepeatedBlock(path: file.path, line: file.lines[start].number, otherPath: files[other.file].path,
                                                     otherLine: files[other.file].lines[other.index].number, lines: length))
                start += length
            }
        }
        return found
    }
}
