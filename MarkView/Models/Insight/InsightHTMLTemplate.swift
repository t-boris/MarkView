import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The HTML page of one Insight node: the single deterministic template behind both the cached page
/// (`InsightSession.writeFinalHTMLToCache`) and the ZIP export (`InsightCoordinator.exportInsightArchive`).
/// Pure: no state, no clock, no random ids, so equal input gives byte-identical output.
enum InsightHTMLTemplate {
    /// Deterministic HTML composition. Reproducible: identical (skeleton, sectionStates,
    /// breadcrumbs) input → byte-identical output. NO Date interpolation, NO new UUIDs —
    /// only known-good fields from the in-memory tree.
    ///
    /// Library references point at `../_assets/<lib>`: the cache keeps `_assets/` inside the session
    /// folder, so the ZIP export is portable (Decision 4). `cache` resolves the vendored lib filenames
    /// dynamically from `_assets/` (Wave 6 audit T9 #1 fix).
    static func html(
        skeleton: InsightSkeleton,
        sectionStates: [String: SectionState],
        breadcrumbs: [(nodeId: String, title: String)],
        cache: InsightCache? = nil
    ) -> String {
        let escapedTitle = escape(skeleton.title)
        let breadcrumbHTML = breadcrumbMarkup(breadcrumbs)
        let sectionsHTML = skeleton.sections
            .map { sectionMarkup($0, buffer: sectionStates[$0.id]?.buffer ?? "") }
            .joined()
        let libRefs = libraryReferences(cache: cache)

        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(Self.policy)">
        <title>\(escapedTitle)</title>
        <style>\(inlineCSS)</style>
        \(libRefs)
        </head>
        <body>
        <header class="insight-chrome insight-breadcrumbs">\(breadcrumbHTML)</header>
        <main class="insight-content">
        \(sectionsHTML)
        </main>
        <footer class="insight-chrome insight-status"></footer>
        \(Self.bootstrapElement)
        </body>
        </html>
        """
    }

    /// Breadcrumb chrome (parent frame — uses textContent in JS, but we still escape
    /// because the static HTML is rendered as HTML at file-open / ZIP-export time).
    private static func breadcrumbMarkup(_ breadcrumbs: [(nodeId: String, title: String)]) -> String {
        var breadcrumbHTML = ""
        for (idx, crumb) in breadcrumbs.enumerated() {
            let label = escape(crumb.title)
            let isLast = (idx == breadcrumbs.count - 1)
            if isLast {
                breadcrumbHTML += "<span class=\"crumb crumb-active\">\(label)</span>"
            } else {
                let nodeIdAttr = escape(crumb.nodeId)
                breadcrumbHTML += "<a class=\"crumb\" href=\"#\(nodeIdAttr)\">\(label)</a>"
                breadcrumbHTML += "<span class=\"crumb-sep\"> / </span>"
            }
        }
        return breadcrumbHTML
    }

    /// Per-section HTML — buffer interpolated VERBATIM (already inside iframe trust
    /// boundary). Section title + id + scopeHint paths displayed are escaped.
    private static func sectionMarkup(_ section: InsightSection, buffer: String) -> String {
        let sectionId = escape(section.id)
        let title = section.title.map { "<h2>\(escape($0))</h2>" } ?? ""
        let topicsHTML = deepDiveMarkup(section.deepDiveTopics ?? [], sectionId: sectionId)
        return """
        <section class="insight-section" data-section-id="\(sectionId)" data-section-type="\(section.type.rawValue)">
          \(title)
          <div class="section-body">\(buffer)</div>
          \(topicsHTML)
        </section>
        """
    }

    /// Inline 🤿 deep-dive controls. Each control posts `insightDeepDiveClicked`
    /// with sectionId+topicIndex via the iframe → parent → bridge chain (T7).
    private static func deepDiveMarkup(_ topics: [InsightDeepDiveTopic], sectionId: String) -> String {
        guard !topics.isEmpty else { return "" }
        let buttons = topics.enumerated().map { idx, topic in
            let label = escape(topic.label)
            let hint = escape(topic.hint)
            return """
            <button class="deep-dive" data-section-id="\(sectionId)" data-topic-index="\(idx)" title="\(hint)">🤿 \(label)</button>
            """
        }
        return "<div class=\"deep-dives\">" + buttons.joined() + "</div>"
    }

    /// Export-friendly relative refs to `_assets/` (Decision 5). Filenames are resolved
    /// dynamically from the cache's `_assets/` directory so version bumps in
    /// `Resources/Editor/vendor/` (e.g. `chart-4.4.9.min.js` →
    /// `chart-5.x.min.js`) do not desync with a hard-coded list (Wave 6
    /// audit T9 #1 fix). Each entry is a (prefix, extension) pair; the
    /// shortest-name match wins for determinism. Output order is sorted by
    /// resolved filename so the byte-for-byte reproducibility contract holds.
    private static func libraryReferences(cache: InsightCache?) -> String {
        var libRefs = ""
        let prefixes: [(prefix: String, ext: String)] = [
            ("prism", "css"),
            ("prism", "js"),
            ("mermaid", "js"),
            ("chart", "js"),
            ("katex", "css"),
            ("katex", "js"),
            ("auto-render", "js"),
            ("markdown-it", "js")
        ]
        var resolved: [(filename: String, kind: String)] = []
        for entry in prefixes {
            if let url = cache?.vendoredLibURL(matching: entry.prefix, extension: entry.ext) {
                resolved.append((filename: url.lastPathComponent, kind: entry.ext))
            }
        }
        for entry in resolved.sorted(by: { $0.filename < $1.filename }) {
            if entry.kind == "css" {
                libRefs += "<link rel=\"stylesheet\" href=\"../_assets/\(entry.filename)\">\n"
            } else {
                libRefs += "<script src=\"../_assets/\(entry.filename)\"></script>\n"
            }
        }
        return libRefs
    }

    /// HTML-escape utility (Decision 10). Applied to ALL LLM-controlled strings BEFORE
    /// interpolation into the rebuilt HTML. The five canonical replacements + single-quote
    /// (covers attribute and text contexts).
    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
         .replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;")
         .replacingOccurrences(of: "\"", with: "&quot;")
         .replacingOccurrences(of: "'", with: "&#39;")
    }
}
