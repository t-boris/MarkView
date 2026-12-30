import Foundation

/// The tools of a Cockpit step agent: progress, the question for the supervisor, the findings and the step report.
@MainActor
extension ProjectToolRunner {
    static func reportCockpitProgress(_ args: [String: Any], store: FeatureStore) async -> BrowserAgentTools.Reply {
        guard let root = store.root else { return .error("This window has no project folder open.") }
        let report: (ticket: UUID, progress: CockpitProgress)
        do {
            report = try cockpitProgress(args)
        } catch {
            return .error((error as? ProjectAgentTools.Invalid)?.message ?? error.localizedDescription)
        }
        guard await CockpitAgentRegistry.report(root: root, token: report.ticket, progress: report.progress) else {
            return .error("The ticket or progress is invalid, expired, belongs to another project, or could not be saved.")
        }
        return .init(text: "Cockpit progress saved.")
    }

    /// A list argument of a progress report: empty when it is absent, nil when it holds something else.
    private static func optionalList<Item>(_ args: [String: Any], _ key: String) -> [Item]? {
        guard let raw = args[key] else { return [] }
        return raw as? [Item]
    }

    /// The ticket and the progress a `markview_cockpit_report_progress` call carries.
    private static func cockpitProgress(_ args: [String: Any]) throws -> (ticket: UUID, progress: CockpitProgress) {
        let malformed = ProjectAgentTools.Invalid(message: "A valid ticket, pass number and string lists are required.")
        guard let raw = args["ticket"] as? String, let ticket = UUID(uuidString: raw), let pass = args["passNumber"] as? Int else { throw malformed }
        guard let coverage: [String] = optionalList(args, "scenarioCoverage"), let bugs: [String] = optionalList(args, "bugs"),
              let fixes: [String] = optionalList(args, "fixes"), let blockers: [String] = optionalList(args, "blockers"),
              let rawCriteria: [[String: Any]] = optionalList(args, "criteriaResults") else { throw malformed }
        let criteria = try rawCriteria.map { try cockpitCriterion($0) }
        let progress = CockpitProgress(passNumber: pass, activity: args["activity"] as? String ?? "", scenarioCoverage: coverage,
                                       bugs: bugs, fixes: fixes, latestChange: args["latestChange"] as? String ?? "",
                                       blockers: blockers, buildLogPath: args["buildLogPath"] as? String,
                                       criteriaResults: criteria, resolvedFailures: try resolvedFailures(args))
        return (ticket, progress)
    }

    private static func cockpitCriterion(_ item: [String: Any]) throws -> CockpitCriterionResult {
        guard let criterion = item["criterion"] as? String, let met = item["met"] as? Bool, let evidence = item["evidence"] as? String else {
            throw ProjectAgentTools.Invalid(message: "Each criterion needs text, a result and evidence.")
        }
        return CockpitCriterionResult(criterion: criterion, met: met, evidence: evidence)
    }

    private static func resolvedFailures(_ args: [String: Any]) throws -> [String]? {
        guard let raw = args["resolvedFailures"] else { return nil }
        guard let list = raw as? [String] else { throw ProjectAgentTools.Invalid(message: "resolvedFailures must be a list of strings.") }
        let cleaned = list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return cleaned.isEmpty ? nil : cleaned
    }

    /// The most entries one list of a step report may hold. A review of a large change confirms hundreds of findings over a run, and
    /// the re-verification reports a check for each of them in one report.
    static let cockpitReportListLimit = 1_000

    /// The managed-run parts of a step report; nil when one of them is malformed. Each list is optional and at most
    /// `cockpitReportListLimit` entries long.
    static func cockpitReport(_ args: [String: Any]) -> (findings: [CockpitReportedFinding]?, checks: [CockpitFindingCheck]?, delegates: [CockpitDelegatedWork]?)? {
        guard let findings = reportList(args, "findings", { reportedFinding($0) }),
              let checks = reportList(args, "findingChecks", { findingCheck($0) }),
              let delegates = reportList(args, "delegates", { delegatedWork($0) }) else { return nil }
        return (findings, checks, delegates)
    }

    /// One list of a step report: `.some(nil)` when it is absent, nil when the list or one of its entries is malformed.
    private static func reportList<Item>(_ args: [String: Any], _ key: String, _ read: ([String: Any]) -> Item?) -> [Item]?? {
        guard let raw = args[key] else { return .some(nil) }
        guard let items = raw as? [[String: Any]], items.count <= cockpitReportListLimit else { return nil }
        let parsed = items.compactMap(read)
        return parsed.count == items.count ? .some(parsed) : nil
    }

    private static func reportedFinding(_ item: [String: Any]) -> CockpitReportedFinding? {
        guard let title = item["title"] as? String, let detail = item["detail"] as? String, let reference = item["reference"] as? String,
              let basis = (item["basis"] as? String).flatMap(CockpitReviewFinding.Basis.init(rawValue:)) else { return nil }
        return CockpitReportedFinding(title: String(title.prefix(300)), detail: String(detail.prefix(4_000)), basis: basis,
                                      reference: String(reference.prefix(1_000)))
    }

    private static func findingCheck(_ item: [String: Any]) -> CockpitFindingCheck? {
        guard let id = item["id"] as? String, let fixed = item["fixed"] as? Bool, let evidence = item["evidence"] as? String else { return nil }
        return CockpitFindingCheck(id: String(id.prefix(20)), fixed: fixed, evidence: String(evidence.prefix(4_000)))
    }

    private static func delegatedWork(_ item: [String: Any]) -> CockpitDelegatedWork? {
        guard let work = item["work"] as? String,
              let outcome = (item["outcome"] as? String).flatMap(CockpitDelegatedWork.Outcome.init(rawValue:)) else { return nil }
        return CockpitDelegatedWork(work: String(work.prefix(1_000)), outcome: outcome)
    }

    /// Parses the optional typed `failureCause` argument for `markview_cockpit_complete_step`.
    /// Returns `nil` when absent or empty; throws `ProjectAgentTools.Invalid` when present and invalid.
    nonisolated static func cockpitFailureCause(_ args: [String: Any]) throws -> CockpitFailureCause? {
        guard let raw = args["failureCause"] else { return nil }
        let allowed = CockpitFailureCause.allCases.map(\.rawValue).joined(separator: ", ")
        guard let rawCause = raw as? String else {
            throw ProjectAgentTools.Invalid(message: "failureCause must be one of: \(allowed).")
        }
        let trimmed = rawCause.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let cause = CockpitFailureCause(rawValue: trimmed) else {
            throw ProjectAgentTools.Invalid(message: "failureCause must be one of: \(allowed).")
        }
        return cause
    }

    /// A step agent's question for the supervisor. The reply is the answer, or the instruction to decide alone.
    static func askCockpitSupervisor(_ args: [String: Any], store: FeatureStore) async -> BrowserAgentTools.Reply {
        guard let root = store.root else { return .error("This window has no project folder open.") }
        guard let raw = args["ticket"] as? String, let ticket = UUID(uuidString: raw),
              let text = (args["question"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return .error("A valid ticket and a question are required.")
        }
        // The question goes on as the agent wrote it; `CockpitAgentAttempt.supervise` refuses one that is too long to pass on whole.
        let question = CockpitSupervisor.Question(
            text: text,
            options: (args["options"] as? [String]) ?? [],
            proposed: ((args["proposed"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        guard let reply = await CockpitAgentRegistry.ask(root: root, token: ticket, question: question) else {
            return .error("The ticket is invalid, expired, or belongs to another project.")
        }
        return .init(text: reply)
    }

    /// The tools of a step that answer at once, from the run the ticket belongs to.
    static func cockpitStepTool(_ tool: String, _ args: [String: Any], root: URL) throws -> BrowserAgentTools.Reply? {
        switch tool {
        case "markview_cockpit_complete_step": return try completeCockpitStep(args, root: root)
        case "markview_cockpit_findings": return cockpitFindings(args, root: root)
        default: return nil
        }
    }

    private static func completeCockpitStep(_ args: [String: Any], root: URL) throws -> BrowserAgentTools.Reply {
        guard let raw = args["ticket"] as? String, let ticket = UUID(uuidString: raw),
              let passed = args["passed"] as? Bool, let detail = args["detail"] as? String else {
            return .error("A valid ticket, result and detail are required.")
        }
        var result = CockpitHostResult(passed: passed, detail: detail, build: args["build"] as? String ?? "")
        if let needed = (args["neededInput"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !needed.isEmpty {
            result.neededInput = String(needed.prefix(2_000))
        }
        result.failureCause = try cockpitFailureCause(args)
        guard let report = cockpitReport(args) else {
            return .error("findings, findingChecks and delegates must be lists of at most \(cockpitReportListLimit) objects with the fields their schema names.")
        }
        result.findings = report.findings
        result.findingChecks = report.checks
        result.delegates = report.delegates
        guard CockpitAgentRegistry.complete(root: root, token: ticket, result: result) else {
            return .error("The ticket is invalid, expired, belongs to another project, or the result is too long.")
        }
        return .init(text: "The Cockpit step result was recorded.")
    }

    private static func cockpitFindings(_ args: [String: Any], root: URL) -> BrowserAgentTools.Reply {
        guard let raw = args["ticket"] as? String, let ticket = UUID(uuidString: raw) else { return .error("A valid ticket is required.") }
        guard let text = CockpitAgentRegistry.findings(root: root, token: ticket) else {
            return .error("The ticket is invalid, expired, or belongs to another project.")
        }
        return .init(text: text)
    }
}
