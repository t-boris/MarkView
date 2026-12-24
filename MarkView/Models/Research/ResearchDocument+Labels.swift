import Foundation

/// The labels of findings and the files and URLs they cite (REQ-004).
extension ResearchDocument {
    // MARK: - Label check (REQ-004)

    /// One finding after the check: exactly one label at the start; a project fact cites an
    /// existing repository path, an external fact a URL. Anything else becomes an AI inference,
    /// with a short note saying why.
    static func checkedFinding(_ item: String, pathExists: (String) -> Bool) -> (text: String, relabelled: Bool) {
        var rest = Substring(item.trimmingCharacters(in: .whitespaces))
        var labels: [Label] = []
        while let (label, after) = leadingLabel(rest) {
            labels.append(label)
            rest = after
        }
        let body = rest.trimmingCharacters(in: .whitespaces)
        guard let note = labelProblem(labels, body: body, pathExists: pathExists) else {
            return ("[\(labels[0].rawValue)] \(body)", false)
        }
        return ("[\(Label.aiInference.rawValue)] \(body) *(labelled as inference: \(note))*", true)
    }

    /// Why a finding with these labels cannot keep them; nil when it can.
    private static func labelProblem(_ labels: [Label], body: String, pathExists: (String) -> Bool) -> String? {
        switch labels.count == 1 ? labels[0] : nil {
        case .projectFact?:
            return citedPaths(body, pathExists: pathExists).isEmpty ? "no repository file cited" : nil
        case .externalFact?:
            return citedURLs(body).isEmpty ? "no source URL cited" : nil
        case .aiInference?, .openAssumption?:
            return nil
        case nil:
            return labels.isEmpty ? "no label given" : "more than one label given"
        }
    }

    /// The label at the start of `text` (also `**[Label]**`), and the text after it.
    private static func leadingLabel(_ text: Substring) -> (Label, Substring)? {
        var s = text.drop { $0 == " " }
        let bold = s.hasPrefix("**")
        if bold { s = s.dropFirst(2) }
        guard s.hasPrefix("[") else { return nil }
        for label in Label.allCases {
            let token = "[" + label.rawValue + "]"
            guard s.lowercased().hasPrefix(token.lowercased()) else { continue }
            var after = s.dropFirst(token.count)
            if bold, after.hasPrefix("**") { after = after.dropFirst(2) }
            if after.hasPrefix(":") { after = after.dropFirst() }
            return (label, after.drop { $0 == " " })
        }
        return nil
    }

    /// Repository paths cited in `text` (plain, in backticks or as link targets), `:line` removed,
    /// kept only when `pathExists` confirms them.
    static func citedPaths(_ text: String, pathExists: (String) -> Bool) -> [String] {
        var found: [String] = []
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_.-/@+~"))
        var token = ""
        func flush() {
            var candidate = token
            token = ""
            while candidate.hasPrefix("./") { candidate.removeFirst(2) }
            while let last = candidate.last, ".-/".contains(last) { candidate.removeLast() }
            guard candidate.contains("/") || candidate.contains("."), !candidate.contains("://"),
                  !found.contains(candidate), pathExists(candidate) else { return }
            found.append(candidate)
        }
        for scalar in text.unicodeScalars {
            if allowed.contains(scalar) { token.unicodeScalars.append(scalar) } else { flush() }
        }
        flush()
        return found
    }

    /// `http(s)://` URLs in `text`, without trailing punctuation.
    static func citedURLs(_ text: String) -> [String] {
        var urls: [String] = []
        for word in text.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "<>\"'"))) {
            guard let start = word.range(of: "https://") ?? word.range(of: "http://") else { continue }
            var url = String(word[start.lowerBound...])
            while let last = url.last, ".,;:)]*`".contains(last) {
                if last == ")", url.filter({ $0 == "(" }).count >= url.filter({ $0 == ")" }).count { break }
                url.removeLast()
            }
            if url.count > 10, !urls.contains(url) { urls.append(url) }
        }
        return urls
    }

    /// Checks every list item under a Findings heading in `markdown` (a revised section), and
    /// every other item that starts with a label; unlabelled items outside Findings stay as they are.
    static func checkingLabels(in markdown: String, pathExists: (String) -> Bool) -> String {
        var out: [String] = []
        var inFindings = false
        var pending: [String] = []
        func flushItem() {
            guard let first = pending.first else { return }
            let indent = String(first.prefix { $0 == " " })
            let marker = itemMarker(first.trimmingCharacters(in: .whitespaces)) ?? "- "
            let joined = ([String(first.trimmingCharacters(in: .whitespaces).dropFirst(marker.count))]
                + pending.dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }).joined(separator: "\n  ")
            let labelled = leadingLabel(Substring(joined)) != nil
            if inFindings || labelled {
                out.append(indent + marker + checkedFinding(joined, pathExists: pathExists).text)
            } else {
                out.append(contentsOf: pending)
            }
            pending = []
        }
        for line in markdown.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                flushItem()
                inFindings = answerHeading(line) == "findings"
                out.append(line)
            } else if line.prefix(while: { $0 == " " }).count < 2, itemMarker(trimmed) != nil {
                flushItem()
                pending = [line]
            } else if !pending.isEmpty, !trimmed.isEmpty {
                pending.append(line)
            } else {
                flushItem()
                out.append(line)
            }
        }
        flushItem()
        return out.joined(separator: "\n")
    }

    static func itemMarker(_ trimmed: String) -> String? {
        for marker in ["- ", "* ", "+ "] where trimmed.hasPrefix(marker) { return marker }
        let digits = trimmed.prefix { $0.isNumber }
        let rest = trimmed.dropFirst(digits.count)
        if !digits.isEmpty, rest.hasPrefix(". ") || rest.hasPrefix(") ") { return String(digits) + String(rest.prefix(2)) }
        return nil
    }

    /// Extracts `(path, startLine, endLine)` references for files confirmed to exist by `pathExists`.
    static func citedPathLocations(_ text: String, pathExists: (String) -> Bool) -> [(path: String, line: Int?, endLine: Int?)] {
        var citations = PathCitations()
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_.-/@+~:#"))
        var token = ""
        for scalar in text.unicodeScalars {
            if allowed.contains(scalar) {
                token.unicodeScalars.append(scalar)
            } else {
                citations.read(token, pathExists: pathExists)
                token = ""
            }
        }
        citations.read(token, pathExists: pathExists)
        return citations.found
    }

    /// Demotes a finding line to `[AI inference]` with an explicit verification reason while keeping
    /// the original claim text intact and distinguishable.
    static func demoteFinding(_ finding: String, reason: String) -> String {
        var rest = Substring(finding.trimmingCharacters(in: .whitespaces))
        while let (_, after) = leadingLabel(rest) { rest = after }
        let body = rest.trimmingCharacters(in: .whitespaces)
        if body.contains("*(labelled as inference:") { return "[\(Label.aiInference.rawValue)] \(body)" }
        let cleanReason = reason.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return "[\(Label.aiInference.rawValue)] \(body) *(labelled as inference: \(cleanReason.isEmpty ? "unverified against cited source" : cleanReason))*"
    }

    /// Parses the leading label and stripped body of a finding, or nil when unlabelled.
    static func parsedLabel(of finding: String) -> (label: Label, body: String)? {
        var rest = Substring(finding.trimmingCharacters(in: .whitespaces))
        var labels: [Label] = []
        while let (label, after) = leadingLabel(rest) {
            labels.append(label)
            rest = after
        }
        guard labels.count == 1 else { return nil }
        return (labels[0], rest.trimmingCharacters(in: .whitespaces))
    }
}

/// The path citations of one text, read token by token.
private struct PathCitations {
    var found: [(path: String, line: Int?, endLine: Int?)] = []
    private var lastPath: String?

    mutating func read(_ token: String, pathExists: (String) -> Bool) {
        var candidate = token
        while candidate.hasPrefix("./") { candidate.removeFirst(2) }
        while let last = candidate.last, ".-/:#".contains(last) { candidate.removeLast() }
        guard !candidate.isEmpty, !candidate.contains("://") else { return }
        // Shorthand line reference following a cited file in the same sentence (e.g. "Foo.swift:24, :188-192").
        if candidate.hasPrefix(":"), let previous = lastPath,
           let match = candidate.range(of: #"^:L?(\d+)(?:-L?(\d+))?$"#, options: .regularExpression) {
            let lines = Self.lineRange(candidate[match])
            append(previous, lines.line, lines.endLine)
            return
        }
        var path = candidate
        var lines: (line: Int?, endLine: Int?) = (nil, nil)
        if let match = candidate.range(of: #"(?::|#L?)L?(\d+)(?:-L?(\d+))?$"#, options: .regularExpression) {
            lines = Self.lineRange(candidate[match])
            path = String(candidate[..<match.lowerBound])
        }
        while let last = path.last, ".-/".contains(last) { path.removeLast() }
        guard path.contains("/") || path.contains("."), pathExists(path) else { return }
        lastPath = path
        append(path, lines.line, lines.endLine)
    }

    private static func lineRange(_ suffix: Substring) -> (line: Int?, endLine: Int?) {
        let numbers = suffix.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        return (numbers.first, numbers.count > 1 ? numbers[1] : nil)
    }

    private mutating func append(_ path: String, _ line: Int?, _ endLine: Int?) {
        if !found.contains(where: { $0.path == path && $0.line == line && $0.endLine == endLine }) {
            found.append((path, line, endLine))
        }
    }
}
