import Foundation

/// The layout of a bug report's body: "## " sections in order, and the ones a rewrite by the analysis keeps.
enum BugReportLayout {
    /// What the analysis does not write and therefore keeps when it rewrites the report.
    static let kept = [agreedName, BugValidity.sectionName, "Attachments", "Clarifications", "Discussion", "Original description"]

    /// The section that lists what the user and the assistant agreed in the discussion (BUG-141).
    static let agreedName = "Agreed"

    /// Replaces the Agreed section with `points`, creating it after the analysis's own sections. No points leave the section as it is:
    /// the assistant restates the whole list on every turn, and an answer without one must not erase what was agreed.
    static func setAgreed(_ sections: inout [(heading: String, text: String)], points: [String]) {
        let lines = points.map { BugValidity.flatten($0.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return }
        let text = "Agreed with the reporter in the discussion; where it differs from the sections above, this list applies.\n\n"
            + lines.map { "- " + $0 }.joined(separator: "\n")
        if let index = sections.firstIndex(where: { $0.heading == agreedName }) {
            sections[index].text = text
        } else {
            let at = sections.firstIndex { kept.contains($0.heading) } ?? sections.count
            sections.insert((agreedName, text), at: at)
        }
    }

    /// A report's "## " sections in order; the text before the first one has the heading "".
    /// "Original description" runs to the end: the user's own text may contain headings.
    static func sections(_ body: String) -> [(heading: String, text: String)] {
        var sections: [(heading: String, text: String)] = [("", "")]
        for line in body.components(separatedBy: "\n") {
            if line.hasPrefix("## "), sections.last?.heading != "Original description" {
                sections.append((line.dropFirst(3).trimmingCharacters(in: .whitespaces), ""))
            } else {
                sections[sections.count - 1].text += line + "\n"
            }
        }
        return sections.map { ($0.heading, $0.text.trimmingCharacters(in: .newlines)) }
            .filter { !$0.heading.isEmpty || !$0.text.isEmpty }
    }

    static func join(_ sections: [(heading: String, text: String)]) -> String {
        sections.map { $0.heading.isEmpty ? $0.text : "## \($0.heading)\n\n\($0.text)" }.joined(separator: "\n\n")
    }

    /// Adds an entry to the "Discussion" section, creating it before "Original description" when there is none.
    static func appendDiscussion(_ sections: inout [(heading: String, text: String)], speaker: String, date: String, message: String) {
        let entry = "### \(speaker) · \(date)\n\n\(message)"
        if let index = sections.firstIndex(where: { $0.heading == "Discussion" }) {
            sections[index].text += "\n\n" + entry
        } else {
            let at = sections.firstIndex { $0.heading == "Original description" } ?? sections.count
            sections.insert(("Discussion", entry), at: at)
        }
    }

    /// The report after the analysis rewrote its own sections: `generated` first, then every kept section as it was. A hand-written
    /// report keeps its text as the original description. `fallbackTitle` heads a report that has no heading of its own.
    static func rewritten(_ body: String, generated: [(heading: String, text: String)], fallbackTitle: String) -> String {
        var existing = sections(body)
        let heading = existing.first { $0.heading.isEmpty }?.text.components(separatedBy: "\n").first { $0.hasPrefix("# ") }
        if !existing.contains(where: { $0.heading == "Original description" }) {
            let own = existing.filter { !kept.contains($0.heading) }
                .map { section -> (heading: String, text: String) in
                    section.heading.isEmpty
                        ? ("", section.text.components(separatedBy: "\n").filter { !$0.hasPrefix("# ") }.joined(separator: "\n"))
                        : section
                }
            existing.removeAll { !kept.contains($0.heading) }
            existing.append(("Original description", join(own)))
        }
        var rebuilt = generated
        for name in kept {
            if let section = existing.first(where: { $0.heading == name }) { rebuilt.append(section) }
        }
        return (heading ?? "# \(fallbackTitle)") + "\n\n" + join(rebuilt)
    }
}
