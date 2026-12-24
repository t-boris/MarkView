import Foundation

/// Everything one run's reports are told from, and the text of each report. Which reports a run asks for is `QABugDrafts.drafts`.
struct QABugReportWriter {
    let run: QARunRecord
    let scenario: QAScenario
    let findings: [QAFinding]
    let media: QABugMedia
    let now: Date

    // MARK: Checks

    func check(_ result: QACheckResult, prefix: String) -> QABugCandidate {
        let verdict = result.verdict
        let outcome = verdict.outcome
        let branch = QABranch(nodes: result.branch.split(separator: ">").map(String.init))
        let label = branchLabel(branch, id: result.branch)
        let related = findings.filter { seen($0, in: branch) }
        let target = targetText()

        let summary = "End-to-End QA run \(code(run.id)) against \(target): the branch \"\(line(label, 120))\" of the scenario "
            + "\"\(line(scenario.title, 120))\" \(verb(outcome))."
        var actual: [String] = []
        let place = verdict.node.map { " at the step \(stepName($0))" } ?? ""
        switch outcome {
        case .failed:
            actual.append("The check did not hold\(place).")
        case .blocked:
            actual.append("The check could not go on\(place)" + (verdict.blockReason.map { " because \(words($0))" } ?? "") + ".")
        case .interrupted:
            actual.append("The check was stopped" + (verdict.interruption.map { " (\(words($0)))" } ?? "") + ".")
        case .passed, .uncovered:
            break
        }
        let reason = line(verdict.reason, 1_500)
        if !reason.isEmpty { actual.append("Reason: \(reason)") }

        var details = [
            "- Scenario: \(line(scenario.title, 120)) (\(code(scenario.id)))",
            "- Branch: \(line(label, 120)) (\(code(result.branch)))",
            "- Outcome: \(outcome.label)",
        ]
        if let reason = verdict.blockReason { details.append("- Block reason: \(words(reason))") }
        if let interruption = verdict.interruption { details.append("- Interruption: \(words(interruption))") }
        if let node = verdict.node { details.append("- Step: \(stepName(node))") }
        let video = media.videos[result.branch]
        details += runLines(videos: [(nil, video)])

        let title = titled(prefix, label, shortReason(verdict))
        let body = document(title: title, [
            ("Summary", summary),
            ("Steps to reproduce", steps(of: branch, marking: verdict.node, as: outcome).joined(separator: "\n")),
            ("Expected", expected(verdict)),
            ("Actual", actual.joined(separator: "\n\n")),
            ("Environment", environment(apps: scenario.apps(in: branch))),
            ("QA run", details.joined(separator: "\n")),
            ("Findings", findingList(related) { _ in video }),
        ])
        return QABugCandidate(key: QABugDrafts.key(run: run.id, branch: result.branch), origin: .check(branch: result.branch, outcome: outcome),
                              runID: run.id, title: title, severity: QABugDrafts.severity(of: outcome),
                              body: body, pictures: pictures(of: related))
    }

    /// The one bug of a Stop that interrupted several branches at once: the person stopped the run once, so the report names every
    /// branch that was in progress and where each was.
    func stop(_ results: [QACheckResult], prefix: String) -> QABugCandidate {
        let branches = results.map { QABranch(nodes: $0.branch.split(separator: ">").map(String.init)) }
        let ids = results.map(\.branch)
        let related = findings.filter { finding in branches.contains { seen(finding, in: $0) } }
        let title = "\(prefix): \(results.count) branches — \(words(QAInterruption.stoppedByUser))"
        let summary = "End-to-End QA run \(code(run.id)) against \(targetText()): the person stopped the run while \(results.count) branches of the scenario "
            + "\"\(line(scenario.title, 120))\" were in progress."
        var stopped: [String] = []
        var videos: [(String?, QABugVideo?)] = []
        var apps: [String] = []
        for (path, result) in zip(branches, results) {
            let label = line(branchLabel(path, id: result.branch), 120)
            var entry = "- \(label) (\(code(result.branch)))"
            if let node = result.steps.last?.node { entry += ", at the step \(stepName(node))" }
            stopped.append(entry)
            videos.append((label, media.videos[result.branch]))
            for app in scenario.apps(in: path) where !apps.contains(app) { apps.append(app) }
        }
        var details = [
            "- Scenario: \(line(scenario.title, 120)) (\(code(scenario.id)))",
            "- Outcome: \(QAOutcome.interrupted.label)",
            "- Interruption: \(words(QAInterruption.stoppedByUser))",
        ]
        details += runLines(videos: videos)
        let body = document(title: title, [
            ("Summary", summary),
            ("Interrupted branches", stopped.joined(separator: "\n")),
            ("Expected", "Each check runs through every step of its branch and reaches a verdict."),
            ("Actual", "The checks were stopped (\(words(QAInterruption.stoppedByUser)))."),
            ("Environment", environment(apps: apps)),
            ("QA run", details.joined(separator: "\n")),
            ("Findings", findingList(related) { media.videos[branch(of: $0)?.id ?? ""] }),
        ])
        return QABugCandidate(key: QABugDrafts.key(run: run.id, stopped: ids), origin: .stop(branches: ids), runID: run.id, title: title,
                              severity: QABugDrafts.severity(of: .interrupted), body: body, pictures: pictures(of: related))
    }

    /// Whether a finding was seen in a branch: the branch it names, or, in a run written before findings named their branch, any
    /// branch with its step.
    private func seen(_ finding: QAFinding, in branch: QABranch) -> Bool {
        if let id = finding.branch { return id == branch.id }
        guard let node = finding.node else { return false }
        return branch.nodes.contains(node)
    }

    /// The branch whose screen a finding was: the one it names, or, in a run written before findings named their branch, the first
    /// selected branch with its step.
    private func branch(of finding: QAFinding) -> QABranch? {
        let selected = run.selected.map { QABranch(nodes: $0.split(separator: ">").map(String.init)) }
        if let id = finding.branch { return selected.first { $0.id == id } }
        guard let node = finding.node else { return nil }
        return selected.first { $0.nodes.contains(node) }
    }

    private func titled(_ prefix: String, _ label: String, _ reason: String) -> String {
        "\(prefix): \(short(label, 80)) — \(reason)"
    }

    /// What the title says went wrong: the verdict's reason, else the block reason or the interruption.
    private func shortReason(_ verdict: QACheckVerdict) -> String {
        let reason = short(verdict.reason, 90)
        if !reason.isEmpty { return reason }
        if let block = verdict.blockReason { return words(block) }
        if let interruption = verdict.interruption { return words(interruption) }
        return "no reason recorded"
    }

    private func expected(_ verdict: QACheckVerdict) -> String {
        if verdict.outcome == .failed, let id = verdict.node, let node = scenario.node(id) {
            let text = line(node.detail.isEmpty ? node.title : node.detail, 400)
            return node.kind == .check ? text : "The step \"\(line(node.title, 160))\" works: \(text)"
        }
        return "The check runs through every step of the branch and reaches a verdict."
    }
}

// MARK: - Findings

extension QABugReportWriter {
    func defect(_ finding: QAFinding) -> QABugCandidate {
        let title = "\(QABugDrafts.defectTitlePrefix): \(short(finding.title.isEmpty ? finding.kind.rawValue : finding.title, 120))"
        let covering = branch(of: finding)
        var reproduction: [String] = []
        if let covering, let node = finding.node {
            reproduction = steps(of: covering, upTo: node, marking: node, as: nil)
        }
        let apps = finding.app.map { [$0] } ?? covering.map { scenario.apps(in: $0) } ?? []
        var details = [
            "- Scenario: \(line(scenario.title, 120)) (\(code(scenario.id)))",
            "- Kind: \(finding.kind.rawValue)",
            "- Severity: \(finding.severity.rawValue)",
        ]
        if let covering { details.append("- Branch: \(line(branchLabel(covering, id: covering.id), 120)) (\(code(covering.id)))") }
        if let node = finding.node { details.append("- Step: \(stepName(node))") }
        let video = covering.flatMap { media.videos[$0.id] }
        if let time = videoTime(finding, video) { details.append("- At \(String(format: "%.1f", time)) s of the video") }
        details += runLines(videos: [(nil, video)])

        let detail = line(finding.detail, 1_500)
        let body = document(title: title, [
            ("Summary", "End-to-End QA run \(code(run.id)) against \(targetText()) found a defect: \(line(finding.title, 200))."),
            ("Steps to reproduce", reproduction.joined(separator: "\n")),
            ("Actual", detail),
            ("Proposed change", line(finding.proposal, 1_500)),
            ("Environment", environment(apps: apps)),
            ("QA run", details.joined(separator: "\n")),
        ])
        return QABugCandidate(key: QABugDrafts.key(run: run.id, finding: finding.id), origin: .finding(id: finding.id), runID: run.id,
                              title: title, severity: finding.severity.rawValue, body: body, pictures: pictures(of: [finding]))
    }

    /// The findings, each with its time in the recording `video` gives for it.
    private func findingList(_ list: [QAFinding], video: (QAFinding) -> QABugVideo?) -> String {
        var lines = list.prefix(QABugDrafts.maxListedFindings).flatMap { findingEntry($0, video: video($0)) }
        if list.count > QABugDrafts.maxListedFindings { lines.append("- … and \(list.count - QABugDrafts.maxListedFindings) more in the run report.") }
        return lines.joined(separator: "\n")
    }

    private func findingEntry(_ finding: QAFinding, video: QABugVideo?) -> [String] {
        var head = "- **\(line(finding.title, 160))** — \(finding.kind.rawValue), \(finding.severity.rawValue), \(finding.isDefect ? "reported as a bug" : "suggestion")"
        if let node = finding.node { head += ", step \(stepName(node))" }
        if let app = finding.app { head += ", \(appName(app))" }
        if let time = videoTime(finding, video) { head += ", at \(String(format: "%.1f", time)) s of the video" }
        var lines = [head]
        let detail = line(finding.detail, 600)
        if !detail.isEmpty { lines.append("  - Finding: \(detail)") }
        let proposal = line(finding.proposal, 600)
        if !proposal.isEmpty { lines.append("  - Proposal: \(proposal)") }
        return lines
    }

    /// The frames of the findings, once each, inside the run's folder.
    private func pictures(of list: [QAFinding]) -> [QABugPicture] {
        var pictures: [QABugPicture] = []
        for finding in list {
            guard pictures.count < QABugDrafts.maxPictures, let file = QABugDrafts.frameURL(finding.frame, in: media.runFolder),
                  !pictures.contains(where: { $0.file == file }) else { continue }
            pictures.append(QABugPicture(label: line(finding.title.isEmpty ? finding.kind.rawValue : finding.title, 100), file: file))
        }
        return pictures
    }
}

// MARK: - Shared text

extension QABugReportWriter {
    /// Where the finding is in the recording of its branch: its time from the start of the run, less the time the recording began.
    private func videoTime(_ finding: QAFinding, _ video: QABugVideo?) -> Double? {
        guard let video, !video.path.isEmpty, let time = finding.time else { return nil }
        return max(0, time - video.startsAt)
    }

    private func branchLabel(_ branch: QABranch, id: String) -> String {
        branch.nodes.allSatisfy { scenario.node($0) != nil } ? scenario.label(of: branch) : id
    }

    private func stepName(_ id: String) -> String {
        scenario.node(id).map { "\"\(line($0.title, 100))\" (\(code(id)))" } ?? code(id)
    }

    private func appName(_ id: String) -> String { scenario.app(id).map { line($0.name, 80) } ?? id }

    /// The steps of a branch in order, up to and including `last` when it is given. The step the verdict is about is marked.
    private func steps(of branch: QABranch, upTo last: String? = nil, marking marked: String?, as outcome: QAOutcome?) -> [String] {
        var lines: [String] = []
        for (index, id) in branch.nodes.enumerated() {
            var text = "\(index + 1). " + stepText(id)
            if id == marked { text += " — **\(outcome.map { "\(verb($0)) here" } ?? "the finding is about this step")**" }
            lines.append(text)
            if id == last { break }
        }
        return lines
    }

    private func stepText(_ id: String) -> String {
        guard let node = scenario.node(id) else { return "\(code(id)) (no longer in the scenario)" }
        var text = "\(kindWord(node.kind)): \(line(node.title, 160))"
        let detail = line(node.detail, 300)
        if !detail.isEmpty { text += " — \(detail)" }
        var who: [String] = []
        if let actor = scenario.actorID(of: node) { who.append(scenario.actors.first { $0.id == actor }?.name ?? actor) }
        if scenario.apps.count > 1, let app = scenario.appID(of: node) { who.append(appName(app)) }
        if !who.isEmpty { text += " (\(line(who.joined(separator: ", "), 80)))" }
        return text
    }

    private func targetText() -> String {
        let name = scenario.target(run.targetID)?.name ?? run.targetID
        return "the target \(line(name, 80)) (\(run.targetKind.rawValue))"
    }

    /// The target, and where each application of the branch runs there; an address is shown without credentials, query or fragment.
    private func environment(apps: [String]) -> String {
        var parts = ["MarkView End-to-End QA", targetText()]
        let target = scenario.target(run.targetID)
        for id in apps {
            guard let location = target?.locations[id] else { continue }
            if let url = location.url {
                parts.append("\(appName(id)) at \(address(url))")
            } else if let application = location.application {
                parts.append("\(appName(id)) is \(line(application.name, 80)) (\(line(application.bundleIdentifier, 120)))")
            }
        }
        return parts.joined(separator: " · ")
    }

    private func address(_ text: String) -> String {
        guard var parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), parts.host != nil else { return "an address that is not shown" }
        parts.user = nil
        parts.password = nil
        parts.query = nil
        parts.fragment = nil
        return code(line(parts.string ?? "", 200))
    }

    /// The run, and the recordings: one unnamed, or one for each branch of a report about several.
    private func runLines(videos: [(branch: String?, video: QABugVideo?)]) -> [String] {
        var lines = ["- Run: \(code(run.id)), started \(iso(run.startedAt))" + (run.finishedAt.map { ", finished \(iso($0))" } ?? ", not finished")]
        for (branch, video) in videos {
            guard let path = video?.path, !path.isEmpty else { continue }
            let of = branch.map { " of \"\($0)\"" } ?? ""
            lines.append("- Video\(of) (a file on this Mac: `.dde/` is not committed): \(code(path))")
        }
        lines.append("- Reported: \(iso(now))")
        return lines
    }

    private func document(title: String, _ sections: [(String, String)]) -> String {
        "# \(title)\n\n" + sections.filter { !$0.1.isEmpty }.map { "## \($0.0)\n\n\($0.1)" }.joined(separator: "\n\n")
    }

    private func line(_ text: String, _ limit: Int) -> String { QABugDrafts.line(text, limit) }
    private func short(_ text: String, _ limit: Int) -> String { QABugDrafts.short(text, limit) }
    private func code(_ text: String) -> String { QABugDrafts.code(text) }
    private func iso(_ date: Date) -> String { QABugDrafts.iso(date) }
    private func verb(_ outcome: QAOutcome) -> String { QABugDrafts.verb(outcome) }
    private func words(_ reason: QABlockReason) -> String { QABugDrafts.words(reason) }
    private func words(_ interruption: QAInterruption) -> String { QABugDrafts.words(interruption) }
    private func kindWord(_ kind: QANodeKind) -> String { QABugDrafts.kindWord(kind) }
}
