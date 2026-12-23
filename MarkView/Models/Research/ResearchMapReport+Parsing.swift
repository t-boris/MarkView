import Foundation

/// Reading the model's JSON answer into a `Draft`.
extension ResearchMapReport {
    // MARK: Reading the answer

    /// Reads the model's answer: the first JSON object with a `sections` list, wherever it stands in the text (a fenced
    /// block and prose around it are tolerated).
    static func parse(_ answer: String) -> Result<Draft, Failure> {
        let bytes = Array(answer.utf8)
        var attempts = 0
        var start = 0
        while start < bytes.count, attempts < 60 {
            guard bytes[start] == 0x7B else { start += 1; continue }
            attempts += 1
            if let end = balancedEnd(bytes, from: start),
               let object = try? JSONSerialization.jsonObject(with: Data(bytes[start...end])) as? [String: Any],
               object["sections"] != nil {
                return decode(object)
            }
            start += 1
        }
        return .failure(.noJSON)
    }

    /// The index of the `}` that closes the `{` at `start`, ignoring braces inside JSON strings.
    private static func balancedEnd(_ bytes: [UInt8], from start: Int) -> Int? {
        var depth = 0
        var inString = false
        var escaped = false
        for index in start..<bytes.count {
            let byte = bytes[index]
            if inString {
                if escaped { escaped = false } else if byte == 0x5C { escaped = true } else if byte == 0x22 { inString = false }
                continue
            }
            switch byte {
            case 0x22: inString = true
            case 0x7B: depth += 1
            case 0x7D:
                depth -= 1
                if depth == 0 { return index }
            default: break
            }
        }
        return nil
    }

    private static func decode(_ object: [String: Any]) -> Result<Draft, Failure> {
        guard let rawSections = object["sections"] as? [Any], !rawSections.isEmpty else {
            return .failure(.malformed("\"sections\" must be a non-empty list."))
        }
        var sections: [Draft.Section] = []
        for (index, raw) in rawSections.enumerated() {
            guard let item = raw as? [String: Any], let heading = item["heading"] as? String, let markdown = item["markdown"] as? String else {
                return .failure(.malformed("section \(index + 1) needs a text \"heading\" and a text \"markdown\"."))
            }
            var covers: [String] = []
            if let list = item["covers"] {
                guard let ids = list as? [String] else { return .failure(.malformed("\"covers\" of section \(index + 1) must be a list of node ids.")) }
                covers = ids.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
            sections.append(Draft.Section(heading: heading.trimmingCharacters(in: .whitespacesAndNewlines),
                                          markdown: markdown.trimmingCharacters(in: .whitespacesAndNewlines), covers: covers))
        }
        var diagrams: [Draft.Diagram] = []
        if let list = object["diagrams"], !(list is NSNull) {
            guard let items = list as? [Any] else { return .failure(.malformed("\"diagrams\" must be a list.")) }
            for (index, raw) in items.enumerated() {
                guard let item = raw as? [String: Any], let id = item["id"] as? String, let kind = item["kind"] as? String,
                      let what = item["what"] as? String else {
                    return .failure(.malformed("diagram \(index + 1) needs a text \"id\", \"kind\" and \"what\"."))
                }
                diagrams.append(Draft.Diagram(id: id.trimmingCharacters(in: .whitespacesAndNewlines),
                                              kind: kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                                              what: what.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        var draft = Draft(title: (object["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                          sections: sections, diagrams: diagrams)
        draft.sourcesHeading = cleanHeading(object["sourcesHeading"] as? String)
        return .success(draft)
    }

    /// A one-line heading of at most 40 characters without markup, or empty.
    private static func cleanHeading(_ text: String?) -> String {
        let line = oneLine(text ?? "")
        guard !line.isEmpty, line.count <= 40, line.range(of: #"[<>`#\[\]{}]"#, options: .regularExpression) == nil else { return "" }
        return line
    }
}
