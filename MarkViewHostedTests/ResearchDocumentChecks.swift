import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The repository the research document rules are checked against.
struct ResearchDocumentChecks: NamedChecks {
    typealias R = ResearchDocument

    let repo: Set<String> = ["README.md", "src/app.swift", "docs/guide.md"]
    var exists: (String) -> Bool { { repo.contains($0) } }
}

/// The path, the parsed answer, the labels and the new document (DEC-006, DEC-007, DEC-008, DEC-016).
extension ResearchDocumentChecks {
    func pathsAreSluggedAndNeverTaken() {
        check("slug from question", R.slug("How do we replace App A with App B?") == "how-do-we-replace-app-a-with-app")
        check("slug transliterates Cyrillic", R.slug("Как заменить приложение") == "kak-zamenit-prilozenie")
        check("slug fallback", R.slug("???") == "research")
        check("slug at most 60 chars", R.slug(String(repeating: "abcdefghij", count: 3) + " " + String(repeating: "x", count: 40)).count <= 60)
        check("path date-slug", R.relativePath(question: "Why?", date: "2026-09-27", exists: { _ in false }) == "docs/research/2026-09-27-why.md")
        let taken: Set<String> = ["docs/research/2026-09-27-why.md", "docs/research/2026-09-27-why-2.md"]
        check("path collision suffix", R.relativePath(question: "Why", date: "2026-09-27", exists: { taken.contains($0) }) == "docs/research/2026-09-27-why-3.md")
        check("id from path", R.id(forPath: "docs/research/2026-09-27-why-3.md") == "2026-09-27-why-3")
    }

    func researchIsDetectedByItsFrontMatter() {
        check("type research detected anywhere", R.isResearch("---\ntype: research\nid: x\n---\n\n# T\n"))
        check("other type not research", !R.isResearch("---\ntype: bug\n---\n\n# T\n"))
        check("no front matter not research", !R.isResearch("# type: research\n"))
    }

    func answerIsParsed() -> ResearchDocument.Answer {
        let answer = R.parseAnswer("""
        I will look at the files first.

        ## Summary

        App B covers most needs.

        ## Findings

        - [Project fact] Entry point is `src/app.swift:12`.
        - [External fact] B supports SSO, see https://b.example.com/docs/sso.
          Second line of the same finding.
        1. [AI inference] Migration takes 2 weeks.

        ## Recommendations

        Start with a pilot.

        ## Sources

        - ignored, the app builds Sources
        """)
        check("narration dropped", answer.summary == "App B covers most needs.")
        check("three findings", answer.findings.count == 3)
        check("continuation joined", answer.findings[1].contains("Second line"))
        check("recommendations", answer.recommendations == "Start with a pilot.")
        check("cut-off answer is summary", R.parseAnswer("partial thoughts").summary == "partial thoughts")
        let titled = R.parseAnswer("Reading files…\n\n## Title\n**“Offline sync: keep CRDTs, drop polling”**\n\n## Summary\nKeep it.\n")
        check("the AI's title is read without decoration", titled.title == "Offline sync: keep CRDTs, drop polling" && titled.summary == "Keep it.")
        check("no title section leaves the title empty", answer.title.isEmpty)
        check("a long title is cut", R.cleanTitle(String(repeating: "word ", count: 60)).count <= 120)
        return answer
    }

    func findingsKeepOnlyLabelsTheySupport() {
        check("project fact with existing path kept", R.checkedFinding("[Project fact] Entry is src/app.swift:12.", pathExists: exists) == ("[Project fact] Entry is src/app.swift:12.", false))
        check("project fact with backticked path kept", !R.checkedFinding("[Project fact] See `README.md`", pathExists: exists).relabelled)
        check("project fact without path relabelled", R.checkedFinding("[Project fact] It uses SwiftUI.", pathExists: exists).text.hasPrefix("[AI inference] It uses SwiftUI."))
        check("project fact with missing path relabelled", R.checkedFinding("[Project fact] See src/missing.swift", pathExists: exists).relabelled)
        check("external fact with URL kept", !R.checkedFinding("[External fact] B has SSO (https://b.example.com/sso).", pathExists: exists).relabelled)
        check("external fact without URL relabelled", R.checkedFinding("[External fact] B is popular.", pathExists: exists).text.contains("no source URL cited"))
        check("unlabelled relabelled", R.checkedFinding("Plain claim", pathExists: exists).text.hasPrefix("[AI inference] Plain claim"))
        check("two labels relabelled", R.checkedFinding("[Project fact] [AI inference] x README.md", pathExists: exists).text.contains("more than one label"))
        check("bold label normalised", R.checkedFinding("**[Open assumption]** Users want it", pathExists: exists) == ("[Open assumption] Users want it", false))
        check("inference and assumption need no source", !R.checkedFinding("[AI inference] likely", pathExists: exists).relabelled)
        check("URLs trimmed", R.citedURLs("see (https://a.example.com/x).") == ["https://a.example.com/x"])
        check("URL with parentheses kept", R.citedURLs("https://en.wikipedia.org/wiki/A_(b)") == ["https://en.wikipedia.org/wiki/A_(b)"])
        check("paths only existing", R.citedPaths("src/app.swift and e.g. foo/bar.md and docs/guide.md:3", pathExists: exists) == ["src/app.swift", "docs/guide.md"])
    }

    func newDocumentIsWritten(from answer: ResearchDocument.Answer) -> (doc: String, partial: String) {
        var run = R.Run(question: "Replace A with B?", answer: answer)
        run.filesRead = ["README.md"]
        run.webQueries = ["app B SSO support"]
        let doc = R.newDocument(id: "2026-09-27-replace", title: "Replace A with B?", created: "2026-09-27", run: run, pathExists: exists)
        let (front, body) = FrontMatter.split(doc)
        check("front type", front.string("type") == "research")
        check("front status complete", front.string("status") == "complete")
        check("front web_queries", front.strings("web_queries") == ["app B SSO support"])
        check("front question", front.string("question") == "Replace A with B?")
        check("sections in order", ["# Replace", "## Question", "## Summary", "## Findings", "## Recommendations", "## Sources"]
            .map { body.range(of: $0)!.lowerBound }.sorted() == ["# Replace", "## Question", "## Summary", "## Findings", "## Recommendations", "## Sources"].map { body.range(of: $0)!.lowerBound })
        check("every finding labelled", body.components(separatedBy: "\n").filter { $0.hasPrefix("- [") }.count == 3)
        check("inference note on relabel", !body.contains("labelled as inference"))
        check("sources list cited and read files", body.contains("- `src/app.swift`") && body.contains("- `README.md`"))
        check("sources list URL", body.contains("<https://b.example.com/docs/sso>"))
        check("sources list web search", body.contains("- \"app B SSO support\""))
        var failed = run
        failed.incomplete = "cancelled after 3:10; web search unavailable"
        let partial = R.newDocument(id: "x", title: "T", created: "2026-09-27", run: failed, pathExists: exists)
        check("incomplete status", FrontMatter.split(partial).0.string("status") == "incomplete")
        check("incomplete callout at top", FrontMatter.split(partial).1.hasPrefix("# T\n\n> ⚠️ Incomplete: cancelled"))
        var empty = R.Run(question: "Q", answer: R.Answer())
        empty.noProjectFiles = true
        let emptyDoc = R.newDocument(id: "e", title: "Q", created: "2026-09-27", run: empty, pathExists: exists)
        check("empty repo summary says no project facts", emptyDoc.contains("## Summary\n\nNo project facts were available"))
        return (doc, partial)
    }
}
