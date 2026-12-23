import Foundation

/// The second pass of a research run: its findings are checked against excerpts of the cited sources.
extension ResearchPrompt {

    // MARK: - Claim-Level Verification Prompts & Schemas (REQ-008)

    static let claimVerificationSystem = """
        You are a strict research fact-checker. You receive draft findings alongside VERBATIM excerpts read directly \
        from cited repository files (and web-fetch metadata). You have no tools — judge ONLY from the provided excerpts. \
        Mark a claim "supported" when the provided excerpts directly substantiate its core factual assertion (not merely \
        because the file exists). Mark it "unsupported" with a concrete one-sentence reason if an excerpt contradicts the \
        claim, lacks the claimed symbol/behavior in the cited range, or fails to substantiate the main assertion. If the \
        core factual assertion IS clearly substantiated in the provided excerpts and only a minor secondary clause was \
        truncated or unshown, mark it "supported" and note the unchecked secondary point in `gaps`. Never invent facts \
        not in the excerpts.
        """

    static var documentVerificationSchema: [String: Any] {
        [
            "type": "object",
            "additionalProperties": false,
            "required": ["verdicts", "gaps", "refined_summary", "refined_recommendations"],
            "properties": [
                "verdicts": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "additionalProperties": false,
                        "required": ["id", "status", "reason"],
                        "properties": [
                            "id": ["type": "string"],
                            "status": ["type": "string", "enum": ["supported", "unsupported"]],
                            "reason": ["type": "string"],
                        ],
                    ],
                ],
                "gaps": [
                    "type": "array",
                    "items": ["type": "string"],
                    "description": "Zero to three concrete [Open assumption] gap notes for unverified premises or unavailable sources.",
                ],
                "refined_summary": [
                    "type": "string",
                    "description": "Tight, accurate summary consistent with only the verified findings (empty string to keep draft summary as-is).",
                ],
                "refined_recommendations": [
                    "type": "string",
                    "description": "Concrete recommendations grounded in verified findings (empty string to keep draft recommendations as-is).",
                ],
            ],
        ]
    }

    static func documentVerificationPrompt(
        question: String,
        draft: ResearchDocument.Answer,
        checks: [ResearchClaimVerifier.ClaimCheck],
        limitationNote: String?
    ) -> String {
        let claimsBlock = checks.filter { $0.deterministicFailure == nil }.map { check in
            """
            CLAIM \(check.id) [\(check.label.rawValue)]: \(check.claimText)
            SOURCES: \(check.sources.joined(separator: ", "))
            VERBATIM EXCERPTS:
            \(check.excerpts.isEmpty ? "(no excerpt available)" : check.excerpts)
            """
        }.joined(separator: "\n\n---\n\n")
        return """
            Question:
            \(question)

            Draft Summary:
            \(draft.summary)

            Draft Recommendations:
            \(draft.recommendations)
            \(limitationNote.map { "\nSource/Tool Limitation Note: \($0)\n" } ?? "")
            Check every claim below strictly against its VERBATIM EXCERPTS. Return one verdict per CLAIM id.
            If any claim is marked "unsupported", also refine `refined_summary` and `refined_recommendations` so they do not rely on the unsupported claim (otherwise return "" for unchanged fields). Add up to 3 concise gap strings in `gaps` if important premises or sources remain unverified.

            \(claimsBlock)
            """
    }

    static var commentVerificationSchema: [String: Any] {
        [
            "type": "object",
            "additionalProperties": false,
            "required": ["verdicts", "gaps"],
            "properties": [
                "verdicts": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "additionalProperties": false,
                        "required": ["id", "status", "reason"],
                        "properties": [
                            "id": ["type": "string"],
                            "status": ["type": "string", "enum": ["supported", "unsupported"]],
                            "reason": ["type": "string"],
                        ],
                    ],
                ],
                "gaps": [
                    "type": "array",
                    "items": ["type": "string"],
                    "description": "Zero to two concise unverified-gap notes if the comment touches unavailable sources.",
                ],
            ],
        ]
    }

    static func commentVerificationPrompt(
        comment: String,
        originalSection: String,
        revisedSection: String,
        checks: [ResearchClaimVerifier.ClaimCheck],
        limitationNote: String?
    ) -> String {
        let claimsBlock = checks.filter { $0.deterministicFailure == nil }.map { check in
            """
            CLAIM \(check.id) [\(check.label.rawValue)]: \(check.claimText)
            SOURCES: \(check.sources.joined(separator: ", "))
            VERBATIM EXCERPTS:
            \(check.excerpts.isEmpty ? "(no excerpt available)" : check.excerpts)
            """
        }.joined(separator: "\n\n---\n\n")
        return """
            User Comment:
            \(comment)

            Original Section:
            \(String(originalSection.prefix(3000)))

            Revised Section:
            \(String(revisedSection.prefix(4000)))
            \(limitationNote.map { "\nSource/Tool Limitation Note: \($0)\n" } ?? "")
            Check every CLAIM below strictly against its VERBATIM EXCERPTS. Return one verdict per CLAIM id.
            Add a short gap string in `gaps` only if the comment asks about something that remained unverified or unavailable.

            \(claimsBlock)
            """
    }
}
