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
        say it in plain words; never invent a feature, a number or a name. Always organize every deck from general to specific: \
        first establish a coherent high-level mental model and the main relationships, next explain the logical parts and how \
        they work together, and only afterward cover internal design and code details that build explicitly on the concepts \
        already introduced. Never drop file paths, function signatures, or low-level implementation details into overview slides. \
        You answer with one JSON object and nothing else.
        """

    static func prompt(_ order: Order, digest: PresentationSources.Digest) -> String {
        [task(order), slideRules(order), visualRules(order, hasMedia: !digest.media.isEmpty), answerShape, order.language,
         "PROJECT MATERIAL\n\n" + digest.text].joined(separator: "\n\n")
    }

    private static func task(_ order: Order) -> String {
        guard let topic = order.topic else {
            return """
                Write the overview deck of the project "\(order.project)" for a new team member. Plan the narrative progression \
                in "outline" first, then write 7 to 10 slides moving strictly from general to specific across three layers:
                1. "overview" (2 to 3 slides):
                   - Slide 1 (kicker "Purpose"): state the project's purpose, who uses it, and what problem it solves in plain \
                concepts—zero source paths, code symbols, or internal mechanics.
                   - Slide 2 (kicker "Big picture"): explain how the whole system fits together and its main high-level \
                relationships (inputs, core capabilities, outputs, and boundaries).
                   - Slide 3 (kicker "End-to-end scenario"): follow ONE supported user scenario in order—from the user's goal, \
                through the main actions, to the observable result—connecting the high-level concepts just introduced.
                2. "architecture" (2 to 3 slides):
                   - Explain the logical parts (subsystems/responsibilities) and how they interact and hand off work, referencing \
                the relationships established in the overview. Stay at the conceptual/logical level before diving into code.
                3. "implementation" (2 to 4 slides):
                   - Only after the logical parts are clear, explain how the key parts are built internally (key components, \
                data flows, and concrete mechanisms from the material). Explicitly connect each slide back to the logical part \
                and relationship already introduced.
                Explain every project-specific term in a few plain words the first time it appears.
                """
        }
        let known = order.knownTopics.isEmpty ? "" : "\nThis presentation already has decks about: "
            + order.knownTopics.joined(separator: ", ") + ". Use exactly these names when you mention those subjects."
        return """
            Write a deck about the topic "\(topic)" of the project "\(order.project)". The reader is a new team member who met the \
            topic on a slide of the project's overview and wants to understand it. Plan the progression in "outline" first, then \
            write 5 to 7 slides moving strictly from general to specific across three layers:
            1. "overview" (1 to 2 slides): What "\(topic)" is, why the project has it, its role, and its main relationships to \
            the rest of the project (what feeds into it and what depends on it). Keep this conceptual—no file paths or code details.
            2. "architecture" (1 to 2 slides): The logical parts or stages inside "\(topic)" and how they interact, building on \
            the role and relationships just established, before showing internal code mechanics.
            3. "implementation" (2 to 3 slides): How "\(topic)" works internally in code and data flow (grounded in the material \
            below), explicitly connecting each detail back to the logical parts already explained.
            If the material says little about the topic, say only what it supports and keep the deck concise while preserving the \
            overview → architecture → implementation order.\(known)
            """
    }

    private static func slideRules(_ order: Order) -> String {
        """
        Every slide has:
        - "kicker": two or three words naming the slide's place in the story.
        - "layer": one of "overview", "architecture", or "implementation", never moving backward in the deck.
        - "title": one sentence that states the slide's point.
        - "paragraphs": one to three short paragraphs of plain text (no Markdown, no lists, no code blocks). On "overview" slides, \
        use plain domain concepts only—never include source file paths, line numbers, or code declarations. Every "architecture" \
        and "implementation" slide must build explicitly on concepts introduced on earlier slides.
        - "topics": two to four subjects named in this slide's paragraphs that deserve a deck of their own, each written exactly \
        as it appears in the text\(order.topic.map { " (never \"\($0)\" itself)" } ?? "").
        - "visual": what the slide shows beside its text; it must depict the concept, relationships, or sequence at this slide's \
        abstraction level.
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
         "outline": {"big_picture": "one sentence summarizing the whole",
                     "relationships": ["main high-level relationships"],
                     "logical_parts": ["logical parts in order"],
                     "implementation_focus": ["internal mechanisms mapped to those logical parts"]},
         "slides": [{"kicker": "", "layer": "overview", "title": "", "paragraphs": [""], "topics": [""],
                     "visual": {"kind": "diagram", "markup": "<svg ...>...</svg>", "caption": ""}}],
         "sources": ["the paths under FILE CONTENTS the deck relies on"]}
        """

    /// The shape of the answer, for the assistants that take a schema.
    static var schema: [String: Any] {
        [
        "type": "object",
        "required": ["title", "outline", "slides", "sources"],
        "properties": [
            "title": ["type": "string"],
            "outline": [
                "type": "object",
                "required": ["big_picture", "relationships", "logical_parts", "implementation_focus"],
                "properties": [
                    "big_picture": ["type": "string"],
                    "relationships": ["type": "array", "items": ["type": "string"]],
                    "logical_parts": ["type": "array", "items": ["type": "string"]],
                    "implementation_focus": ["type": "array", "items": ["type": "string"]]
                ] as [String: Any]
            ] as [String: Any],
            "sources": ["type": "array", "items": ["type": "string"]],
            "slides": [
                "type": "array",
                "items": [
                    "type": "object",
                    "required": ["kicker", "layer", "title", "paragraphs", "topics", "visual"],
                    "properties": [
                        "kicker": ["type": "string"],
                        "layer": ["type": "string", "enum": ["overview", "architecture", "implementation"]],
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
