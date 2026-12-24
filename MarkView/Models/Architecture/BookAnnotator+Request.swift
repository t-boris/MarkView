import Foundation

extension BookAnnotator {
    // MARK: - The chapter call

    struct Built {
        var system: String
        var prompt: String
        var schema: [String: Any]
    }

    static func summaryLanguage(_ language: String) -> String {
        language == ActionOutputLanguage.documentLanguage ? "the language of the document" : language
    }

    static func systemPrompt(large: Bool, headless: Bool, summaryLanguage: String) -> String {
        var text = """
        You annotate one chapter of a book assembled from a folder of documents, so a reader sees at a \
        glance what every part of it says without opening it. The book's structure (parts, chapters, \
        sections, their ids and line ranges) is fixed and listed below; you only write the texts.

        CHAPTER SUMMARY: 1–2 sentences that answer "what is this document for and what will I find in \
        it" — the concrete subject, decisions, names, numbers. State the content itself, never describe \
        the document ("this document describes…" is wrong; "Release flow: tag, notarize, publish DMG; \
        rollback by re-tagging" is right).

        For EVERY listed section (by its id) write SUMMARY: 1–2 sentences stating what the section \
        states, decides, lists or defines — the facts ("Tokens expire after 24 h; refresh via \
        /auth/refresh"), not what the section is about ("explains token expiry"). For a section that \
        only holds sub-sections, say what they cover together. IMPORTANCE: critical = the core claims, \
        decisions, interfaces or rules of the chapter; high = needed to understand the subject; normal = \
        supporting detail; low = boilerplate, templates, changelog noise.

        REFS: when a section clearly relies on, continues, specialises or contradicts another section or \
        chapter from the book index (by id), list it with WHY in at most 10 words. Only relations a \
        reader would want to follow next; explicit links in the text are already known — add a ref for \
        them only when the relation is not obvious. At most 4 refs per section; none is fine.
        """
        if large {
            text += """


            ITEMS: this chapter is long, so also list what each section is made of — every discrete thing \
            it enumerates: requirements, decisions, issues, steps, options, API endpoints, commands, \
            settings, terms, questions, risks, named tables or figures. For each item give NAME as written \
            (at most 10 words), TYPE (the category the document itself uses, else the most useful one; \
            2–8 types per section), LINE = the 1-based line where it starts (lines are numbered), SUMMARY \
            of at most 15 words. List every item of a kind — never sample or stop early. Prose paragraphs \
            are not items; leave ITEMS empty for a section with nothing to enumerate.
            """
        }
        if headless {
            text += """


            This document has no headings. Split it yourself into 3–12 SECTIONS in reading order: each \
            with a TITLE (at most 8 words, in the document's language), LINE = the 1-based line it starts \
            on (the first starts at the first line shown; sections do not overlap) and the fields above. \
            Leave id empty.
            """
        }
        text += """


        Titles and item names stay in the language of the document, as written. Write every summary and \
        why in \(summaryLanguage). Keep ids exactly as listed. Return only JSON matching the schema.
        """
        return text
    }

    static var schema: [String: Any] {
        let importance: [String: Any] = ["type": "string", "enum": levels]
        return [
            "type": "object",
            "properties": [
                "chapter": [
                    "type": "object",
                    "properties": ["summary": ["type": "string"], "importance": importance],
                    "required": ["summary", "importance"],
                ],
                "sections": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "properties": [
                            "id": ["type": "string", "description": "Section id from the list; empty when the document has no headings."],
                            "title": ["type": "string", "description": "Only for documents without headings."],
                            "line": ["type": "integer", "description": "Only for documents without headings: 1-based start line."],
                            "summary": ["type": "string"],
                            "importance": importance,
                            "refs": [
                                "type": "array",
                                "items": [
                                    "type": "object",
                                    "properties": ["target": ["type": "string"], "why": ["type": "string"]],
                                    "required": ["target", "why"],
                                ],
                            ],
                            "items": [
                                "type": "array",
                                "items": [
                                    "type": "object",
                                    "properties": [
                                        "name": ["type": "string"], "type": ["type": "string"],
                                        "line": ["type": "integer"], "summary": ["type": "string"],
                                    ],
                                    "required": ["name", "line"],
                                ],
                            ],
                        ],
                        "required": ["summary", "importance", "refs"],
                    ],
                ],
            ],
            "required": ["sections"],
        ]
    }

    /// The prompt for one window of a chapter: the book, the chapter's sections with their lines,
    /// the book index for refs (chapters everywhere; sections of the same part and of the chapters
    /// this one links to, within `indexLines`), then the numbered text.
    static func request(job: Job, book: Book, lines: [String], linked: Set<String> = []) -> Built {
        let chapter = job.chapter
        let headless = chapter.sections.isEmpty
        let large = chapter.isLarge || headless
        var prompt = bookHeader(job: job, book: book)
        prompt += sectionList(job: job)
        prompt += "\nBook index for REFS (id | title):\n"
        prompt += bookIndex(for: chapter, book: book, linked: linked)
        prompt += "\nDocument text (lines are numbered):\nFile: \(chapter.path) (\(chapter.lines) lines)\n"
        prompt += numberedText(of: job.window, lines: lines)
        return Built(system: systemPrompt(large: large, headless: headless, summaryLanguage: summaryLanguage(book.language)),
                     prompt: prompt, schema: schema)
    }

    private static func bookHeader(job: Job, book: Book) -> String {
        let chapter = job.chapter
        let window = job.window
        let partCount = Set(book.chapters.map(\.partId)).count
        var text = "Book: \(book.title) — \(book.chapters.count) chapters in \(partCount) parts\n"
        text += "Chapter: \(chapter.path) (part: \(chapter.partName.isEmpty ? "(root)" : chapter.partName), \(chapter.lines) lines)\n"
        if window.count > 1 {
            text += "Window \(window.index + 1) of \(window.count): lines \(window.start)–\(window.end)."
            text += window.index == 0 ? "\n" : " The chapter summary is already written; annotate the listed sections only.\n"
        }
        return text
    }

    private static func sectionList(job: Job) -> String {
        let chapter = job.chapter
        if chapter.sections.isEmpty { return "This document has no headings: split it into sections yourself.\n" }
        var text = "Sections of this chapter (id | heading | lines), nested by indentation:\n"
        let shown = Set(job.window.sectionIds)
        for section in chapter.sections where shown.contains(section.id) {
            text += String(repeating: "  ", count: section.depth) + "- \(section.id) | \(section.title) | \(section.line)–\(section.end)\n"
        }
        return text
    }

    private static func bookIndex(for chapter: Chapter, book: Book, linked: Set<String>) -> String {
        var index: [String] = book.chapters.map { "- \($0.id) | \($0.title)" }
        if index.count > indexLines { index = Array(index.prefix(indexLines)) }
        var budget = indexLines - index.count
        for other in book.chapters where other.id != chapter.id && (other.partId == chapter.partId || linked.contains(other.id)) {
            guard budget > 0, let position = index.firstIndex(of: "- \(other.id) | \(other.title)") else { continue }
            let rows = other.sections.prefix(budget).map { String(repeating: "  ", count: $0.depth + 1) + "- \($0.id) | \($0.title)" }
            budget -= rows.count
            index.replaceSubrange(position...position, with: [index[position]] + rows)
        }
        return index.joined(separator: "\n") + "\n"
    }

    private static func numberedText(of window: Window, lines: [String]) -> String {
        let first = max(1, window.start), last = min(lines.count, window.end)
        guard first <= last else { return "" }
        var text = ""
        for number in first...min(last, first + windowLines - 1) { text += "\(number)| \(lines[number - 1])\n" }
        if last - first + 1 > windowLines { text += "… (\(last - first + 1 - windowLines) more lines not shown)\n" }
        return text
    }
}
