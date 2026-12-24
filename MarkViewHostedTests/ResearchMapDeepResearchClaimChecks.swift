import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension DeepResearchSuite {
    func writeLaunchSource() {
        let repoFile = sandbox.appendingPathComponent("src/launch.swift")
        write("""
        import Foundation

        enum LaunchRunner {
            static func handleLaunch(web: Bool) -> [String] {
                web ? ["--search"] : ["--no-web"]
            }
        }
        """, to: repoFile)
    }

    func checkDocumentClaimPreparation() {
        findings = [
            "[Project fact] `handleLaunch` controls web flags in `src/launch.swift:4`.",
            "[Project fact] Out-of-range claim at `src/launch.swift:999`.",
            "[Project fact] Calls `ghostHelper` in `src/launch.swift:4`.",
            "[External fact] Upstream says X at https://example.com/spec.",
            "[External fact] Pre-existing external fact at https://example.com/kept.",
            "[AI inference] Likely requires a restart.",
            "[Open assumption] Runtime latency was not measured."
        ]
        let preserved: Set<String> = [ResearchDocument.plain("Pre-existing external fact at https://example.com/kept.")]
        documentChecks = ResearchClaimVerifier.prepareDocumentClaims(
            findings: findings,
            root: sandbox,
            pathExists: exists,
            web: .init(allowed: false, urlsFetched: [], preservedExternalClaims: preserved)
        )
        let byID = Dictionary(uniqueKeysWithValues: documentChecks.map { ($0.id, $0) })
        check(byID["f0"]?.deterministicFailure == nil && (byID["f0"]?.excerpts.contains("handleLaunch") == true),
              "valid Project fact passes deterministic checks and reads verbatim excerpt")
        check(byID["f1"]?.deterministicFailure?.contains("exceeds") == true,
              "out-of-range cited line fails deterministically")
        check(byID["f2"]?.deterministicFailure?.contains("ghostHelper") == true,
              "missing backticked symbol fails deterministically")
        check(byID["f3"]?.deterministicFailure?.contains("not permitted or available") == true,
              "new External fact when web is disabled fails deterministically")
        check(byID["f4"]?.deterministicFailure == nil,
              "pre-existing External fact preserved during comment revision is not penalised when web is disabled")
    }
}

extension DeepResearchSuite {
    static let incompleteDoc = """
    ---
    type: research
    id: 2026-11-25-retry-sample
    status: incomplete
    question: How does LaunchRunner handle web flags?
    web_queries: []
    ---

    # How does LaunchRunner handle web flags?

    > ⚠️ Incomplete: cancelled after 1:10; web search unavailable

    ## Question

    How does LaunchRunner handle web flags?

    ## Summary

    Partial summary before cancellation.

    ## Findings

    - [Project fact] `handleLaunch` toggles flags in `src/launch.swift:4`.
    - [Project fact] Bad line citation at `src/launch.swift:999`.

    ## Sources

    - `src/launch.swift`
    """

    func checkDocumentClaimVerdicts() {
        let verifiedFindings = ResearchClaimVerifier.applyDocumentVerdicts(
            findings: findings,
            checks: documentChecks,
            verdicts: [
                ResearchClaimVerifier.Verdict(id: "f0", status: "supported", reason: "Matches L4"),
                ResearchClaimVerifier.Verdict(id: "f4", status: "supported", reason: "Preserved")
            ],
            pathExists: exists
        )
        check(verifiedFindings[0].hasPrefix("[Project fact]"), "supported Project fact stays Project fact")
        check(verifiedFindings[1].hasPrefix("[AI inference]") && verifiedFindings[1].contains("exceeds"), "out-of-range claim demoted with reason")
        check(verifiedFindings[2].hasPrefix("[AI inference]") && verifiedFindings[2].contains("ghostHelper"), "missing-symbol claim demoted with reason")
        check(verifiedFindings[3].hasPrefix("[AI inference]") && verifiedFindings[3].contains("not permitted"), "unpermitted External fact demoted with reason")
        check(verifiedFindings[4].hasPrefix("[External fact]"), "preserved External fact stays External fact")
        check(verifiedFindings[5].hasPrefix("[AI inference]"), "AI inference stays distinguishable")
        check(verifiedFindings[6].hasPrefix("[Open assumption]"), "Open assumption stays distinguishable")
    }

    func checkIncompleteContext() {
        let sections = ResearchDocument.sections(Self.incompleteDoc)
        let unresolved = ResearchDocument.unresolved(sections)
        check(unresolved.count == 1, "finds the single unresolved incomplete section")
        let incompleteCtx = ResearchDocument.extractIncompleteContext(from: unresolved[0])
        check(incompleteCtx.reasons.contains { $0.contains("cancelled after 1:10") }, "extracts exact incomplete failure reason")
        check(incompleteCtx.preservedFindings.count == 2, "extracts existing partial findings")
        check(incompleteCtx.missingParts.contains("Recommendations"), "detects missing Recommendations section")
    }

    func checkMapClaims() {
        var testMap = ResearchMap.new(id: "m1", question: "Q", created: "2026-11-25", targets: [], attachments: [])
        _ = try? testMap.addNode(parent: testMap.root!.id, draft: ResearchMap.Draft(
            title: "Launch",
            description: "Desc",
            evidence: [
                ResearchMap.verifiedContent(.init(label: .projectFact, text: "`handleLaunch` returns flags", source: "src/launch.swift:4"), root: sandbox, pathExists: exists, webAllowed: false),
                ResearchMap.verifiedContent(.init(label: .projectFact, text: "Wrong line", source: "src/launch.swift:888"), root: sandbox, pathExists: exists, webAllowed: false),
                ResearchMap.verifiedContent(.init(label: .externalFact, text: "Web claim", source: "https://example.com"), root: sandbox, pathExists: exists, webAllowed: false),
                ResearchMap.Evidence(label: .openAssumption, text: "Unverified latency", source: "")
            ]
        ))
        let childNode = testMap.nodes[1]
        check(childNode.evidence[0].label == .projectFact, "valid map Project fact stays Project fact")
        check(childNode.evidence[1].label == .aiInference && childNode.evidence[1].text.contains("exceeds"), "out-of-range map claim demoted")
        check(childNode.evidence[2].label == .aiInference && childNode.evidence[2].text.contains("not permitted"), "unpermitted map External fact demoted")
        check(childNode.evidence[3].label == .openAssumption, "map Open assumption preserved")
        let mapChecks = testMap.prepareClaimChecks(root: sandbox, pathExists: exists, webAllowed: false, urlsFetched: [])
        check(mapChecks.count == 1 && mapChecks[0].id == "\(childNode.id):0", "only remaining factual map claims are sent to semantic verification")
        testMap.applyClaimVerdicts(checks: mapChecks, verdicts: [
            ResearchClaimVerifier.Verdict(id: "\(childNode.id):0", status: "unsupported", reason: "Excerpt contradicts claim")
        ])
        check(testMap.nodes[1].evidence[0].label == .aiInference && testMap.nodes[1].evidence[0].text.contains("Excerpt contradicts claim"),
              "map claim-verification verdict demotes unsupported claim with reason")
    }
}
