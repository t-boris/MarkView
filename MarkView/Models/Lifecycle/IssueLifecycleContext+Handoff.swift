import Foundation

/// The block appended to hand-off prompts and the list of issues in progress.
extension IssueLifecycleContext {
    // MARK: Handoff block

    /// Appended to the prompts that hand an issue to an agent ("Implement with AI", "Fix with AI").
    static func handoffBlock(kind: IssueKind, issue: String, status: String, nextSteps: [LifecyclePolicy.NextStep],
                             workflow: ProjectWorkflow = .standard) -> String {
        let tool = kind == .feature ? "markview_set_status" : "markview_set_bug_status"
        let current = LifecycleVocabulary.normalize(status)
        var lines: [String] = []
        lines.append("MarkView issue lifecycle for \(kind.rawValue) \(issue) (status: \(current.isEmpty ? "(none)" : current)):")
        lines.append("- Read where it stands with markview_issue_context(issue: \"\(issue)\") and again after a merge, a CI run or a release. This handoff is your start evidence.")
        lines.append("- Change statuses only through MarkView (\(tool)), never by editing the Markdown files: an outside edit is recorded as unverified and never counts as completion.")
        lines.append("- MarkView records implemented when associated implementation lands on the default branch. Fixed also needs required checks and release; you may ask with \(tool), and a request made before the evidence is complete is refused with what is missing.")
        if kind == .feature {
            lines.append("- MarkView finds the work of this feature by a trailer line in each commit message and pull request description: write \"Feature: \(issue)\" on a line of its own (or name docs/features/\(issue)).")
        }
        lines.append("- verified / closed after a fix needs your evidence text (what you verified and how) and, for a feature, every acceptance criterion ticked.")
        lines.append("- You are not the person: you cannot override a rule or approve in their place, and by_user: true does not change that.")
        lines.append(nextLine(kind: kind, status: current, nextSteps: nextSteps, workflow: workflow))
        return lines.joined(separator: "\n")
    }

    private static func nextLine(kind: IssueKind, status: String, nextSteps: [LifecyclePolicy.NextStep], workflow: ProjectWorkflow) -> String {
        let order = LifecycleVocabulary.statuses(kind, in: workflow)
        let open = nextSteps.filter { $0.needs != nil && $0.kind != .spec }.sorted {
            (order.firstIndex(of: $0.to) ?? order.count, $0.kind.rawValue) < (order.firstIndex(of: $1.to) ?? order.count, $1.kind.rawValue)
        }
        guard !open.isEmpty else { return "- Next steps open to you from \(status): none; ask the person." }
        let parts = open.map { step -> String in
            // The handoff itself is the start evidence, so a start step is not shown as missing anything.
            if step.kind == .start || step.unmet.isEmpty { return step.to }
            return "\(step.to) (needs \(step.unmet.map(shortName).joined(separator: ", ")))"
        }
        return "- Next steps open to you from \(status): \(parts.joined(separator: "; "))."
    }

    private static func shortName(_ condition: LifecycleCondition) -> String {
        switch condition {
        case .startEvidence: return "start evidence"
        case .deliveryEvidence: return "delivery evidence"
        case .acceptanceEvidence: return "acceptance evidence"
        case .regressionEvidence: return "regression evidence"
        case .cancellationEvidence: return "duplicate_of or the validity finding"
        case .reason: return "a reason"
        case .listedTransition: return "a listed transition"
        case .humanAcceptance: return "a person's acceptance"
        case .htmlPreview: return "a working HTML preview"
        }
    }

    // MARK: List

    /// The issues in progress or with an attached session, for markview_issue_context without an issue.
    static func listText(_ summaries: [IssueSummaryLine]) -> String {
        guard !summaries.isEmpty else {
            return "No issue is in progress and no session is attached. Pass an issue (a feature slug or BUG-nnn) to markview_issue_context for its context; start work from MarkView or attach with markview_attach_issue."
        }
        func rank(_ kind: IssueKind) -> Int { kind == .feature ? 0 : 1 }
        let ordered = summaries.sorted { (rank($0.kind), $0.issue) < (rank($1.kind), $1.issue) }
        var lines = ["Issues in progress or with an attached session (\(ordered.count)):"]
        for summary in ordered {
            let status = LifecycleVocabulary.normalize(summary.status)
            var line = "- \(summary.kind.rawValue) \(summary.issue): \(oneLine(summary.title, limit: 80)) [\(status.isEmpty ? "(none)" : status)]"
            let label = oneLine(summary.completionLabel, limit: 40)
            if !label.isEmpty { line += "; \(label)" }
            if summary.sessions.isEmpty {
                line += "; sessions: none"
            } else {
                let seen = summary.sessions.filter { $0.lastSeen != nil }.count
                line += "; sessions: \(summary.sessions.count) attached, \(seen) seen"
            }
            lines.append(line)
        }
        lines.append("Call markview_issue_context with an issue for its status, outstanding work and next steps.")
        return lines.joined(separator: "\n")
    }
}
