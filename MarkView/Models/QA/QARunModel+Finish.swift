import AppKit
import MarkViewCore

// End-to-End QA: the end of a run: saving it, filing the bugs of its checks and findings (REQ-007), and what a branch cost.

extension QARunModel {
    func finishRun() async {
        // The last recording is still being closed when the run ends; the bug reports name it.
        for task in videoTasks { await task.value }
        videoTasks = []
        let total = (assistant?.costUSD ?? 0) + reviewCost
        costUSD = total > 0 ? total : nil
        // The run file is written before the run counts as finished, so the list of runs and the marks on the findings find it.
        if var finished = record, let root {
            finished.findings = findings
            record = finished
            let saved = finished
            do { try await Task.detached(priority: .utility) { try QAStore.saveRun(saved, root: root) }.value } catch { notice = "The run could not be saved: \(error.localizedDescription)" }
        }
        if let record, let root { await fileBugs(record, root: root) }
        phase = .finished
        isPaused = false
        pauseRequested = false
        running = []
        runningNodes = [:]
    }

    // MARK: The bugs of the run (REQ-007)

    /// Files a bug for every check that failed, was blocked or was interrupted, and for every defect the review found. What is filed already
    /// (the same run and branch or finding) is not filed again; the outcome of each is told in the notice.
    private func fileBugs(_ record: QARunRecord, root: URL) async {
        guard let filer = bugFiler, let scenario else { return }
        let candidates = QABugDrafts.drafts(run: record, scenario: scenario, findings: record.findings,
                                            media: QABugMedia(videos: bugVideos(root), runFolder: QAStore.runFolder(root, runID: runID)), now: Date())
        guard !candidates.isEmpty else { return }
        guard !projectLeft else {
            let count = candidates.count == 1 ? "Its bug was" : "Its \(candidates.count) bugs were"
            tell(["\(count) not filed: the window opened another project during the run."])
            return
        }
        report(await filer.file(candidates))
    }

    /// The recordings a bug report can name: those inside the project, relative to it.
    private func bugVideos(_ root: URL) -> [String: QABugVideo] {
        let base = root.standardizedFileURL.path + "/"
        var recordings: [String: QABugVideo] = [:]
        for (branch, url) in videos {
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(base) else { continue }
            recordings[branch] = QABugVideo(path: String(path.dropFirst(base.count)), startsAt: videoStarts[branch] ?? 0)
        }
        return recordings
    }

    /// Tells what was filed, what was filed already and what could not be.
    private func report(_ results: [QAFilingResult]) {
        var created: [String] = [], already = 0, failures: [String] = [], ids: [String] = []
        for result in results {
            switch result.status {
            case .created(let id): created.append(id); ids.append(id)
            case .alreadyFiled(let id): already += 1; ids.append(id)
            case .failed(let message): failures.append(message)
            }
        }
        filedBugIDs = ids.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        var parts: [String] = []
        if !created.isEmpty { parts.append("Filed \(created.count == 1 ? "bug" : "bugs"): " + created.joined(separator: ", ") + ".") }
        if already > 0 { parts.append("\(already) already filed.") }
        if let first = failures.first { parts.append("\(failures.count) could not be filed: \(first)") }
        tell(parts)
    }

    private func tell(_ parts: [String]) {
        notice = ([notice] + parts.map { Optional($0) }).compactMap { $0 }.joined(separator: " ")
    }

    // MARK: The report of a branch

    /// What the branch cost a person, and the steps that cost the most.
    func effortSummary(_ result: QACheckResult) -> String {
        if scenario?.appKind == .api {
            return "\(result.steps.count) API steps · \(result.effort.milliseconds) ms"
        }
        let steps = result.steps.compactMap { step -> (title: String, effort: QAEffort)? in
            scenario?.node(step.node).map { (title: $0.title, effort: step.effort) }
        }
        var text = QAReview.branchSummary(effort: result.effort, costliest: steps)
        if result.effort.screens > 0 { text += " \(result.effort.screens) \(result.effort.screens == 1 ? "screen" : "screens")." }
        return text
    }
}
