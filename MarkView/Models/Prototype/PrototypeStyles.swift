import Foundation

/// The app's own stylesheets for a code-mode prototype, copied unchanged (BUG-050).
///
/// Writing a design system from scratch gave a StrikeDesk prototype 8 KB of generic CSS against the original's
/// 43 files and 385 KB. The planner names the stylesheets the interface loads; this copies them, with the fonts
/// and images their `url()` and `@import` rules name, into `site/original/` under the same folder layout, so
/// every relative reference keeps working and the screens can use the original class names. No assistant is
/// involved: what is copied is exactly what the project holds. Pure file-system work; the caller keeps it off
/// the main thread.
enum PrototypeStyles {
    /// One stylesheet, one font or one image past these sizes is left out and reported as a gap.
    static let maxStyleBytes = 1_500_000
    static let maxAssetBytes = 3_000_000
    /// Everything copied for one prototype, and the number of files.
    static let maxTotalBytes = 8_000_000
    static let maxFiles = 250
    /// `@import` chains deeper than this are cut.
    static let maxImportDepth = 6
    /// Fonts and images a stylesheet may pull in; anything else (scripts, archives) is never copied.
    static let assetExtensions: Set<String> = ["woff2", "woff", "ttf", "otf", "eot", "png", "jpg", "jpeg", "gif", "webp", "avif",
                                               "svg", "ico"]

    struct Copied: Equatable, Sendable {
        /// Paths under `site/original/` of every stylesheet copied, in the order they were copied (each listed one, then what it imports).
        var stylesheets: [String] = []
        /// Paths under `site/original/` of the fonts and images copied.
        var assets: [String] = []
        /// What `index.html` links, relative to `site/`, in order: the listed stylesheets that were copied, each preceded by
        /// the package stylesheets it imports.
        var links: [String] = []
        /// What could not be copied or resolved, one sentence each, for the manifest.
        var gaps: [String] = []

        var isEmpty: Bool { stylesheets.isEmpty }
        var totalFiles: Int { stylesheets.count + assets.count }
    }

    /// The local targets of the `url(...)` and `@import` rules of `css`, as written, query and fragment removed, in order
    /// of appearance and without repeats. `data:` URLs, fragments and variables are not targets.
    static func references(in css: String) -> [String] {
        let patterns = ["url\\(\\s*(?:\"([^\"]*)\"|'([^']*)'|([^)\"'\\s]*))\\s*\\)", "@import\\s+(?:\"([^\"]*)\"|'([^']*)')"]
        let hits = patterns.flatMap { captures(of: $0, in: css) }
        var found: [String] = []
        for hit in hits.sorted(by: { $0.location < $1.location }) {
            guard let target = localTarget(hit.text), !found.contains(target) else { continue }
            found.append(target)
        }
        return found
    }

    /// Every non-empty capture group of `pattern` in `css`, with where its match starts.
    private static func captures(of pattern: String, in css: String) -> [(location: Int, text: String)] {
        let regex: NSRegularExpression
        do {
            regex = try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        } catch {
            preconditionFailure("The constant stylesheet pattern \(pattern) must compile: \(error)")
        }
        return regex.matches(in: css, range: NSRange(css.startIndex..., in: css)).flatMap { match in
            (1..<match.numberOfRanges).compactMap { group -> (location: Int, text: String)? in
                guard let range = Range(match.range(at: group), in: css), !css[range].isEmpty else { return nil }
                return (match.range.location, String(css[range]))
            }
        }
    }

    /// A reference as a target of its own, query and fragment removed; nil for what is not a target.
    private static func localTarget(_ raw: String) -> String? {
        var target = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cut = target.firstIndex(where: { $0 == "?" || $0 == "#" }) { target = String(target[..<cut]) }
        let lower = target.lowercased()
        guard !target.isEmpty, !lower.hasPrefix("data:"), !lower.hasPrefix("var("), !lower.hasPrefix("about:") else { return nil }
        return target
    }

    /// Whether a reference leaves the project: a network address or a protocol-relative one.
    static func isExternal(_ reference: String) -> Bool {
        let lower = reference.lowercased()
        return lower.hasPrefix("http:") || lower.hasPrefix("https:") || lower.hasPrefix("//")
    }

    /// One `<link rel="stylesheet">` line per href, spaces and other path characters percent-encoded; empty for no hrefs.
    static func linkTags(_ hrefs: [String]) -> String {
        hrefs.map { href -> String in
            let encoded = href.split(separator: "/", omittingEmptySubsequences: false)
                .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
            return "<link rel=\"stylesheet\" href=\"\(encoded)\">\n"
        }.joined()
    }

    /// `<link>` lines for `hrefs`, put before the prototype's own `styles.css` link so the foundation can override them, or
    /// before `</head>` when there is none. Nil when the page has neither place; unchanged when there is nothing to link.
    static func insertLinks(into html: String, hrefs: [String]) -> String? {
        guard !hrefs.isEmpty else { return html }
        let tags = linkTags(hrefs)
        if let regex = try? NSRegularExpression(pattern: "<link\\b[^>]*href\\s*=\\s*[\"']styles\\.css[\"'][^>]*>", options: [.caseInsensitive]),
           let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)), let r = Range(match.range, in: html) {
            return html.replacingCharacters(in: r.lowerBound..<r.lowerBound, with: tags)
        }
        if let r = html.range(of: "</head>", options: .caseInsensitive) {
            return html.replacingCharacters(in: r.lowerBound..<r.lowerBound, with: tags)
        }
        return nil
    }

    /// Copies the listed stylesheets of the project at `root` to `site/original/`, and everything they import or load: the
    /// stylesheets, fonts and images named by relative paths, and the stylesheets a bare `@import 'package/file.css'` names,
    /// found the way a bundler finds them (`node_modules` of the stylesheet's folder or any folder above it, inside the
    /// project). A package stylesheet is linked before the listed one that imports it, because the `@import` in the copy
    /// cannot reach it. A path that is not a plain `.css` file inside the project, a file past the limits and a reference
    /// that cannot be found are reported in `gaps`; nothing here throws, so a bad entry costs only that entry.
    static func copy(styles: [String], root: URL, site: URL, fileManager fm: FileManager = .default) -> Copied {
        var copier = PrototypeStyleCopier(root: root, site: site, fileManager: fm)
        for style in styles { copier.add(listed: style) }
        return copier.result
    }
}
