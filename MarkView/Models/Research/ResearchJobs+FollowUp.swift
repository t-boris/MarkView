import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Continue / deepen and retry of a research document (I-5, REQ-008).
extension ResearchJobs {
    /// Opens the "Continue / deepen" sheet; unsaved edits must be saved first (DEC-014).
    func requestFollowUp(for file: URL) {
        guard host?.saveBeforeResearch(file, action: "continuing the research") == true else { return }
        followUp = FollowUpRequest(file: file)
    }

    /// Structured answer returned by the low-effort claim-verification pass for follow-ups and retries (REQ-008).
    private struct DocumentVerificationAnswer: Decodable, Sendable {
        var verdicts: [ResearchClaimVerifier.Verdict]
        var gaps: [String]
        var refined_summary: String
        var refined_recommendations: String
    }

    /// One follow-up (or, with `retry`, one retry of an incomplete section) as it was asked for.
    private struct FollowUpTask {
        let file: URL
        let root: URL
        let question: String
        let retry: ResearchDocument.Section?
        let profile: ResolvedResearchProfile
    }

    /// Appends an evidence-backed deep follow-up (or, with `retry`, a gap-aware deep retry of that
    /// incomplete section) to `file` (REQ-008, I-6).
    func followUp(_ file: URL, question: String, retry: ResearchDocument.Section?) {
        guard let root = project.root else { return }
        guard host?.saveBeforeResearch(file, action: "continuing the research") == true else { return }
        guard let profile = resolveProfile(root: root, taskName: retry == nil ? "follow-up research" : "research retry") else { return }
        let label = retry.map { "Retry: \($0.name)" } ?? "Follow-up: " + Self.title(question)
        let task = FollowUpTask(file: file, root: root, question: question, retry: retry, profile: profile)
        launch(kind: .followUp, file: file, title: label) { job in await self.runFollowUp(task, job: job) }
    }

    /// Runs the job's stages; returns the message to show (nil = none).
    private func runFollowUp(_ task: FollowUpTask, job: JobHandle) async -> String? {
        guard let current = try? String(contentsOf: task.file, encoding: .utf8) else { return "Could not read \(task.file.lastPathComponent)." }
        job.update("Listing the repository")
        let targets = FrontMatter.split(current).0.strings("targets")
        let scope = await ResearchScope.files(root: task.root, always: targets)
        let web = task.profile.webTuple
        let outcome = await job.run(AgentRun(prompt: Self.prompt(for: task, document: current, scope: scope),
                                             root: task.root, web: web.allowed, toolOverride: task.profile.tool,
                                             operation: task.retry == nil ? .researchFollowup : .researchRetry))
        let answer = await verifiedAnswer(of: outcome, task: task, job: job)
        var run = ResearchDocument.Run(question: task.question, answer: answer)
        run.incomplete = Self.incompleteReason(outcome, web: web)
        run.filesRead = outcome.filesRead(root: task.root)
        run.urlsFetched = outcome.urls
        run.webQueries = outcome.queries
        run.notes = [web.note, web.unavailable.map { "Web search gap: \($0)." }].compactMap { $0 }
        run.noProjectFiles = scope.isEmpty
        return save(run, task: task)
    }

    private static func prompt(for task: FollowUpTask, document: String, scope: [String]) -> String {
        let web = task.profile.webAllowed
        guard let retry = task.retry else {
            return ResearchPrompt.deepFollowUp(document: document, question: task.question, scope: scope, web: web)
        }
        let context = ResearchDocument.extractIncompleteContext(from: retry)
        return ResearchPrompt.deepRetry(document: document, question: task.question, partial: retry.text,
                                        context: context, reach: .init(scope: scope, web: web))
    }

    /// The agent's answer with its claims checked against the cited sources and the gaps listed as findings.
    private func verifiedAnswer(of outcome: JobOutcome, task: FollowUpTask, job: JobHandle) async -> ResearchDocument.Answer {
        let web = task.profile.webTuple
        let exists = Self.existsIn(task.root)
        var answer = ResearchDocument.parseAnswer(outcome.text)
        let checks = ResearchClaimVerifier.prepareDocumentClaims(
            findings: answer.findings,
            root: task.root,
            pathExists: exists,
            web: .init(allowed: web.allowed, urlsFetched: outcome.urls)
        )
        var verdicts: [ResearchClaimVerifier.Verdict] = []
        var verificationGaps: [String] = []
        if outcome.failure == nil, !Task.isCancelled, checks.contains(where: { $0.deterministicFailure == nil }) {
            job.update("Verifying claims against cited sources")
            let verifyPrompt = ResearchPrompt.documentVerificationPrompt(
                question: task.question,
                draft: answer,
                checks: checks,
                limitationNote: Self.incompleteReason(outcome, web: web) ?? web.note
            )
            let ask = StructuredAsk(prompt: verifyPrompt, system: ResearchPrompt.claimVerificationSystem,
                                    schema: ResearchPrompt.documentVerificationSchema, root: task.root,
                                    toolOverride: task.profile.tool,
                                    operation: task.retry == nil ? .researchFollowup : .researchRetry, detail: "verify")
            if let verified: DocumentVerificationAnswer = await job.runStructured(ask) {
                verdicts = verified.verdicts
                verificationGaps = verified.gaps
                Self.refine(&answer, with: verified, checks: checks)
            } else if !Task.isCancelled {
                verificationGaps.append("Automated claim-content verification did not complete; deterministic path/symbol checks were still applied.")
            }
        }
        answer.findings = ResearchClaimVerifier.applyDocumentVerdicts(
            findings: answer.findings,
            checks: checks,
            verdicts: verdicts,
            pathExists: exists
        )
        if let gapReason = Self.incompleteReason(outcome, web: web) {
            verificationGaps.insert("Run gap: \(gapReason).", at: 0)
        }
        Self.appendGaps(verificationGaps, to: &answer.findings)
        return answer
    }

    /// The verifier's rewritten summary and recommendations replace the draft's only when a claim failed.
    private static func refine(_ answer: inout ResearchDocument.Answer, with verified: DocumentVerificationAnswer,
                               checks: [ResearchClaimVerifier.ClaimCheck]) {
        let hadUnsupported = verified.verdicts.contains { $0.status.lowercased() == "unsupported" }
            || checks.contains { $0.deterministicFailure != nil }
        guard hadUnsupported else { return }
        let refinedSummary = verified.refined_summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let refinedRecs = verified.refined_recommendations.trimmingCharacters(in: .whitespacesAndNewlines)
        if !refinedSummary.isEmpty { answer.summary = refinedSummary }
        if !refinedRecs.isEmpty { answer.recommendations = refinedRecs }
    }

    /// Each gap no finding mentions yet becomes an open assumption.
    private static func appendGaps(_ gaps: [String], to findings: inout [String]) {
        for gap in gaps {
            let cleaned = gap.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            let normalized = ResearchDocument.plain(cleaned)
            if !findings.contains(where: { ResearchDocument.plain($0).contains(normalized) }) {
                let formatted = cleaned.hasPrefix("[") ? cleaned : "[\(ResearchDocument.Label.openAssumption.rawValue)] \(cleaned)"
                findings.append(formatted)
            }
        }
    }

    /// Appends the run to the file as it is now, not the copy the job started from (DEC-014).
    private func save(_ run: ResearchDocument.Run, task: FollowUpTask) -> String? {
        let file = task.file
        guard let latest = try? String(contentsOf: file, encoding: .utf8) else { return "\(file.lastPathComponent) is gone; the follow-up was not saved." }
        let number = ResearchDocument.nextFollowUpNumber(latest)
        let section = ResearchDocument.followUpSection(number: number, date: FeatureStore.today, retryOf: task.retry?.name,
                                                       run: run, pathExists: Self.existsIn(task.root))
        guard let updated = ResearchDocument.appending(section, to: latest, webQueries: run.webQueries) else {
            return "\(file.lastPathComponent) has front matter the app cannot rewrite safely (comments?); the follow-up was not saved."
        }
        do { try AtomicFile.write(Data(updated.utf8), to: file) } catch {
            return "Could not save the follow-up: \(error.localizedDescription)"
        }
        documentRewritten(file, content: updated) { tabText in
            ResearchDocument.appending(section, to: tabText, webQueries: run.webQueries)
        }
        return run.incomplete.map { "Follow-up saved as incomplete: \($0)" }
    }
}
