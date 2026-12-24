import Foundation

/// Checks that a built prototype screen is real (BUG-053).
///
/// Two layers, both local and free of any assistant:
/// - `stubProblem` reads the text of a screen the assistant just wrote and refuses a file that is only a comment, never
///   registers the screen, has no render function or is a short placeholder, so the build retries it or reports it as failed
///   instead of accepting it.
/// - `script` runs in the Studio preview after a build, a sync or a revision: it opens every screen of `App.plan` in turn,
///   waits until the page settles and reports the screens that render nothing, stay on their loading indicator, end in an
///   error card or are placeholders. Without it only the first screen was ever rendered, and a screen whose page stayed
///   empty threw no JavaScript error, so nothing reported it.
enum PrototypeAudit {
    // MARK: - The written file

    /// Why `content` cannot be the screen `id`, or nil when it looks like a screen.
    static func stubProblem(id: String, content: String) -> String? {
        let code = withoutComments(content)
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "the file has no code, only comments or nothing" }
        if !code.contains("App.register") { return "it never calls App.register, so the screen does not exist" }
        if !code.contains("render") { return "it registers no render function" }
        if trimmed.count < placeholderLimit,
           let found = code.range(of: placeholderWords, options: [.regularExpression, .caseInsensitive]) {
            return "it is a placeholder (\"\(code[found])\")"
        }
        return nil
    }

    /// A real screen is far longer; only code this short is searched for the words of a placeholder.
    static let placeholderLimit = 400
    static let placeholderWords = #"not (yet )?implemented|coming soon|under construction|\btodo\b|\bstub\b|\bplaceholder\b|не реализован"#

    // MARK: - Planning the fix round (BUG-062)

    /// More files than this and the assistant is not asked to fix them in one answer: each file gets a run of its own.
    static let directFixLimit = 3

    /// The prototype files a problem line points to: `screens/<id>.js` and the `(file.js:line)` of a JavaScript error, in the order
    /// found and without repeats. Paths are relative to the prototype folder, as the problem lines write them.
    static func files(in problem: String) -> [String] {
        let patterns = [#"screens/[A-Za-z0-9_.\-]+\.js"#,
                        #"\(((?:[A-Za-z0-9_.\-]+/)*[A-Za-z0-9_.\-]+\.(?:js|css|html)):\d+\)"#]
        let text = problem as NSString
        var found: [(Int, String)] = []
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: problem, range: NSRange(location: 0, length: text.length)) {
                let range = match.numberOfRanges > 1 ? match.range(at: 1) : match.range
                found.append((range.location, text.substring(with: range)))
            }
        }
        var out: [String] = []
        for (_, path) in found.sorted(by: { $0.0 < $1.0 }) where !out.contains(path) { out.append(path) }
        return out
    }

    /// The files the whole list of problems points to that exist in the prototype (`existing`: its editable files), without repeats.
    static func fixFiles(problems: [String], existing: Set<String>) -> [String] {
        var out: [String] = []
        for problem in problems {
            for path in files(in: problem) where existing.contains(path) && !out.contains(path) { out.append(path) }
        }
        return out
    }

    // MARK: - The rendered page

    struct Finding: Equatable {
        enum Kind: String { case blank, loading, error, unbuilt, clipped }
        var id: String
        var name: String
        var route: String
        var kind: Kind
        var sample: String
        /// `clipped` only: the heights from the box that clips the content up to the first tall ancestor, where the height is lost.
        var detail = ""
    }

    struct Report: Equatable {
        /// Screens that were opened.
        var checked = 0
        var findings: [Finding] = []
    }

    /// The report the page posts; nil for anything that is not one.
    static func report(from payload: Any?) -> Report? {
        guard let object = payload as? [String: Any], object["error"] == nil else { return nil }
        var report = Report()
        report.checked = (object["checked"] as? NSNumber)?.intValue ?? 0
        for case let item as [String: Any] in object["problems"] as? [Any] ?? [] {
            guard let kind = (item["kind"] as? String).flatMap(Finding.Kind.init(rawValue:)) else { continue }
            report.findings.append(Finding(id: item["id"] as? String ?? "", name: item["name"] as? String ?? "",
                                           route: item["route"] as? String ?? "", kind: kind,
                                           sample: String((item["sample"] as? String ?? "").prefix(100)),
                                           detail: String((item["detail"] as? String ?? "").prefix(300))))
        }
        return report
    }

    /// One line for the fix round, in the words the assistant needs to find the cause.
    static func message(for finding: Finding) -> String {
        let name = finding.name.isEmpty ? finding.id : finding.name
        let head = "Screen \"\(name)\" (#\(finding.route), screens/\(finding.id).js)"
        let shown = finding.sample.isEmpty ? "" : " (\"\(finding.sample)\")"
        switch finding.kind {
        case .blank:
            return head + " renders nothing: the page has no content besides the shell. Check that its render function, and the " +
                "callback of App.load, return the content to show and not an element that is already in the page."
        case .loading:
            return head + " is still on its loading indicator four seconds after it opened: the App.load callback never finishes."
        case .error:
            return head + " ends in an error card\(shown) instead of its content: the App.load callback fails or returns something " +
                "that cannot be shown."
        case .unbuilt:
            return head + " is a placeholder\(shown), not the screen the plan describes."
        case .clipped:
            return clippedMessage(head: head, shown: shown, detail: finding.detail)
        }
    }

    /// Built with += : a long chain of + makes the Swift 6.0 type checker give up.
    private static func clippedMessage(head: String, shown: String, detail: String) -> String {
        var text = head + " has content that is in the page but cannot be seen: it sits inside a box with no height (or no width) that hides its overflow"
        text += shown
        text += "."
        if !detail.isEmpty { text += " Heights from that box up to the first tall ancestor: \(detail)." }
        text += " A box sized with height:100% or flex:1 collapses when its parent has no definite height. Give the host of the screen "
        text += "a definite height (a flex column with min-height:0, or an explicit height such as calc(100vh - the header)), or let "
        text += "the content size itself. Keep the content; fix the layout."
        return text
    }
}
