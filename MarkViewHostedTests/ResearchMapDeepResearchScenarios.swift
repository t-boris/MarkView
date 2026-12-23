import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension DeepResearchSuite {
    func checkRepositoryWebOptOut(_ jobs: ResearchJobs, webDisabledKey: SettingsKey<Bool>) {
        ProjectAIChoice.update(sandbox) { $0.backend = copilot.rawValue }
        Settings.standard.set(true, for: webDisabledKey)
        let disabledProfile = jobs.resolveProfile(root: sandbox, taskName: "research", isAvailable: { _ in true })
        check(disabledProfile == ResolvedResearchProfile(
            tool: copilot,
            webAllowed: false,
            webUnavailable: nil,
            webNote: "Web search: disabled for this repository, so the research is repository-only."
        ) && prompts.asked.isEmpty, "repo web opt-out skips capability prompt and keeps selected tool repo-only")
    }

    func checkProviderSubstitution(_ jobs: ResearchJobs, webDisabledKey: SettingsKey<Bool>) {
        Settings.standard.set(false, for: webDisabledKey)
        prompts.script = [.press("Continue with Copilot")]
        let declinedProfile = jobs.resolveProfile(root: sandbox, taskName: "research", isAvailable: { $0 == claude || $0 == copilot })
        check(declinedProfile?.tool == copilot && declinedProfile?.webAllowed == false && declinedProfile?.webUnavailable != nil,
              "declining substitution keeps GitHub Copilot with repository-only fallback")

        prompts.script = [.press("Use Claude Code for This Run")]
        let confirmedProfile = jobs.resolveProfile(root: sandbox, taskName: "research", isAvailable: { $0 == claude || $0 == copilot })
        check(confirmedProfile?.tool == claude && confirmedProfile?.webAllowed == true,
              "explicit user confirmation switches to compatible web-capable provider")

        prompts.script = [.press("Cancel")]
        let cancelledProfile = jobs.resolveProfile(root: sandbox, taskName: "research", isAvailable: { $0 == claude || $0 == copilot })
        check(cancelledProfile == nil, "cancelling capability prompt aborts job cleanly")
    }

    func installScriptedAssistant() {
        let assistant = self.assistant
        AIAssistantRunner.setTestRunner { request, onText, _ in
            let text = assistant.answer(label: request.label, prompt: request.prompt)
            onText?(text)
            let structured: Any? = request.jsonSchema != nil ? (try? JSONSerialization.jsonObject(with: Data(text.utf8))) : nil
            return try CLICompletion.Result(text: text, structured: structured, inputTokens: 100, outputTokens: 50, costUSD: 0.002)
        }
    }

    func waitUntilIdle(_ jobs: ResearchJobs, _ timeout: TimeInterval = 5.0) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !jobs.jobs.isEmpty && Date() < end {
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        return jobs.jobs.isEmpty
    }

    func checkNewResearch(_ jobs: ResearchJobs) async {
        jobs.start(question: "How does LaunchRunner work?", relativePath: "docs/research/2026-11-25-launch.research-map.md", targets: [], attachments: [])
        check(await waitUntilIdle(jobs), "S1 deep new-research job finishes")
        let s1File = sandbox.appendingPathComponent("docs/research/2026-11-25-launch.research-map.md")
        let s1Text = (try? String(contentsOf: s1File, encoding: .utf8)) ?? ""
        if case .success(let s1Map) = ResearchMap.parse(s1Text) {
            check(s1Map.root?.title == "Launch Flag Handling", "S1 sets synthesized root title")
            check(s1Map.nodes.count >= 5, "S1 seeds distinct inquiry branches and child findings (count: \(s1Map.nodes.count))")
            check(!s1Map.links.isEmpty, "S1 synthesis adds cross-branch links")
            let allEv = s1Map.nodes.flatMap(\.evidence)
            check(allEv.contains { $0.label == .projectFact && $0.text.contains("handleLaunch") }, "S1 keeps verified Project fact")
            check(allEv.contains { $0.label == .aiInference && $0.text.contains("Not present in excerpt") }, "S1 demotes unsupported Project fact with verdict reason")
            check(allEv.contains { $0.label == .openAssumption && $0.text.contains("Caller timeout") }, "S1 records verification gaps as Open assumption")
        } else {
            check(false, "S1 output parses as valid ResearchMap")
        }
    }

    func checkDeepenedResearch(_ jobs: ResearchJobs) async {
        let followDoc = sandbox.appendingPathComponent("docs/research/2026-11-25-existing.md")
        write("""
        ---
        type: research
        id: 2026-11-25-existing
        status: complete
        question: Initial question
        web_queries: []
        ---

        # Initial question

        ## Summary

        Initial summary.

        ## Findings

        - [Project fact] `handleLaunch` exists in `src/launch.swift:4`.
        - [AI inference] Untouched inference stays intact.

        ## Recommendations

        Initial rec.
        """, to: followDoc)
        jobs.followUp(followDoc, question: "Does handleLaunch retry?", retry: nil)
        check(await waitUntilIdle(jobs), "S2 deep follow-up finishes")
        let s2Text = (try? String(contentsOf: followDoc, encoding: .utf8)) ?? ""
        check(s2Text.contains("Follow-up verified flag mapping and found no retry loop."), "S2 adopts refined summary when unsupported claim is demoted")
        check(s2Text.contains("[AI inference] `handleLaunch` retries failed calls in `src/launch.swift:4`. *(labelled as inference: No retry loop in excerpt)*"),
              "S2 demotes unsupported Project fact with verification verdict")
        check(s2Text.contains("[Open assumption] Error propagation to callers was not verified"), "S2 preserves explicit verification gap")
    }

    func checkRetriedResearch(_ jobs: ResearchJobs) async {
        let retryDoc = sandbox.appendingPathComponent("docs/research/2026-11-25-retry.md")
        write(Self.incompleteDoc, to: retryDoc)
        let retryTarget = ResearchDocument.unresolved(ResearchDocument.sections(Self.incompleteDoc)).first!
        jobs.followUp(retryDoc, question: retryTarget.question, retry: retryTarget)
        check(await waitUntilIdle(jobs), "S3 deep retry finishes")
        let s3Text = (try? String(contentsOf: retryDoc, encoding: .utf8)) ?? ""
        check(FrontMatter.split(s3Text).0.string("status") == "complete", "S3 resolves incomplete document to complete")
        check(assistant.prompt(for: "research:retry")?.contains("cancelled after 1:10") == true, "S3 retry prompt carries prior incomplete failure reason")
        check(s3Text.contains("Document the `--no-web` invariant."), "S3 supplies previously missing Recommendations")
    }

    func checkCommentedResearch(_ jobs: ResearchJobs) async {
        let commentDoc = sandbox.appendingPathComponent("docs/research/2026-11-25-comment.md")
        write("""
        ---
        type: research
        id: 2026-11-25-comment
        status: complete
        question: Initial question
        web_queries: []
        ---

        # Initial question

        ## Summary

        Summary text.

        ## Findings

        - [Project fact] `handleLaunch` exists in `src/launch.swift:4`.
        - [AI inference] Untouched inference stays intact.

        ## Recommendations

        Rec text.
        """, to: commentDoc)
        jobs.comment(on: "handleLaunch exists", comment: "Verify whether handleLaunch caches responses.", in: commentDoc)
        check(await waitUntilIdle(jobs), "S4 deep comment revision finishes")
        let s4Text = (try? String(contentsOf: commentDoc, encoding: .utf8)) ?? ""
        check(s4Text.contains("Untouched inference stays intact."), "S4 preserves untouched findings")
        check(s4Text.contains("[AI inference] `handleLaunch` caches responses in `src/launch.swift:4`. *(labelled as inference: No caching in src/launch.swift)*"),
              "S4 demotes unsupported new factual claim in revised section")
        check(s4Text.contains("[Open assumption] Cache layer lives elsewhere"), "S4 appends explicit verification gap")
    }

    func checkExecutedStages() {
        let labelsSnapshot = assistant.labels
        for expected in ["research:plan", "research:branch:flags", "research:branch:gaps", "research:verify",
                         "research:followup", "research:followup:verify",
                         "research:retry", "research:retry:verify",
                         "research:comment", "research:comment:verify"] {
            check(labelsSnapshot.contains(expected), "executed expected stage \(expected) (labels: \(labelsSnapshot))")
        }
    }
}
