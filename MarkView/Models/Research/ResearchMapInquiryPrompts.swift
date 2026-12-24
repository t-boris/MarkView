import Foundation

extension ResearchMapPrompt {
    // MARK: - Evidence-Backed Deep Research Map Prompts (REQ-008, I-5)

    struct InquiryPlan: Decodable, Sendable {
        struct Branch: Decodable, Sendable {
            var ref: String
            var title: String
            var angle: String
            var focus: String
            var needsWeb: Bool
        }
        var rootTitle: String
        var branches: [Branch]
    }

    static var inquiryPlanSchema: [String: Any] {
        [
            "type": "object",
            "additionalProperties": false,
            "required": ["rootTitle", "branches"],
            "properties": [
                "rootTitle": ["type": "string", "description": "Crisp central map title, at most 8 words, never a verbatim copy of the question."],
                "branches": [
                    "type": "array",
                    "minItems": 2,
                    "maxItems": 3,
                    "items": [
                        "type": "object",
                        "additionalProperties": false,
                        "required": ["ref", "title", "angle", "focus", "needsWeb"],
                        "properties": [
                            "ref": ["type": "string", "description": "Short unique ASCII slug like arch, risks, alternatives."],
                            "title": ["type": "string", "description": "Branch title, at most 8 words."],
                            "angle": ["type": "string", "description": "One sentence explaining this distinct line of inquiry."],
                            "focus": ["type": "string", "description": "Specific repository files/modules or external topics this inquiry should verify."],
                            "needsWeb": ["type": "boolean", "description": "True only when web search is allowed and this branch requires external facts."],
                        ],
                    ],
                ],
            ],
        ]
    }

    static func inquiryPlanSystem(web: Bool, languageLine: String) -> String {
        """
        You are a research planner working inside a software repository. Decompose the research question into \
        2 to 3 distinct, non-overlapping lines of inquiry that together answer the question thoroughly without \
        duplicating effort. Do a quick, lightweight look at the targets and repository layout — do NOT do deep \
        reading yet (parallel inquiry agents will do the deep investigation next).
        \(web ? "Web search is permitted for branches that genuinely require external facts (set needsWeb: true only for those)." : "Web search is disabled or unavailable: set needsWeb to false for every branch.")
        \(languageLine)
        Never modify files. Answer with the JSON object only.
        """
    }

    static func inquiryPlanPrompt(question: String, targets: [String], attachments: [String], scope: String) -> String {
        var prompt = "Research question:\n\n\(question)\n\n"
        if !targets.isEmpty {
            prompt += "Target documents (primary focus):\n" + targets.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        }
        if !attachments.isEmpty {
            prompt += "Attachments:\n" + attachments.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        }
        prompt += """
            Produce 2 to 3 complementary, non-overlapping lines of inquiry (e.g., current codebase reality & constraints, \
            implementation/architectural options or root causes, verification/risks/gaps or external comparisons when web is allowed).

            """
        return prompt + scope
    }

    /// The line of inquiry one parallel agent is given, and those of the others.
    struct InquiryAssignment {
        var question: String
        var branchID: String
        var branch: InquiryPlan.Branch
        var otherBranches: [String]
    }

    /// What an agent can read: the target documents, the attachments and the analysis scope text.
    struct InquiryInputs {
        var targets: [String]
        var attachments: [String]
        var scope: String
    }

    static func inquiryBranch(_ assignment: InquiryAssignment, inputs: InquiryInputs,
                              limits: ResearchMapRun.Limits, web: Bool) -> String {
        var prompt = """
            Overall research question:
            \(assignment.question)

            Your assigned line of inquiry (branch node id: \(assignment.branchID), title: "\(assignment.branch.title)"):
            Angle: \(assignment.branch.angle)
            Focus: \(assignment.branch.focus)

            Other lines of inquiry running in parallel (do NOT duplicate them):
            \(assignment.otherBranches.isEmpty ? "(none)" : assignment.otherBranches.map { "- \($0)" }.joined(separator: "\n"))

            """
        if !inputs.targets.isEmpty {
            prompt += "Target documents:\n" + inputs.targets.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        }
        if !inputs.attachments.isEmpty {
            prompt += "Attachments:\n" + inputs.attachments.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        }
        prompt += """
            Investigate ONLY your assigned line of inquiry deeply using your permitted tools.
            - Focus tightly on your assigned `Focus` files/modules first; stop searching once your angle has direct primary-source evidence (do not crawl unrelated parts of the repository).
            - Read primary files before asserting any Project fact. ALWAYS cite the FULL workspace-relative path and exact line range from the Analysis scope in `source` (e.g. `MarkView/Models/AI/CLICompletion.swift:180-195`, NEVER a bare filename), and keep each evidence item atomic to the cited lines.
            - \(web ? "Use web search only for generic external facts and cite exact opened URLs in `source` for External fact." : "Web search is NOT available for this inquiry: never emit External fact; label general knowledge as AI inference and record missing external data as Open assumption.")
            - Write NODE lines ONLY (never write a ROOT line). Attach your direct findings to "parent":"\(assignment.branchID)" (2 to 4 children) and at most 1 deeper level where essential (at most \(limits.nodes) nodes total).
            - Include explicit Open assumption evidence when something important cannot be verified from available sources.

            """
        return prompt + inputs.scope
    }

    struct MapSynthesis: Decodable, Sendable {
        struct Connection: Decodable, Sendable {
            var from: String
            var to: String
        }
        var rootDescription: String
        var connections: [Connection]
        var gaps: [String]
        var verdicts: [ResearchClaimVerifier.Verdict]
    }

    static var mapSynthesisSchema: [String: Any] {
        [
            "type": "object",
            "additionalProperties": false,
            "required": ["rootDescription", "connections", "gaps", "verdicts"],
            "properties": [
                "rootDescription": ["type": "string", "description": "Concise 2-4 sentence Markdown synthesis integrating all lines of inquiry and concrete conclusions, grounded ONLY in supported evidence."],
                "connections": [
                    "type": "array",
                    "maxItems": 6,
                    "items": [
                        "type": "object",
                        "additionalProperties": false,
                        "required": ["from", "to"],
                        "properties": [
                            "from": ["type": "string"],
                            "to": ["type": "string"],
                        ],
                    ],
                ],
                "gaps": [
                    "type": "array",
                    "maxItems": 4,
                    "items": ["type": "string"],
                    "description": "Concrete Open assumption gap notes for unverified premises, failed branches, or unavailable sources.",
                ],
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
            ],
        ]
    }

    static func mapSynthesisPrompt(
        question: String,
        map: ResearchMap,
        checks: [ResearchClaimVerifier.ClaimCheck],
        branchGaps: [String]
    ) -> String {
        let nodeSummaries = map.nodes.dropFirst().prefix(45).map { node in
            let desc = String(node.description.replacingOccurrences(of: "\n", with: " ").prefix(240))
            return "- \(node.id) [parent: \(node.parent)] \(node.title): \(desc)"
        }.joined(separator: "\n")
        let claimsBlock = checks.filter { $0.deterministicFailure == nil }.map { check in
            """
            CLAIM \(check.id) [\(check.label.rawValue)]: \(check.claimText)
            SOURCES: \(check.sources.joined(separator: ", "))
            VERBATIM EXCERPTS:
            \(check.excerpts.isEmpty ? "(no excerpt available)" : check.excerpts)
            """
        }.joined(separator: "\n\n---\n\n")
        let gapsBlock = branchGaps.isEmpty ? "(none)" : branchGaps.map { "- \($0)" }.joined(separator: "\n")
        return """
            Research question:
            \(question)

            Map nodes collected across distinct lines of inquiry:
            \(nodeSummaries)

            Recorded branch / source gaps:
            \(gapsBlock)

            Tasks:
            1. Write `rootDescription`: a concise, evidence-backed synthesis answering the question across all lines of inquiry (relying only on supported claims).
            2. Propose up to 4 meaningful cross-branch `connections` using exact node ids (`n...`) linking related findings across DIFFERENT branches.
            3. Return one strict verdict per CLAIM id below, checking each factual claim strictly against its VERBATIM EXCERPTS.
            4. Add up to 3 concise `gaps` for remaining unverified premises or unavailable sources.

            \(claimsBlock.isEmpty ? "(no factual claims to verify)" : claimsBlock)
            """
    }
}
