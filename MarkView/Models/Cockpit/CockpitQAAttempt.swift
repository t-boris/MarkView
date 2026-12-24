import Foundation

/// What a cockpit-run QA scenario needs of the window: the QA model and the QA tab.
@MainActor
protocol CockpitQAWindow: AnyObject {
    var qa: QAModel { get }
    /// Brings the QA tool's tab forward.
    func showQATool()
}

/// Runs only the exact QA scenario and target approved with this cockpit plan.
@MainActor
final class CockpitQAAttempt {
    private weak var workspace: (any CockpitQAWindow)?
    private let root: URL
    private let plan: CockpitPlan
    private let productionConfirmed: Bool
    private let onProgress: (String, [String], [String]) async throws -> Void
    private var activeQAID: String?

    init(workspace: any CockpitQAWindow, root: URL, plan: CockpitPlan, productionConfirmed: Bool,
         onProgress: @escaping (String, [String], [String]) async throws -> Void = { _, _, _ in }) {
        self.workspace = workspace; self.root = root; self.plan = plan; self.productionConfirmed = productionConfirmed
        self.onProgress = onProgress
    }

    /// Fast pre-step check before launching the step's agent so stale QA approvals fail immediately
    /// instead of burning a full agent turn before discovering that the QA scenario changed on disk.
    static func preflightCheck(root: URL, plan: CockpitPlan, scenarioID: String, productionConfirmed: Bool,
                               savedLogins: Set<QALoginReference>? = nil) async -> String? {
        guard let review = plan.qaReviews?.first(where: { $0.scenarioID == scenarioID }),
              CockpitApproval(plan: plan, productionConfirmed: productionConfirmed)?.permits(plan) == true else {
            return "The selected QA plan is not approved."
        }
        let listing = await Task.detached { QAStore.loadScenarios(root) }.value
        guard let diskScenario = listing.scenarios.first(where: { $0.id == scenarioID }) else {
            return "The approved QA scenario '\(scenarioID)' no longer exists."
        }
        let logins: Set<QALoginReference>
        if let savedLogins {
            logins = savedLogins
        } else {
            let loaded = await Task.detached { BrowserPasswordStore.shared.all() }.value
            logins = Set(loaded.map { QALoginReference(host: $0.host, username: $0.username) })
        }
        do {
            let diskReview = try CockpitQAReviewBuilder.make(scenario: diskScenario, targetID: review.targetID, savedLogins: logins)
            guard diskReview.matchesApprovedExecutablePlan(review) else {
                return "The approved QA scenario '\(scenarioID)' changed on disk since this plan was approved. Click 'Edit plan & continue' to approve the updated scenario, or skip this step."
            }
            return nil
        } catch {
            return "The approved QA scenario '\(scenarioID)' can no longer be approved: \(error.localizedDescription)"
        }
    }

    /// Why the attempt ends before QA has a result to give.
    private struct Refusal: Error { let message: String }

    func run(scenarioID: String, previous: CockpitHostReply) async -> CockpitHostReply {
        guard previous.error.isEmpty, previous.result.passed, let workspace,
              let review = plan.qaReviews?.first(where: { $0.scenarioID == scenarioID }),
              CockpitApproval(plan: plan, productionConfirmed: productionConfirmed)?.permits(plan) == true else {
            return failure("The selected QA plan is not approved or the agent step did not pass.")
        }
        let qa = workspace.qa
        guard qa.root == nil || qa.root?.standardizedFileURL == root.standardizedFileURL else { return failure("QA is attached to another project.") }
        qa.attach(root: root)
        guard let reservation = qa.reserveForCockpit() else { return failure("Another QA run is already active.") }
        defer { qa.releaseCockpitReservation(reservation) }
        do {
            try Task.checkCancellation()
            let diskScenario = try await refreshedScenario(scenarioID, in: qa)
            let current = try await openedScenario(diskScenario, in: qa, approved: review)
            try startRun(qa, approved: review, reservation: reservation)
            workspace.showQATool()
            return try await withTaskCancellationHandler {
                let progress = try await self.watch(qa, scenarioID: scenarioID, from: previous.result.progress)
                return try await self.conclude(qa, scenario: current, previous: previous, progress: progress)
            } onCancel: {
                Task { @MainActor [weak self] in self?.stopActiveRun(qa) }
            }
        } catch let refusal as Refusal {
            return failure(refusal.message)
        } catch is CancellationError {
            stopActiveRun(qa)
            return failure("QA was interrupted; review its known results before continuing.")
        } catch {
            stopActiveRun(qa)
            return failure("QA could not complete or its evidence could not be saved: \(error.localizedDescription)")
        }
    }

    private func stopActiveRun(_ qa: QAModel) {
        if let id = activeQAID, qa.run.activeRunID == id { qa.run.stop() }
    }

    private func requireIdle(_ qa: QAModel) throws {
        guard !qa.run.isRunning else { throw Refusal(message: "Another QA run is already active.") }
    }

    /// The scenario as it is on disk, once the QA model shows the same.
    private func refreshedScenario(_ scenarioID: String, in qa: QAModel) async throws -> QAScenario {
        let listing = await Task.detached { QAStore.loadScenarios(self.root) }.value
        guard let diskScenario = listing.scenarios.first(where: { $0.id == scenarioID }) else {
            throw Refusal(message: "The approved QA scenario no longer exists.")
        }
        try requireIdle(qa)
        qa.reload()
        for _ in 0..<100 {
            try Task.checkCancellation()
            if qa.scenarios.first(where: { $0.id == scenarioID }) == diskScenario { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try requireIdle(qa)
        guard qa.scenarios.first(where: { $0.id == scenarioID }) == diskScenario else {
            throw Refusal(message: "The QA scenario could not be refreshed.")
        }
        return diskScenario
    }

    /// Opens the scenario for the approved target and checks that what is open is what was approved.
    private func openedScenario(_ diskScenario: QAScenario, in qa: QAModel, approved review: CockpitQAReview) async throws -> QAScenario {
        qa.open(diskScenario.id)
        qa.targetID = review.targetID
        await qa.refreshSavedLogins()
        try Task.checkCancellation()
        let changed = Refusal(message: "The QA scenario has unsaved or changed content; review the plan again.")
        guard let current = qa.current, current.id == diskScenario.id else { throw changed }
        let logins = Set(qa.savedLogins.map { QALoginReference(host: $0.host, username: $0.username) })
        let currentReview = try CockpitQAReviewBuilder.make(scenario: current, targetID: review.targetID, savedLogins: logins)
        let diskReview = try CockpitQAReviewBuilder.make(scenario: diskScenario, targetID: review.targetID, savedLogins: logins)
        guard currentReview.matchesApprovedExecutablePlan(diskReview) else { throw changed }
        guard currentReview.matchesApprovedExecutablePlan(review) else {
            throw Refusal(message: "The approved QA plan changed; review and approve the new plan.")
        }
        return current
    }

    private func startRun(_ qa: QAModel, approved review: CockpitQAReview, reservation: UUID) throws {
        guard qa.root?.standardizedFileURL == root.standardizedFileURL, !qa.run.isRunning else {
            throw Refusal(message: "The project changed or another QA run is already active.")
        }
        qa.withdrawApproval()
        qa.approve(acknowledgedProduction: productionConfirmed)
        guard qa.gate?.canPrepare == true, qa.gate?.approvedFingerprint == review.fingerprint else {
            throw Refusal(message: "The QA plan could not be approved.")
        }
        qa.startRun(cockpitToken: reservation)
        guard qa.run.isRunning else { throw Refusal(message: "QA could not start; check the scenario and application permissions.") }
        activeQAID = qa.run.activeRunID
    }

    /// Reports what the run does until it ends; returns the step's progress with the last of it.
    private func watch(_ qa: QAModel, scenarioID: String, from earlier: CockpitProgress?) async throws -> CockpitProgress {
        var previousActivity = "", previousCoverage: [String] = [], previousBlockers: [String] = []
        var progress = earlier ?? CockpitProgress(passNumber: 1, activity: "", scenarioCoverage: [], bugs: [], fixes: [], latestChange: "", blockers: [], buildLogPath: nil)
        while qa.run.isRunning {
            try Task.checkCancellation()
            let running = qa.run.running.isEmpty ? "preparing" : qa.run.running.joined(separator: ", ")
            let activity = "QA \(scenarioID): " + (qa.run.currentNode ?? running)
            let coverage = qa.run.results.map { "\(scenarioID)/\($0.branch): \($0.verdict.outcome.rawValue)" }
            let blockers = qa.run.question.map { ["Waiting for confirmation: " + $0.title] } ?? []
            if activity != previousActivity || coverage != previousCoverage || blockers != previousBlockers {
                try await onProgress(activity, coverage, blockers)
                progress.activity = activity; progress.scenarioCoverage = coverage; progress.blockers = blockers
                previousActivity = activity; previousCoverage = coverage; previousBlockers = blockers
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        try Task.checkCancellation()
        return progress
    }

    /// Saves the finished run's result and makes the step's reply from it.
    private func conclude(_ qa: QAModel, scenario: QAScenario, previous: CockpitHostReply,
                          progress: CockpitProgress) async throws -> CockpitHostReply {
        guard let record = qa.run.record else { throw Refusal(message: "QA ended without a saved result.") }
        let scenarioID = scenario.id
        let passed = !record.lines.isEmpty && record.lines.allSatisfy { $0.outcome == .passed }
        let filed = qa.run.filedBugIDs
        var finalProgress = progress
        finalProgress.activity = "QA \(scenarioID) finished"
        finalProgress.scenarioCoverage = record.lines.map { "\(scenarioID)/\($0.branch): \($0.outcome?.rawValue ?? "uncovered")" }
        finalProgress.blockers += record.lines.filter { $0.outcome != .passed }.map { "\($0.branch): \($0.reason ?? "not passed")" }
        finalProgress.bugs += filed.filter { !finalProgress.bugs.contains($0) }
        try await onProgress(finalProgress.activity, finalProgress.scenarioCoverage, finalProgress.blockers)
        let summary = CockpitQAReport.summary(scenarioID: scenarioID, record: record)
        let failures = CockpitQAReport.failures(record: record, scenario: scenario)
        let result = CockpitResult(plan: plan, build: previous.result.build, outcome: summary, qaRunID: record.id, scenarioID: scenarioID)
        try await Task.detached { try CockpitResults.save(result, root: self.root) }.value
        return CockpitHostReply(result: CockpitHostResult(passed: passed, detail: CockpitQAReport.detail(summary: summary, failures: failures, filed: filed, agentDetail: previous.result.detail),
                                                          build: previous.result.build, scenarioID: scenarioID, qaRunID: record.id, progress: finalProgress,
                                                          neededInput: passed ? previous.result.neededInput : CockpitQAReport.neededInput(failures: failures, filed: filed)), error: "")
    }

    private func failure(_ message: String) -> CockpitHostReply {
        CockpitHostReply(result: CockpitHostResult(passed: false, detail: "", build: ""), error: message)
    }
}

/// What a finished QA run puts into its Cockpit step's result (BUG-130): the outcome of each branch first, then where and why each
/// branch that did not pass stopped, and the bugs the run filed, so the timeline, the notice and the next steps read them first.
enum CockpitQAReport {
    static func summary(scenarioID: String, record: QARunRecord) -> String {
        "QA \(scenarioID), run \(record.id): " + record.lines.map { "\($0.branch): \($0.outcome?.rawValue ?? "uncovered")" }.joined(separator: "; ")
    }

    /// One sentence for each selected branch that did not pass, in the order of the run; empty when every branch passed.
    static func failures(record: QARunRecord, scenario: QAScenario?) -> [String] {
        record.selected.compactMap { id in
            let verdict = record.results.first { $0.branch == id }?.verdict
            if verdict?.outcome == .passed { return nil }
            let branch = QABranch(nodes: id.split(separator: ">").map(String.init))
            var text = scenario.map { scenario in branch.nodes.allSatisfy { scenario.node($0) != nil } ? scenario.label(of: branch) : id } ?? id
            guard let verdict else { return text + ": not run." }
            text += ": " + verdict.outcome.rawValue
            if let node = verdict.node { text += " at step " + (scenario?.node(node).map { "\u{201C}\($0.title)\u{201D} (\(node))" } ?? node) }
            if let reason = verdict.blockReason { text += ", " + QABugDrafts.words(reason) }
            let why = verdict.reason.trimmingCharacters(in: .whitespacesAndNewlines)
            return text + (why.isEmpty ? "." : ": " + why)
        }
    }

    static func detail(summary: String, failures: [String], filed: [String], agentDetail: String) -> String {
        let head = [summary] + failures + (filed.isEmpty ? [] : ["Bugs filed by QA: " + filed.joined(separator: ", ") + "."])
        let agent = agentDetail.trimmingCharacters(in: .whitespacesAndNewlines)
        return head.joined(separator: "\n") + (agent.isEmpty ? "" : "\n\nThe agent's report before QA:\n" + agent)
    }

    /// What the step asks of the person when QA did not pass: where and why it stopped, and what QA filed.
    static func neededInput(failures: [String], filed: [String]) -> String? {
        guard !failures.isEmpty else { return nil }
        return "QA did not pass. " + failures.joined(separator: " ") + (filed.isEmpty ? "" : " Bugs filed: " + filed.joined(separator: ", ") + ".")
    }
}
