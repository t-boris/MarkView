import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The assistant of the deep research test: one fixed answer per stage, and what each stage was asked. The runner calls it from any
/// thread, so what it records is behind a lock.
final class ScriptedResearchAssistant: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedLabels: [String] = []
    private var recordedPrompts: [String: String] = [:]

    var labels: [String] { lock.withLock { recordedLabels } }

    func prompt(for label: String) -> String? { lock.withLock { recordedPrompts[label] } }

    func answer(label: String, prompt: String) -> String {
        lock.withLock {
            recordedLabels.append(label)
            recordedPrompts[label] = prompt
        }
        if label == "research:verify" { return Self.verification(of: prompt) }
        return Self.fixedAnswers[label] ?? ""
    }

    private static var fixedAnswers: [String: String] {
        [
            "research:plan": plan,
            "research:branch:flags": flagsBranch,
            "research:branch:gaps": gapsBranch,
            "research:followup": followUp,
            "research:followup:verify": followUpVerify,
            "research:retry": retry,
            "research:retry:verify": retryVerify,
            "research:comment": comment,
            "research:comment:verify": commentVerify
        ]
    }

    private static func verification(of prompt: String) -> String {
        // Extract the actual claim IDs from the verification prompt so parallel branch ID order never flakes.
        let promptLines = prompt.components(separatedBy: "\n")
        var verdictEntries: [String] = []
        for line in promptLines where line.hasPrefix("CLAIM ") {
            let rest = line.dropFirst("CLAIM ".count)
            guard let spaceIdx = rest.firstIndex(of: " ") else { continue }
            let claimID = String(rest[..<spaceIdx])
            if line.contains("Unverified semantic claim") {
                verdictEntries.append(#"{"id":"\#(claimID)","status":"unsupported","reason":"Not present in excerpt"}"#)
            } else {
                verdictEntries.append(#"{"id":"\#(claimID)","status":"supported","reason":"Matches L4-L5"}"#)
            }
        }
        return #"{"rootDescription":"LaunchRunner maps web permissions to flags with clear separation of gaps.","connections":[{"from":"n2","to":"n3"}],"verdicts":["# + verdictEntries.joined(separator: ",") + #"],"gaps":["Caller timeout handling was not inspected"]}"#
    }

    private static let plan = #"{"rootTitle":"Launch Flag Handling","branches":[{"ref":"flags","title":"CLI Flag Emission","angle":"How LaunchRunner maps web Bool to flags","focus":"src/launch.swift","needsWeb":false},{"ref":"gaps","title":"Edge Cases and Gaps","angle":"Untested modes and limitations","focus":"src/launch.swift","needsWeb":false}]}"#
    private static let flagsBranch = """
        NODE {"ref":"f1","parent":"n2","title":"handleLaunch mapping","description":"Maps web Bool to flags.","evidence":[{"label":"Project fact","text":"`handleLaunch` returns `--search` or `--no-web`","source":"src/launch.swift:4"},{"label":"Project fact","text":"Unverified semantic claim in `src/launch.swift:4`","source":"src/launch.swift:4"}]}
        """
    private static let gapsBranch = """
        NODE {"ref":"g1","parent":"n3","title":"Missing timeout flag","description":"No timeout option is passed.","evidence":[{"label":"Open assumption","text":"Timeout behaviour depends on caller","source":""}]}
        """
    private static let followUp = """
        ## Summary

        Follow-up deepened launch analysis.

        ## Findings

        - [Project fact] `handleLaunch` maps web flag in `src/launch.swift:4`.
        - [Project fact] `handleLaunch` retries failed calls in `src/launch.swift:4`.

        ## Recommendations

        Keep flag mapping centralized.
        """
    private static let followUpVerify = #"{"verdicts":[{"id":"f0","status":"supported","reason":"Matches L4-L5"},{"id":"f1","status":"unsupported","reason":"No retry loop in excerpt"}],"gaps":["Error propagation to callers was not verified"],"refined_summary":"Follow-up verified flag mapping and found no retry loop.","refined_recommendations":"Add tests for both web flag branches."}"#
    private static let retry = """
        ## Summary

        Completed retry of LaunchRunner behavior.

        ## Findings

        - [Project fact] `handleLaunch` returns `--search` or `--no-web` in `src/launch.swift:4`.
        - [Open assumption] Web search remained disabled by repository settings.

        ## Recommendations

        Document the `--no-web` invariant.
        """
    private static let retryVerify = #"{"verdicts":[{"id":"f0","status":"supported","reason":"Matches L4-L5"}],"gaps":[],"refined_summary":"","refined_recommendations":""}"#
    private static let comment = """
        ## Findings

        - [Project fact] `handleLaunch` maps web flag in `src/launch.swift:4`.
        - [Project fact] `handleLaunch` caches responses in `src/launch.swift:4`.
        - [AI inference] Untouched inference stays intact.
        """
    private static let commentVerify = #"{"verdicts":[{"id":"f0","status":"supported","reason":"Matches L4-L5"},{"id":"f1","status":"unsupported","reason":"No caching in src/launch.swift"}],"gaps":["Cache layer lives elsewhere"]}"#
}
