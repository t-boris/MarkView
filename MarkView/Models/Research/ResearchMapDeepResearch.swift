import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The evidence-backed deep research of a new map (REQ-008, I-5): inputs are collected, the question is decomposed into
/// lines of inquiry that are investigated concurrently, the claims are verified against their cited sources and the map is
/// closed with its status.
extension ResearchJobs {
    /// Bounded concurrency for distinct lines of inquiry in deep new-document research (REQ-008).
    private static let maxConcurrentInquiries = 3

    /// What every stage of one new research works with.
    private struct NewResearch {
        let question: String
        let file: URL
        let root: URL
        let profile: ResolvedResearchProfile
        let maps: ResearchMapController
        let job: JobHandle
        var targets: [String] = []
        var attachments: [String] = []
        var scope: [String] = []
        var scopeText = ""
        var web: (allowed: Bool, unavailable: String?, note: String?) { profile.webTuple }
    }

    /// A line of inquiry that has its node in the map.
    private struct SeededBranch: Sendable {
        let id: String
        let branch: ResearchMapPrompt.InquiryPlan.Branch
    }

    private struct BranchResult: Sendable {
        let branchID: String
        let title: String
        let outcome: JobOutcome
        let added: Int
        let lost: Int
    }

    /// What the investigation found out, for the verification and the final status.
    private struct ResearchFindings {
        var fetchedURLs: [String] = []
        var added = 0
        var lost = 0
        var failures: [String] = []
        var webRefusals: [String] = []
        var gaps: [String] = []

        /// Takes in one line of inquiry; returns the gap to note on its node when it did not finish.
        mutating func record(_ result: BranchResult) -> String? {
            added += result.added
            lost += result.lost
            for url in result.outcome.urls where !fetchedURLs.contains(url) { fetchedURLs.append(url) }
            var unfinished: String?
            if let failure = result.outcome.failure {
                failures.append("\(result.title): \(failure)")
                let gap = "Line of inquiry \"\(result.title)\" did not finish (\(failure)); usable evidence from other lines is preserved."
                gaps.append(gap)
                unfinished = gap
            } else if result.added == 0 {
                gaps.append("Line of inquiry \"\(result.title)\" produced no sub-nodes.")
            }
            if let refused = result.outcome.webRefused {
                webRefusals.append("\(result.title): \(refused)")
                gaps.append("Web access refused during \"\(result.title)\" (\(refused)).")
            }
            return unfinished
        }
    }

    // MARK: - New research

    /// Creates the map file at `relativePath` (a free name is chosen if it was taken meanwhile),
    /// opens it in a tab and runs the default evidence-backed deep research workflow across both
    /// Research and Deep Research entry points (shared intake -> `start`).
    func start(question: String, relativePath: String, targets: [URL], attachments: [URL]) {
        guard let host, maps != nil, let root = project.root else { return }
        guard let profile = resolveProfile(root: root, taskName: "research") else { return }
        let file = Self.freeFile(root.appendingPathComponent(relativePath), root: root)
        let id = ResearchDocument.id(forPath: file.path)
        let map = ResearchMap.new(id: id, question: question, created: FeatureStore.today, targets: [], attachments: [])
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try AtomicFile.create(map.markdown(), to: file)
        } catch {
            message = "Could not create the research map: \(error.localizedDescription)"
            return
        }
        host.refreshFileTree()
        host.openFile(file)
        let label = "Research: " + Self.title(question)
        launch(kind: .map, file: file, title: label) { [weak self] job in
            guard let self, let maps = self.maps else { return nil }
            var research = NewResearch(question: question, file: file, root: root, profile: profile, maps: maps, job: job)
            await self.collectInputs(&research, id: id, targets: targets, attachments: attachments)
            return await self.run(research)
        }
    }

    private func collectInputs(_ research: inout NewResearch, id: String, targets: [URL], attachments: [URL]) async {
        let root = research.root
        let targetPaths = await ResearchScope.targetFiles(root: root, targets: targets)
        research.job.update("Copying attachments")
        let copied = Self.copyAttachments(attachments, root: root, id: id)
        research.maps.update(research.file) { map in
            map.targets = targetPaths
            map.attachments = copied
        }
        research.job.update("Listing the repository")
        research.targets = targetPaths
        research.attachments = copied
        research.scope = await ResearchScope.files(root: root, always: targetPaths + copied)
        research.scopeText = ResearchPrompt.scopeText(research.scope)
    }

    private func run(_ research: NewResearch) async -> String? {
        // Stage 1: Decompose into 2–3 distinct, non-overlapping lines of inquiry.
        let plan = await planInquiries(research)
        var findings = ResearchFindings()
        if !Task.isCancelled, let plan, plan.branches.count >= 2 {
            switch seedBranches(plan, research) {
            case .failure(let rejection):
                return "The research map could not be updated: \(rejection.message)"
            case .success(let branches):
                // Stage 2: Explore each distinct line of inquiry concurrently (bounded to maxConcurrentInquiries).
                findings = await investigate(branches, research)
            }
        } else if !Task.isCancelled {
            // Fallback when planning could not decompose (e.g., narrow prompt or transient plan failure):
            // run single deep pass and still apply claim-level source verification below.
            findings = await researchInOnePass(research)
        }
        // Stage 3: Cross-inquiry synthesis and claim-level verification against actual cited source content.
        await verifyClaims(research, findings: findings)
        return close(research, findings: findings)
    }

    // MARK: - Planning

    /// The assistant's plan with the usable branches only, or nil when there is none.
    private func planInquiries(_ research: NewResearch) async -> ResearchMapPrompt.InquiryPlan? {
        research.job.update("Planning lines of inquiry")
        let planSystem = ResearchMapPrompt.inquiryPlanSystem(web: research.web.allowed, languageLine: ResearchPrompt.languageLine)
        let planPrompt = ResearchMapPrompt.inquiryPlanPrompt(question: research.question, targets: research.targets,
                                                             attachments: research.attachments, scope: research.scopeText)
        guard !Task.isCancelled else { return nil }
        let ask = StructuredAsk(
            prompt: planPrompt,
            system: planSystem,
            schema: ResearchMapPrompt.inquiryPlanSchema,
            root: research.root,
            readableFolder: research.root,
            toolOverride: research.profile.tool,
            effort: "low",
            operation: .researchPlan
        )
        var plan: ResearchMapPrompt.InquiryPlan? = await research.job.runStructured(ask)
        if let branches = plan?.branches {
            plan?.branches = branches.prefix(Self.maxConcurrentInquiries).filter { !ResearchMap.clean(title: $0.title).isEmpty }
        }
        return plan
    }

    /// Seeds the root title and distinct top-level inquiry branches immediately so the map grows live
    /// and preserves planned structure if cancelled mid-run.
    private func seedBranches(_ plan: ResearchMapPrompt.InquiryPlan,
                              _ research: NewResearch) -> Result<[SeededBranch], ResearchMap.Rejection> {
        var seeded: [SeededBranch] = []
        let result = research.maps.update(research.file) { map in
            let cleanRoot = ResearchMap.clean(title: plan.rootTitle)
            if !cleanRoot.isEmpty, !map.nodes.isEmpty { map.nodes[0].title = cleanRoot }
            let rootID = map.root?.id ?? "n1"
            for branch in plan.branches {
                let draft = ResearchMap.Draft(title: branch.title, description: branch.angle, tags: [])
                if let nodeID = try? map.addNode(parent: rootID, draft: draft) {
                    seeded.append(SeededBranch(id: nodeID, branch: branch))
                }
            }
        }
        switch result {
        case .rejected(let problem), .unreadable(let problem):
            return .failure(ResearchMap.Rejection(message: problem))
        case .done:
            return .success(seeded)
        }
    }

    // MARK: - Investigating

    private func investigate(_ branches: [SeededBranch], _ research: NewResearch) async -> ResearchFindings {
        research.job.update("Investigating \(branches.count) lines of inquiry")
        let results: [BranchResult] = await withTaskGroup(of: BranchResult.self) { group in
            for entry in branches {
                group.addTask(operation: inquiry(entry, among: branches, research))
            }
            var collected: [BranchResult] = []
            for await result in group { collected.append(result) }
            return collected
        }

        var findings = ResearchFindings()
        findings.added = branches.count
        for result in results {
            guard let gap = findings.record(result) else { continue }
            research.maps.update(research.file) { map in
                if let idx = map.index(of: result.branchID) {
                    map.nodes[idx].evidence.append(ResearchMap.Evidence(label: .openAssumption, text: gap, source: ""))
                }
            }
        }
        return findings
    }

    /// The agent run of one line of inquiry, ready to be started.
    private func inquiry(_ entry: SeededBranch, among branches: [SeededBranch],
                         _ research: NewResearch) -> @Sendable () async -> BranchResult {
        let branchWeb = research.web.allowed && entry.branch.needsWeb
        let others = branches.filter { $0.id != entry.id }.map { "\($0.branch.title): \($0.branch.angle)" }
        let branchPrompt = ResearchMapPrompt.inquiryBranch(
            ResearchMapPrompt.InquiryAssignment(question: research.question, branchID: entry.id,
                                                branch: entry.branch, otherBranches: others),
            inputs: ResearchMapPrompt.InquiryInputs(targets: research.targets, attachments: research.attachments,
                                                    scope: research.scopeText),
            limits: ResearchMapRun.Limits(nodes: 12, depth: 2, children: 5),
            web: branchWeb
        )
        let branchSystem = ResearchMapPrompt.system(
            web: branchWeb,
            webRules: ResearchPrompt.webRules,
            languageLine: ResearchPrompt.languageLine,
            singleNode: false
        )
        let driver = MapRunDriver(file: research.file, root: research.root, mode: .develop(node: entry.id),
                                  maps: research.maps, webAllowed: branchWeb)
        let stream = driver.stream
        let slug = entry.branch.ref.isEmpty ? entry.id : entry.branch.ref
        let job = research.job
        let agent = AgentRun(
            prompt: branchPrompt,
            root: research.root,
            web: branchWeb,
            system: branchSystem,
            writing: "Investigating \(entry.branch.title)",
            toolOverride: research.profile.tool,
            operation: .researchBranch, detail: slug
        )
        return {
            let outcome = await job.run(agent, observers: AgentRunObservers(onText: { stream.feed($0) },
                                                                            onQuery: { stream.query($0) }))
            let summary = await MainActor.run { driver.finish(outcome: outcome) }
            return BranchResult(branchID: entry.id, title: entry.branch.title,
                                outcome: outcome, added: summary.added, lost: summary.lost)
        }
    }

    private func researchInOnePass(_ research: NewResearch) async -> ResearchFindings {
        let web = research.web
        let driver = MapRunDriver(file: research.file, root: research.root, mode: .research, maps: research.maps,
                                  webAllowed: web.allowed)
        let limits = ResearchMapRun.limits(for: .research)
        let prompt = ResearchMapPrompt.research(question: research.question, targets: research.targets,
                                                attachments: research.attachments, scope: research.scopeText, limits: limits)
        let system = ResearchMapPrompt.system(web: web.allowed, webRules: ResearchPrompt.webRules,
                                              languageLine: ResearchPrompt.languageLine, singleNode: false)
        let stream = driver.stream
        let agent = AgentRun(prompt: prompt, root: research.root, web: web.allowed, system: system,
                             writing: "Building the map", toolOverride: research.profile.tool, operation: .researchMap)
        let outcome = await research.job.run(agent, observers: AgentRunObservers(onText: { stream.feed($0) },
                                                                                 onQuery: { stream.query($0) }))
        let summary = driver.finish(outcome: outcome)
        var findings = ResearchFindings()
        findings.added = summary.added
        findings.lost = summary.lost
        findings.fetchedURLs = outcome.urls
        if let failure = outcome.failure { findings.failures.append(failure) }
        if let refused = outcome.webRefused { findings.webRefusals.append(refused) }
        return findings
    }

    // MARK: - Verifying and closing

    private func verifyClaims(_ research: NewResearch, findings: ResearchFindings) async {
        guard let text = research.maps.text(of: research.file), case .success(let currentMap) = ResearchMap.parse(text) else { return }
        let checks = currentMap.prepareClaimChecks(
            root: research.root,
            pathExists: Self.existsIn(research.root),
            webAllowed: research.web.allowed,
            urlsFetched: findings.fetchedURLs
        )
        let synthesis = await synthesize(research, map: currentMap, checks: checks, gaps: findings.gaps)
        let verdicts = synthesis?.verdicts ?? []
        research.maps.update(research.file) { map in
            map.applyClaimVerdicts(checks: checks, verdicts: verdicts)
            if let synthesis { map.apply(synthesis) }
        }
    }

    private func synthesize(_ research: NewResearch, map: ResearchMap, checks: [ResearchClaimVerifier.ClaimCheck],
                            gaps: [String]) async -> ResearchMapPrompt.MapSynthesis? {
        guard !Task.isCancelled, map.nodes.count > 1 else { return nil }
        research.job.update("Synthesizing and verifying claims")
        let web = research.web
        let synthPrompt = ResearchMapPrompt.mapSynthesisPrompt(
            question: research.question,
            map: map,
            checks: checks,
            branchGaps: gaps + [web.unavailable, web.note].compactMap { $0 }
        )
        let ask = StructuredAsk(
            prompt: synthPrompt,
            system: ResearchPrompt.claimVerificationSystem,
            schema: ResearchMapPrompt.mapSynthesisSchema,
            root: research.root,
            readableFolder: nil,
            toolOverride: research.profile.tool,
            effort: "low",
            operation: .researchVerify
        )
        return await research.job.runStructured(ask)
    }

    /// Writes the status of the finished research into the map; returns the message for the jobs bar.
    private func close(_ research: NewResearch, findings: ResearchFindings) -> String? {
        let web = research.web
        var reasonParts: [String] = []
        if Task.isCancelled { reasonParts.append("cancelled") }
        reasonParts += findings.failures + findings.webRefusals
        if let unavailable = web.unavailable { reasonParts.append(unavailable) }
        if findings.lost > 0 { reasonParts.append("the map file could not be read, so \(findings.lost) nodes were not saved") }
        if findings.added == 0 && reasonParts.isEmpty { reasonParts.append("the assistant wrote no map nodes") }
        let reason = reasonParts.isEmpty ? nil : reasonParts.joined(separator: "; ")

        let final = research.maps.update(research.file) { map in
            map.noteRunLimits(web: web, noProjectFiles: research.scope.isEmpty)
            if let reason { map.markIncomplete(reason) } else { map.markComplete() }
        }
        switch final {
        case .rejected(let problem), .unreadable(let problem):
            return "The research map could not be updated at the end of the run: \(problem)"
        case .done:
            return reason.map { "Research saved as incomplete: \($0)" }
        }
    }
}

extension ResearchMap {
    /// Records on the root what limited a research run: no web search, or no files to read.
    mutating func noteRunLimits(web: (allowed: Bool, unavailable: String?, note: String?), noProjectFiles: Bool) {
        if let note = web.note ?? web.unavailable.map({ "Web search was unavailable (\($0))." }) {
            noteAssumption(note)
        }
        if noProjectFiles, root?.description.isEmpty == false {
            nodes[0].evidence.append(Evidence(label: .openAssumption, text: "The repository had no eligible files; the map rests on external sources and inference.", source: ""))
        }
    }

    /// Adds an open assumption to the root, unless the root already says it.
    private mutating func noteAssumption(_ text: String) {
        guard let root, !root.evidence.contains(where: { $0.text == text }) else { return }
        nodes[0].evidence.append(Evidence(label: .openAssumption, text: text, source: ""))
    }

    /// Takes the synthesis of the lines of inquiry into the map: the answer on the root, connections and gaps.
    fileprivate mutating func apply(_ synthesis: ResearchMapPrompt.MapSynthesis) {
        let answer = Self.clean(description: synthesis.rootDescription)
        if !answer.isEmpty, !nodes.isEmpty { nodes[0].description = answer }
        for connection in synthesis.connections {
            do {
                try link(connection.from, connection.to)
            } catch {
                // The assistant may name a node that does not exist or repeat a connection: that one is left out.
                AppLog.workspace.debug("research synthesis connection left out: \(error.localizedDescription)")
            }
        }
        for gap in synthesis.gaps {
            let cleaned = gap.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { noteAssumption(cleaned) }
        }
    }
}
