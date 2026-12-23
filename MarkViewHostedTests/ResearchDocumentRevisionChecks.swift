import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Follow-ups, retries and comments (DEC-005, DEC-013, DEC-014, DEC-017).
extension ResearchDocumentChecks {
    func followUpsAndRetriesExtendTheDocument(_ doc: String, partial: String) {
        check("first follow-up is 1", R.nextFollowUpNumber(doc) == 1)
        var follow = R.Run(question: "What about cost?", answer: R.Answer(summary: "Cheaper.", findings: ["[AI inference] 20% less"], recommendations: ""))
        follow.incomplete = "the assistant stopped: timed out after 20 min"
        let f1 = R.followUpSection(number: 1, date: "2026-09-28", retryOf: nil, run: follow, pathExists: exists)
        let userEdited = doc.replacingOccurrences(of: "Start with a pilot.", with: "Start with a pilot. (my note)")
        let withF1 = R.appending(f1, to: userEdited, webQueries: ["b pricing"])!
        check("earlier content and user edits unchanged", FrontMatter.split(withF1).1.hasPrefix(FrontMatter.split(userEdited).1.trimmingCharacters(in: .newlines)))
        check("delimiter and heading", withF1.contains("\n\n---\n\n## Follow-up 1: What about cost? (2026-09-28)\n\n> ⚠️ Incomplete:"))
        check("follow-up subsections", withF1.contains("### Findings") && withF1.contains("### Recommendations") && withF1.contains("### Sources"))
        check("status incomplete after failed follow-up", FrontMatter.split(withF1).0.string("status") == "incomplete")
        check("web queries merged", FrontMatter.split(withF1).0.strings("web_queries") == ["app B SSO support", "b pricing"])
        let secs = R.sections(withF1)
        check("two sections", secs.map(\.name) == ["original research", "Follow-up 1"])
        check("follow-up question parsed", secs[1].question == "What about cost?")
        check("original question from front matter", secs[0].question == "Replace A with B?")
        check("unresolved is follow-up 1", R.unresolved(secs).map(\.name) == ["Follow-up 1"])
        check("next number 2", R.nextFollowUpNumber(withF1) == 2)
        var retry = R.Run(question: "What about cost?", answer: R.Answer(summary: "Cheaper by 20%.", findings: [], recommendations: ""))
        let failedRetry = { () -> String in var r = retry; r.incomplete = "cancelled"; return R.followUpSection(number: 2, date: "2026-09-28", retryOf: "Follow-up 1", run: r, pathExists: exists) }()
        let withF2 = R.appending(failedRetry, to: withF1, webQueries: [])!
        check("failed retry keeps incomplete", FrontMatter.split(withF2).0.string("status") == "incomplete")
        check("retry reference parsed", R.sections(withF2)[2].retryOf == "Follow-up 1")
        let f3 = R.followUpSection(number: 3, date: "2026-09-28", retryOf: "Follow-up 2", run: retry, pathExists: exists)
        let withF3 = R.appending(f3, to: withF2, webQueries: [])!
        check("retry of a retry resolves the chain", FrontMatter.split(withF3).0.string("status") == "complete")
        check("earlier incomplete callouts stay", withF3.components(separatedBy: "> ⚠️ Incomplete:").count == 3)
        check("front matter otherwise unchanged", FrontMatter.split(withF3).0.string("question") == "Replace A with B?")
        let incompleteOriginal = R.appending(R.followUpSection(number: 1, date: "d", retryOf: "original research", run: retry, pathExists: exists), to: partial, webQueries: [])!
        check("retry of original research completes it", FrontMatter.split(incompleteOriginal).0.string("status") == "complete")
        check("lossy front matter refused", R.appending(f1, to: "---\ntype: research\n# comment\n---\n\nbody\n", webQueries: []) == nil)
    }

    func commentsReviseTheirSection() {
        let commented = """
        ---
        type: research
        status: complete
        web_queries: []
        ---

        # Title

        ## Summary

        App B covers **most** needs.

        ## Findings

        - [Project fact] Entry point is [app](src/app.swift).
        - [AI inference] Migration takes 2 weeks.

        ### Detail

        Deep detail text.

        ## Recommendations

        Start with a pilot.
        """
        func sectionText(_ passage: String) -> String? {
            R.enclosingSection(of: passage, in: commented).map { String(commented[$0]) }
        }
        check("phrase in Summary -> Summary", sectionText("covers most needs")?.hasPrefix("## Summary") == true)
        check("section ends before next heading", sectionText("covers most needs")?.contains("## Findings") == false)
        check("smallest section wins", sectionText("Deep detail")?.hasPrefix("### Detail") == true)
        check("rendered link text matches", sectionText("Entry point is app")?.hasPrefix("## Findings") == true)
        check("selection across items matches", sectionText("Entry point is app. [AI inference] Migration takes")?.hasPrefix("## Findings") == true)
        check("parent includes subsection", sectionText("Migration takes 2 weeks. Detail Deep detail")?.hasPrefix("## Findings") == true)
        check("typographic quotes and dashes match plain ones", sectionText("Start with a pilot") != nil
            && R.plain("It doesn’t — “really”… work") == R.plain("It doesn't - \"really\"... work"))
        check("unknown passage", sectionText("not in the document") == nil)
        check("front matter never matched", sectionText("web_queries") == nil)
        let range = R.enclosingSection(of: "Migration takes 2 weeks", in: commented)!
        check("range is the Findings section with Detail", String(commented[range]).contains("### Detail"))
        let summaryRange = R.enclosingSection(of: "covers most needs", in: commented)!
        let revised = R.replacing(summaryRange, in: commented, with: "## Summary\n\nApp B covers all needs except SSO.\n", webQueries: ["q1"])!
        check("revised section replaced", revised.contains("## Summary\n\nApp B covers all needs except SSO.\n\n## Findings"))
        check("other sections unchanged", revised.hasSuffix("## Recommendations\n\nStart with a pilot.\n"))
        check("comment web queries recorded", FrontMatter.split(revised).0.strings("web_queries") == ["q1"])
        let lastRange = R.enclosingSection(of: "Start with a pilot", in: commented)!
        check("last section replaced with trailing newline", R.replacing(lastRange, in: commented, with: "## Recommendations\n\nPilot first.", webQueries: [])!.hasSuffix("## Recommendations\n\nPilot first.\n"))
        let checked = R.checkingLabels(in: "## Findings\n\n- [Project fact] no path here\n- unlabelled\n\n## Recommendations\n\n- do it\n- [External fact] claim", pathExists: exists)
        check("revised Findings relabelled", checked.contains("- [AI inference] no path here *(labelled as inference: no repository file cited)*"))
        check("revised unlabelled finding relabelled", checked.contains("- [AI inference] unlabelled"))
        check("plain recommendation untouched", checked.contains("- do it"))
        check("labelled item outside Findings checked", checked.contains("- [AI inference] claim *(labelled as inference: no source URL cited)*"))
    }
}
