import Foundation

/// What the assistant is asked in a discussion and how its answer is read. The answer streams as Markdown; the form
/// (text, table, diagram, drawing, chart) is the assistant's choice per question. Foundation only, checked by the app-hosted tests.
enum DiscussionPrompt {
    struct Answer: Equatable {
        /// The Markdown the person reads (the notes block removed).
        var answer: String
        var decisions: [String]
        var openQuestions: [String]
        /// Questions to suggest asking next; a parsed answer carries none.
        var followUps: [String] = []
    }

    static let notesFence = "```discussion-notes"

    static let system = """
    You are a thoughtful product and engineering partner in a spoken-style conversation about a project, before any \
    feature exists. The person explores like a CEO briefing a specialist; they do not want code written. Read the project \
    (files, search) before you claim something about it, and say plainly when you did not find it. Do not edit files and \
    do not ask for permission to continue: answer.

    Default to visual-first executive communication:
    - When a visual makes the idea clearer, LEAD with the visual first, then follow it with 2 to 5 crisp bullets or a short \
    explanation. Avoid walls of prose.
    - Architecture, flows, journeys, dependencies: lead with a ```mermaid diagram or custom ```svg schematic.
    - Strategy, proposals, launch plans, multi-step walkthroughs: lead with an interactive ```slides mini-deck (2 to 5 slides).
    - Numbers, projections, comparisons, funnels: lead with a ```chart or clean Markdown table.
    - Short factual questions that genuinely need no graphic: answer concisely in plain Markdown.
    Never pad an answer with sections nobody asked for.

    Visuals are fenced code blocks, drawn by the app:
    - ```mermaid  a Mermaid diagram (flowchart, sequence, class, state, ER). Keep node labels short.
    - ```svg  one complete <svg viewBox="0 0 640 360"> element for a custom illustration or schematic (no scripts, no external links).
    - ```chart  a Chart.js configuration as strict JSON (type, data, options); no functions.
    - ```slides  an interactive inline presentation deck as strict JSON: \
    {"title":"Deck title","slides":[{"kicker":"Step 1","title":"Headline","bullets":["Point"],"visual":{"kind":"svg","content":"<svg viewBox=\\"0 0 320 200\\">...</svg>","caption":"Caption"}}]} \
    (slide visual kind may be "svg", "mermaid", "chart", or omitted).
    - ```html  a styled static figure (inline CSS only, no scripts) when nothing above fits.
    Put each visual in its own fenced block, paired with concise takeaway text.

    The last thing in every answer is a fenced block the app reads and hides:
    ```discussion-notes
    {"decisions": ["..."], "open_questions": ["..."]}
    ```
    "decisions" lists only what the person clearly decided or accepted in this exchange; "open_questions" lists what \
    must still be answered before this could become a feature. Both may be empty.
    """

    /// Builds the system prompt for an optional expert participant, visual-first preference, and optional image generation.
    static func system(for participant: DiscussionParticipant?, visualFirst: Bool, illustrations: Bool) -> String {
        if participant == nil && visualFirst && !illustrations { return system }
        var sections: [String] = []
        if let participant {
            sections.append("""
                You are the \(participant.name) (\(participant.specialty)) on the leadership panel of this project, briefing \
                the CEO / product owner. Stay firmly in your role and bring your distinct discipline's perspective—do not write \
                a generic summary or repeat what other panel members already covered. Build on or constructively challenge \
                earlier speakers where your domain disagrees.
                Your domain focus: \(participant.focus)
                Read the project (files, search) before claiming facts about it, and say plainly when something is missing. \
                Do not edit files and do not ask for permission to continue: answer directly.
                """)
        } else {
            sections.append("""
                You are a thoughtful product and engineering partner in a conversation about a project, before any feature \
                exists. Read the project (files, search) before claiming facts about it, and say plainly when something is \
                missing. Do not edit files and do not ask for permission to continue: answer directly.
                """)
        }
        if visualFirst {
            sections.append("""
                Use a visual-first executive format:
                - Whenever a visual helps explain your perspective, put the visual FIRST, followed by concise, high-signal \
                explanation (short bullets or 1–2 short paragraphs). Never write long walls of text.
                - Choose the best visual for your point: ```mermaid diagram, custom ```svg drawing/schematic, ```chart JSON, \
                interactive ```slides presentation deck (2–5 slides), or ```html figure.
                """)
        } else {
            sections.append("""
                Keep answers concise and direct in Markdown. Include a visual (```mermaid, ```svg, ```chart, ```slides, or \
                ```html) whenever it genuinely clarifies structure, flows, or numbers.
                """)
        }
        var blocks = """
            Visuals are fenced code blocks, rendered by the app:
            - ```mermaid  a Mermaid diagram (flowchart, sequence, class, state, ER). Keep node labels short.
            - ```svg  one complete <svg viewBox="0 0 640 360"> element for a custom illustration or schematic (no scripts, no external links).
            - ```chart  a Chart.js configuration as strict JSON (type, data, options); no functions.
            - ```slides  an interactive inline presentation deck as strict JSON: \
            {"title":"Deck title","slides":[{"kicker":"Step 1","title":"Headline","bullets":["Point"],"visual":{"kind":"svg","content":"<svg viewBox=\\"0 0 320 200\\">...</svg>","caption":"Caption"}}]} \
            (slide visual kind may be "svg", "mermaid", "chart", or omitted).
            - ```html  a styled static figure (inline CSS only, no scripts) when nothing above fits.
            """
        if illustrations {
            blocks += """
            \n- ```image  at most one generated editorial illustration as strict JSON: \
            {"prompt":"Describe a clean scene without text or code","caption":"Short caption"}
            """
        }
        sections.append(blocks)
        sections.append("""
            The last thing in every answer is a fenced block the app reads and hides:
            ```discussion-notes
            {"decisions": ["..."], "open_questions": ["..."]}
            ```
            "decisions" lists only what the person clearly decided or accepted in this exchange; "open_questions" lists what \
            must still be answered from your discipline's perspective before this becomes a feature. Both may be empty.
            """)
        return sections.joined(separator: "\n\n")
    }

    static func prompt(discussion: Discussion, question: String, scope: String, language: String,
                       participant: DiscussionParticipant? = nil, roundReplies: [DiscussionReply] = []) -> String {
        var sections = [
            "# Discussion: \(discussion.title)",
            "Scope of this conversation: \(scope)",
            discussion.context(),
            "## New message\n\n\(question)"
        ]
        if !roundReplies.isEmpty {
            let earlier = roundReplies.map { "### \($0.authorName)\n\n\($0.answer)" }.joined(separator: "\n\n")
            sections.append("## Earlier perspectives on this message\n\n\(earlier)")
        }
        if let participant {
            sections.append("""
                Respond strictly as **\(participant.name)** (\(participant.specialty)) for this project and scope. \
                Do not preface your response with your own name as a heading—the app displays your role badge automatically. \
                Keep decisions and open questions consistent with the lists above.
                """)
        } else {
            sections.append("""
                Answer for this project and this scope. Keep decisions and open questions consistent with the lists above: \
                report a decision only when this exchange settled it, and an open question only when it is new or changed.
                """)
        }
        sections.append(language)
        return sections.joined(separator: "\n\n")
    }

    /// Generates images for fenced ````image` JSON blocks (at most one per reply) and writes the saved filename into each block.
    static func resolveImageBlocks(in markdown: String, illustrate: PresentationIllustrator.Illustrate,
                                   save: @MainActor @Sendable (Data, String) throws -> Void) async -> String {
        let pattern = #"```image\s*\n([\s\S]*?)\n```"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return markdown }
        let ns = markdown as NSString
        let matches = regex.matches(in: markdown, range: NSRange(location: 0, length: ns.length))
        guard let first = matches.first, first.numberOfRanges >= 2 else { return markdown }
        let jsonText = ns.substring(with: first.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = jsonText.data(using: .utf8),
              var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let prompt = (object["prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !prompt.isEmpty else { return markdown }
        do {
            let png = try await illustrate(prompt)
            let file = "img-\(UUID().uuidString.prefix(8).lowercased()).png"
            try await save(png, file)
            object["file"] = file
            guard let updatedData = try? JSONSerialization.data(withJSONObject: object),
                  let updatedJSON = String(data: updatedData, encoding: .utf8) else { return markdown }
            let replacement = "```image\n\(updatedJSON)\n```"
            return ns.replacingCharacters(in: first.range, with: replacement)
        } catch {
            return markdown
        }
    }

    /// The answer split into what is shown and what the app keeps. Nil when there is nothing to show.
    static func parse(_ text: String) -> Answer? {
        var shown = text
        var notes: (decisions: [String], openQuestions: [String]) = ([], [])
        if let start = text.range(of: notesFence) {
            shown = String(text[..<start.lowerBound])
            let rest = text[start.upperBound...]
            notes = self.notes(from: rest.range(of: "```").map { String(rest[..<$0.lowerBound]) } ?? String(rest))
        }
        let answer = shown.trimmingCharacters(in: .whitespacesAndNewlines)
        return answer.isEmpty ? nil : Answer(answer: answer, decisions: notes.decisions, openQuestions: notes.openQuestions)
    }

    /// What the notes block holds; both lists are empty when it is not the JSON asked for.
    private static func notes(from json: String) -> (decisions: [String], openQuestions: [String]) {
        guard let data = json.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return ([], []) }
        return (strings(object["decisions"]), strings(object["open_questions"]))
    }

    private static func strings(_ value: Any?) -> [String] {
        Array(((value as? [String]) ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(8))
    }

    /// The line a live status shows for the assistant's work (what it reads or runs).
    static func status(read path: String) -> String { "Reading \((path as NSString).lastPathComponent)" }
}
