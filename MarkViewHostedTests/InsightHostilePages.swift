import Foundation
@testable import MarkView

/// A cache holding one page whose texts carry scripts, and a control copy of it under the policy of 6.27.x.
struct InsightHostilePages {
    let nodeId: UUID
    let controlId: UUID
    let olderPolicy: String

    init(cache: InsightCache) {
        let pixel = "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"
        func section(_ id: String, _ type: SectionType, _ title: String) -> InsightSection {
            InsightSection(id: id, type: type, title: title, scopeHint: nil, metadata: [:], deepDiveTopics: nil)
        }
        let skeleton = InsightSkeleton(title: "Notes <script>window.__title = 1</script>", suggestedTheme: nil, sections: [
            section("s1", .prose, "Hostile <script>window.__sectionTitle = 1</script>"),
            section("s2", .mermaidDiagram, "Diagram"),
            section("s3", .chartJsChart, "Chart"),
        ])
        let states = [
            "s1": SectionState(buffer: """
                <p id="plain">plain text</p>
                <script>window.__injected = 1;</script>
                <img id="broken" src="missing.png" onerror="window.__handler = 1">
                <svg onload="window.__svg = 1" width="1" height="1"></svg>
                <a id="jslink" href="javascript:window.__link = 1">link</a>
                <img id="pic" src="\(pixel)" width="40" height="40">
                """, status: .ready),
            "s2": SectionState(buffer: "<pre><code class=\"language-mermaid\">graph TD\n  A[Start] --> B[End]</code></pre>", status: .ready),
            "s3": SectionState(buffer: "<canvas id=\"chart\" data-chart='{\"type\":\"bar\",\"data\":{\"labels\":[\"a\",\"b\"],\"datasets\":[{\"label\":\"n\",\"data\":[1,2]}]},\"options\":{\"animation\":false}}'></canvas>", status: .ready),
        ]
        let crumbs: [(nodeId: String, title: String)] = [("ROOT", "Notes <script>window.__crumb = 1</script>")]
        let page = InsightHTMLTemplate.html(skeleton: skeleton, sectionStates: states, breadcrumbs: crumbs, cache: cache)
        let nodeId = UUID()
        try! cache.writeNode(nodeId: nodeId, html: page)
        // The control page: the same text with the policy of 6.27.x, which let every inline script run.
        let olderPolicy = InsightHTMLTemplate.policy.replacingOccurrences(of: "script-src 'self' \(InsightHTMLTemplate.bootstrapHash)", with: "script-src 'self' 'unsafe-inline'")
        let controlId = UUID()
        try! cache.writeNode(nodeId: controlId, html: page.replacingOccurrences(of: InsightHTMLTemplate.policy, with: olderPolicy))
        self.nodeId = nodeId
        self.controlId = controlId
        self.olderPolicy = olderPolicy
    }
}
