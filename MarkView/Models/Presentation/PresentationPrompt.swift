import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the project's assistant is asked when a deck is generated (interactive-project-presentation, REQ-001, REQ-002, REQ-003). The
/// request carries the project as text (`PresentationSources.digest`); the assistant gets no access to the folder.
enum PresentationPrompt {
    /// What a deck is asked for.
    struct Order: Sendable {
        /// The project's name, as the reader knows it.
        let project: String
        /// The topic of the deck; nil for the overview.
        let topic: String?
        /// The topics that already have a deck in the presentation, so the same subject keeps one name.
        let knownTopics: [String]
        /// Whether a slide may ask for a static illustration from the external model.
        let illustrations: Bool
        let language: String
    }

    static let system = """
        You write slide decks that introduce a software project to a new member of its team. You know the project only from the \
        material in the request: its file list, its documents and parts of its code. Say only what that material supports, and \
        say it in plain words; never invent a feature, a number or a name. You answer with one JSON object and nothing else.
        """

    static func prompt(_ order: Order, digest: PresentationSources.Digest) -> String {
        [task(order), slideRules(order), visualRules(order, hasMedia: !digest.media.isEmpty), answerShape, order.language,
         "PROJECT MATERIAL\n\n" + digest.text].joined(separator: "\n\n")
    }

    private static func task(_ order: Order) -> String {
        guard let topic = order.topic else {
            return """
                Write the overview deck of the project "\(order.project)" for a new team member. 6 to 9 slides, in this order:
                1. The first slide states the project's purpose: what it is for and who uses it. Its kicker is "Purpose".
                2. The next slides follow ONE end-to-end user scenario that the material supports, in order: the user's goal, the \
                main actions the user takes, and the result the user can observe. Their kicker is "End-to-end scenario".
                3. The remaining slides introduce the main parts of the project the scenario went through, one part per slide.
                Explain every project-specific term in a few plain words the first time it appears.
                """
        }
        let known = order.knownTopics.isEmpty ? "" : "\nThis presentation already has decks about: "
            + order.knownTopics.joined(separator: ", ") + ". Use exactly these names when you mention those subjects."
        return """
            Write a deck about the topic "\(topic)" of the project "\(order.project)". The reader is a new team member who met the \
            topic on a slide of the project's overview and wants to understand it. 4 to 6 slides: what it is and why the project \
            has it, how it works step by step (grounded in the code and documents below), and how it connects to the rest of the \
            project. If the material says little about the topic, say what it does say and keep the deck short.\(known)
            """
    }

    private static func slideRules(_ order: Order) -> String {
        """
        Every slide has:
        - "kicker": two or three words naming the slide's place in the story.
        - "title": one sentence that states the slide's point.
        - "paragraphs": one to three short paragraphs of plain text (no Markdown, no lists, no code blocks).
        - "topics": two to four subjects named in this slide's paragraphs that deserve a deck of their own, each written exactly \
        as it appears in the text\(order.topic.map { " (never \"\($0)\" itself)" } ?? "").
        - "visual": what the slide shows beside its text; it must depict the concept or the sequence this slide explains.
        """
    }

    private static func visualRules(_ order: Order, hasMedia: Bool) -> String {
        var kinds = [
            """
            - "diagram" or "animation" (the default): "markup" holds one self-contained <svg viewBox="0 0 320 220"> element without \
            width and height attributes. Style it inline or in a <style> element inside it; an animation moves with CSS \
            @keyframes or SMIL. No JavaScript, no links, no external files, fonts or images. Labels are <text> elements of at \
            least 10 px. Light background #f8f9fb, lines #93b4e8, accent #2563eb, text #1e1e1e.
            """
        ]
        if hasMedia {
            kinds.append("""
                - "image" or "video": "path" is one path listed under PROJECT MEDIA, copied exactly, and only when that file \
                shows what this slide explains.
                """)
        }
        if order.illustrations {
            kinds.append("""
                - "illustration": at most one slide of the deck, where a picture says more than a diagram. "prompt" describes the \
                picture in one or two sentences for an image model: a scene, no text in it, no code and no file contents.
                """)
        }
        kinds.append("- \"none\": the slide needs no visual.")
        return "The kinds of visual:\n" + kinds.joined(separator: "\n")
            + "\nEvery visual has a \"caption\" of a few words. There are no other kinds, and no video files are generated."
    }

    private static let answerShape = """
        Answer with this JSON object only:
        {"title": "the deck's name, two to four words",
         "slides": [{"kicker": "", "title": "", "paragraphs": [""], "topics": [""],
                     "visual": {"kind": "diagram", "markup": "<svg ...>...</svg>", "caption": ""}}],
         "sources": ["the paths under FILE CONTENTS the deck relies on"]}
        """

    /// The shape of the answer, for the assistants that take a schema.
    static var schema: [String: Any] {
        [
        "type": "object",
        "required": ["title", "slides", "sources"],
        "properties": [
            "title": ["type": "string"],
            "sources": ["type": "array", "items": ["type": "string"]],
            "slides": [
                "type": "array",
                "items": [
                    "type": "object",
                    "required": ["kicker", "title", "paragraphs", "topics", "visual"],
                    "properties": [
                        "kicker": ["type": "string"],
                        "title": ["type": "string"],
                        "paragraphs": ["type": "array", "items": ["type": "string"]],
                        "topics": ["type": "array", "items": ["type": "string"]],
                        "visual": [
                            "type": "object",
                            "required": ["kind"],
                            "properties": [
                                "kind": ["type": "string", "enum": ["diagram", "animation", "image", "video", "illustration", "none"]],
                                "markup": ["type": "string"],
                                "path": ["type": "string"],
                                "prompt": ["type": "string"],
                                "caption": ["type": "string"]
                            ] as [String: Any]
                        ] as [String: Any]
                    ] as [String: Any]
                ] as [String: Any]
            ] as [String: Any]
        ]
        ]
    }
}
