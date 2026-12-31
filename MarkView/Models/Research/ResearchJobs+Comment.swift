import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Revising a section of a research document with a comment (I-6, DEC-017, REQ-008).
extension ResearchJobs {
    /// Structured answer returned by the low-effort claim-verification pass for Revise With Comment (REQ-008).
    private struct CommentVerificationAnswer: Decodable, Sendable {
        var verdicts: [ResearchClaimVerifier.Verdict]
        var gaps: [String]
    }

    /// One comment as it was made: the document as it was then and the section it is about.
    private struct CommentTask {
        let file: URL
        let root: URL
        let passage: String
        let comment: String
        let document: String
        let original: String
        let profile: ResolvedResearchProfile
    }

    /// The AI revises the smallest section containing `passage` according to `comment` using the
    /// evidence-backed deep workflow with claim-level source verification.
    func comment(on passage: String, comment: String, in file: URL) {
        guard let root = project.root else { return }
        guard !isRunning(on: file) else {
            message = "Another research job is working on \(file.lastPathComponent); comment when it has finished."
            return
        }
        guard host?.saveBeforeResearch(file, action: "revising it with your comment") == true else { return }
        guard let current = try? String(contentsOf: file, encoding: .utf8),
              let range = ResearchDocument.enclosingSection(of: passage, in: current) else {
            message = "The selected text was not found under a heading of \(file.lastPathComponent); select text inside a section."
            return
        }
        guard let profile = resolveProfile(root: root, taskName: "research comment revision") else { return }
        let task = CommentTask(file: file, root: root, passage: passage, comment: comment, document: current,
                               original: String(current[range]), profile: profile)
        launch(kind: .comment, file: file, title: "Comment: " + Self.title(comment)) { job in await self.runComment(task, job: job) }
    }

    /// Runs the job's stages; returns the message to show (nil = none).
    private func runComment(_ task: CommentTask, job: JobHandle) async -> String? {
        let web = task.profile.webTuple
        let targets = FrontMatter.split(task.document).0.strings("targets")
        let scope = await ResearchScope.files(root: task.root, always: targets)
        let prompt = ResearchPrompt.deepComment(document: task.document, section: task.original, passage: task.passage,
                                                comment: task.comment,
                                                reach: .init(scope: scope, web: web.allowed))
        let outcome = await job.run(AgentRun(prompt: prompt, root: task.root, web: web.allowed, toolOverride: task.profile.tool,
                                             operation: .researchComment))
        if let failure = outcome.failure { return "The comment was not applied: \(failure). The document is unchanged." }
        let revised = ResearchPrompt.revisedSection(outcome.text, original: task.original)
        guard !revised.isEmpty else { return "The assistant returned no revised text; the document is unchanged." }
        let checked = await verifiedRevision(revised, of: outcome, task: task, job: job)
        return save(checked, webQueries: outcome.queries, task: task)
    }

    /// The revised section with its claims checked against the cited sources and the gaps listed under it.
    private func verifiedRevision(_ revised: String, of outcome: JobOutcome, task: CommentTask, job: JobHandle) async -> String {
        let web = task.profile.webTuple
        let exists = Self.existsIn(task.root)
        let preChecked = ResearchDocument.checkingLabels(in: revised, pathExists: exists)
        let extractedFindings = Self.extractLabelledItems(from: preChecked)
        let checks = ResearchClaimVerifier.prepareDocumentClaims(
            findings: extractedFindings,
            root: task.root,
            pathExists: exists,
            web: .init(allowed: web.allowed, urlsFetched: outcome.urls,
                       preservedExternalClaims: Self.existingExternalClaims(in: task.original))
        )
        var verdicts: [ResearchClaimVerifier.Verdict] = []
        var gaps: [String] = []
        if !Task.isCancelled, checks.contains(where: { $0.deterministicFailure == nil }) {
            job.update("Verifying revised claims against sources")
            let verifyPrompt = ResearchPrompt.commentVerificationPrompt(
                comment: task.comment,
                originalSection: task.original,
                revisedSection: preChecked,
                checks: checks,
                limitationNote: Self.incompleteReason(outcome, web: web) ?? web.note
            )
            let ask = StructuredAsk(prompt: verifyPrompt, system: ResearchPrompt.claimVerificationSystem,
                                    schema: ResearchPrompt.commentVerificationSchema, root: task.root,
                                    toolOverride: task.profile.tool, operation: .researchComment, detail: "verify")
            if let verified: CommentVerificationAnswer = await job.runStructured(ask) {
                verdicts = verified.verdicts
                gaps = verified.gaps
            }
        }
        let checked = Self.applyCommentVerdicts(
            to: preChecked,
            extractedFindings: extractedFindings,
            checks: checks,
            verdicts: verdicts,
            pathExists: exists
        )
        if let webGap = outcome.webRefused ?? web.unavailable {
            gaps.insert("Source gap: \(webGap).", at: 0)
        }
        return Self.appendingGaps(gaps, to: checked)
    }

    /// Each gap the section does not mention yet becomes an open assumption at its end.
    private static func appendingGaps(_ gaps: [String], to section: String) -> String {
        var checked = section
        for gap in gaps {
            let cleaned = gap.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, !ResearchDocument.plain(checked).contains(ResearchDocument.plain(cleaned)) else { continue }
            let formatted = cleaned.hasPrefix("[") ? cleaned : "[\(ResearchDocument.Label.openAssumption.rawValue)] \(cleaned)"
            checked += "\n- " + formatted
        }
        return checked
    }

    /// Written only when the section is still the one the AI saw (DEC-017).
    private func save(_ revision: String, webQueries: [String], task: CommentTask) -> String? {
        let file = task.file, original = task.original
        guard let latest = try? String(contentsOf: file, encoding: .utf8),
              let now = latest.range(of: original) else {
            return "The section changed while the AI worked; nothing was overwritten. Comment again on the current text."
        }
        guard let updated = ResearchDocument.replacing(now, in: latest, with: revision, webQueries: webQueries) else {
            return "\(file.lastPathComponent) has front matter the app cannot rewrite safely (comments?); the comment was not applied."
        }
        do { try AtomicFile.write(Data(updated.utf8), to: file) } catch {
            return "Could not save the revision: \(error.localizedDescription)"
        }
        documentRewritten(file, content: updated) { tabText in
            tabText.range(of: original).flatMap { ResearchDocument.replacing($0, in: tabText, with: revision, webQueries: webQueries) }
        }
        return nil
    }

    private static func existingExternalClaims(in section: String) -> Set<String> {
        var out = Set<String>()
        for item in extractLabelledItems(from: section) {
            if let parsed = ResearchDocument.parsedLabel(of: item), parsed.label == .externalFact {
                out.insert(ResearchDocument.plain(parsed.body))
            }
        }
        return out
    }

    private static func extractLabelledItems(from markdown: String) -> [String] {
        var items: [String] = []
        for line in markdown.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            for marker in ["- ", "* ", "+ "] where trimmed.hasPrefix(marker) {
                let rest = String(trimmed.dropFirst(marker.count))
                if ResearchDocument.parsedLabel(of: rest) != nil { items.append(rest) }
            }
        }
        return items
    }

    private static func applyCommentVerdicts(
        to markdown: String,
        extractedFindings: [String],
        checks: [ResearchClaimVerifier.ClaimCheck],
        verdicts: [ResearchClaimVerifier.Verdict],
        pathExists: (String) -> Bool
    ) -> String {
        let updatedFindings = ResearchClaimVerifier.applyDocumentVerdicts(
            findings: extractedFindings,
            checks: checks,
            verdicts: verdicts,
            pathExists: pathExists
        )
        var replacements: [String: String] = [:]
        for (old, new) in zip(extractedFindings, updatedFindings) where old != new {
            replacements[old] = new
        }
        guard !replacements.isEmpty else { return markdown }
        return markdown.components(separatedBy: "\n").map { line in
            let indent = String(line.prefix { $0 == " " })
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            for marker in ["- ", "* ", "+ "] where trimmed.hasPrefix(marker) {
                let body = String(trimmed.dropFirst(marker.count))
                if let replacement = replacements[body] { return indent + marker + replacement }
            }
            return line
        }.joined(separator: "\n")
    }
}
