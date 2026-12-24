import Foundation

/// The limits and presets of a research map, and how every stored value is validated and cleaned.
extension ResearchMap {
    // MARK: Limits and presets

    static let titleLimit = 120
    static let tagLimit = 120
    static let tagCount = 30
    static let descriptionLimit = 200_000
    static let coordinateLimit = 1_000_000
    static let numberLimit = 999
    /// An emoji is one character; this bounds the bytes of a sequence with modifiers and joiners.
    static let emojiByteLimit = 40

    /// The built-in node icons (DEC-011). The page draws each one by its id and shows the ids as names; a check in
    /// `research-map-web-tests.sh` keeps this list and the page's drawings equal.
    static let iconIDs = [
        "check", "warning", "error", "info", "question", "bug", "lock", "key", "database", "server",
        "cloud", "user", "users", "clock", "calendar", "flag", "star", "heart", "bulb", "target",
        "rocket", "book", "file", "folder", "code", "terminal", "gear", "shield", "globe", "chain",
        "mail", "chat", "money", "chart", "trend", "bolt", "pin", "tag", "bell", "eye", "package",
    ]

    /// Node shapes in picker order (DEC-012). `defaultShape` is the look before shapes existed and is never written to
    /// the file. The page draws each shape by its id and renders its picker from this list; a check in
    /// `research-map-web-tests.sh` keeps the page's drawings and this list equal.
    static let defaultShape = "rounded"
    static let shapes: [(id: String, name: String)] = [
        ("rounded", "Rounded"), ("rectangle", "Rectangle"), ("pill", "Pill"), ("ellipse", "Ellipse"), ("diamond", "Diamond"),
    ]
    /// What a node can show instead of its title (DEC-013); a text node has no `visual` property.
    static let visuals = ["diagram", "image"]
    static func isVisual(_ id: String) -> Bool { visuals.contains(id) }
    /// The visual as it is stored: a known kind, or empty (a text node).
    static func clean(visual: String) -> String {
        let id = visual.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return isVisual(id) ? id : ""
    }
    /// The Mermaid source of the first ```mermaid fence of a description (the diagram of a diagram node), or nil.
    static func diagramSource(in description: String) -> String? {
        var inside = false
        var source: [String] = []
        for line in description.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !inside {
                if trimmed.hasPrefix("```") && trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased() == "mermaid" { inside = true }
            } else if trimmed.hasPrefix("```") {
                let text = source.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            } else {
                source.append(line)
            }
        }
        return nil
    }
    /// The first Markdown image of a description (the picture of an image node): its alternative text and its address.
    static func imageSource(in description: String) -> (alt: String, src: String)? {
        guard let open = description.range(of: "!["), let mid = description.range(of: "](", range: open.upperBound..<description.endIndex),
              let close = description.range(of: ")", range: mid.upperBound..<description.endIndex) else { return nil }
        let alt = String(description[open.upperBound..<mid.lowerBound])
        var src = String(description[mid.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespaces)
        // `![alt](path "title")`: the address ends at the first space.
        if let space = src.firstIndex(of: " ") { src = String(src[..<space]) }
        return alt.contains("\n") || src.isEmpty ? nil : (alt, src)
    }
    /// The diagram types of the Draw action (REQ-012); the ids are `DiagramKind` raw values. The page renders its menu from this list.
    static let drawKinds: [(id: String, name: String, hint: String)] = [
        ("sequence", "Sequence", "Who calls whom, in time order"),
        ("flowchart", "Flowchart", "Steps and decisions, with the conditions on the branches"),
        ("dataflow", "Data flow", "Where data comes from, how it changes and where it ends"),
        ("architecture", "Architecture", "The parts and how they depend on each other"),
        ("er", "Entity-relationship", "Entities and how they relate"),
        ("deployment", "Deployment", "The runtime pieces and how they are connected"),
        ("pipeline", "Pipeline", "The stages work passes through, in order"),
        ("custom", "Custom", "Say what the diagram should show"),
    ]
    /// The languages offered by Translate and Export (REQ-013, REQ-014); the person can type another one.
    static let languages: [(code: String, name: String)] = [("en", "English"), ("ru", "Russian"), ("de", "German"), ("es", "Spanish"), ("fr", "French")]
    /// A node is at least as large as its text; these are the limits of the minimum that can be set (DEC-012).
    static let widthRange = 60...800
    static let heightRange = 28...600

    /// Layout presets in menu order (DEC-007). The page renders its menu from this list.
    static let layouts: [(id: String, name: String)] = [
        ("balanced", "Balanced"), ("right", "Right"), ("left", "Left"), ("down", "Top-down"),
        ("up", "Bottom-up"), ("radial", "Radial"), ("outline", "Outline"),
    ]

    static func isLayout(_ id: String) -> Bool { layouts.contains { $0.id == id } }

    /// A built-in icon id, or one emoji (a single character that presents as an emoji, with its modifiers and joiners).
    static func isIcon(_ text: String) -> Bool {
        if iconIDs.contains(text) { return true }
        guard text.count == 1, text.utf8.count <= emojiByteLimit, let character = text.first else { return false }
        return character.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }
    }

    /// The icon as it is stored: valid or empty.
    static func clean(icon: String) -> String {
        let text = icon.trimmingCharacters(in: .whitespacesAndNewlines)
        return isIcon(text) ? text : ""
    }

    /// Longest stored picture address.
    static let imageAddressLimit = 300

    /// A picture address a node may carry: a relative path inside the project (no `..`, no scheme, no absolute or home
    /// path, no backslash or control character) or an `https` address with a host (REQ-017, DEC-018).
    static func isImageAddress(_ text: String) -> Bool {
        guard !text.isEmpty, text.count <= imageAddressLimit,
              !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control || $0 == "\\" }) else { return false }
        if text.lowercased().hasPrefix("https://") {
            guard let url = URL(string: text), let host = url.host, !host.isEmpty else { return false }
            return true
        }
        guard !text.hasPrefix("/"), !text.hasPrefix("~"), !text.contains(":"), !text.contains("?"), !text.contains("#") else { return false }
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        return !parts.contains { $0.isEmpty || $0 == ".." || $0 == "." }
    }

    /// The picture address as it is stored: valid or empty.
    static func clean(image: String) -> String {
        let text = image.trimmingCharacters(in: .whitespacesAndNewlines)
        return isImageAddress(text) ? text : ""
    }

    static func isNumber(_ value: Int) -> Bool { (1...numberLimit).contains(value) }

    static func isShape(_ id: String) -> Bool { shapes.contains { $0.id == id } }

    /// The shape as it is stored: a known shape other than the default, or empty (the default).
    static func clean(shape: String) -> String {
        let id = shape.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return id != defaultShape && isShape(id) ? id : ""
    }

    // MARK: Normalising

    static func firstLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    }

    static func clean(title: String) -> String {
        let line = title.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        let squeezed = line.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        return String(squeezed.prefix(titleLimit)).trimmingCharacters(in: .whitespaces)
    }

    static func clean(tags: [String]) -> [String] {
        var result: [String] = []
        for tag in tags {
            let cleaned = String(clean(title: tag).prefix(tagLimit))
            if cleaned.isEmpty || result.contains(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame }) { continue }
            result.append(cleaned)
            if result.count == tagCount { break }
        }
        return result
    }

    static func clean(description: String) -> String {
        description.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isColor(_ text: String) -> Bool {
        guard text.count == 7, text.hasPrefix("#") else { return false }
        return text.dropFirst().allSatisfy { $0.isHexDigit }
    }
}
