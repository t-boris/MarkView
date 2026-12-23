import Foundation

/// Contextual actions on selected text (spec §8).
enum FeatureAction: String, CaseIterable {
    case ask, challenge, expand, research, edgeCases, contradictions, related, explain, diagram
    case requirement, decision, question

    var title: String { Self.wording[self]?.title ?? rawValue }

    var instruction: String { Self.wording[self]?.instruction ?? "" }

    /// What each action is called and what it asks of the assistant; the object actions have their own prompts.
    private static let wording: [FeatureAction: (title: String, instruction: String)] = [
        .ask: ("Ask AI", "Answer the user's question about the selected text."),
        .challenge: ("Challenge", "Challenge the selected text: question its assumptions, point out weak reasoning and risks, and say what evidence would settle each point."),
        .expand: ("Expand", "Expand the selected text into fuller specification prose: cover what it leaves implicit (actors, conditions, data, errors). Keep its intent."),
        .research: ("Research", "Research the selected topic."),
        .edgeCases: ("Find Edge Cases", "List the edge cases the selected text does not cover, most impactful first, each with the expected behaviour to specify."),
        .contradictions: ("Find Contradictions", "Find contradictions between the selected text and the feature's requirements, decisions and the project's documentation. Quote both sides."),
        .related: ("Find Related Documentation", "Point out which project documents and feature objects relate to the selected text and how."),
        .explain: ("Explain", "Explain the selected text clearly for someone new to the project."),
        .diagram: ("Generate Diagram", "Draw the selected content as a Mermaid diagram (flowchart, sequence or ER — whichever fits). Answer with a short note and one ```mermaid block."),
        .requirement: ("Turn Into Requirement", ""),
        .decision: ("Create Decision", ""),
        .question: ("Create Question", ""),
    ]
}
