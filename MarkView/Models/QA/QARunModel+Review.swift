import MarkViewCore
import OSLog

// End-to-End QA: the review of the screens (REQ-008).

extension QARunModel {
    // MARK: The review of the screens (REQ-008)

    func enqueue(_ screen: QAScreenEvent, shownAt: Double, endOfStep: Bool) {
        guard screen.png != nil, let queue = reviewQueues[screen.branch], queued[screen.branch, default: []].count < Self.maxReviews else { return }
        let signature = QAScreen.signature(address: screen.observation.address, snapshot: screen.observation.snapshot)
        guard queued[screen.branch, default: []].insert(signature).inserted else { return }
        reviewing += 1
        queue.yield(ReviewJob(event: screen, endOfStep: endOfStep, shownAt: shownAt))
    }

    func finishReviewQueues() {
        for queue in reviewQueues.values { queue.finish() }
    }

    func review(_ job: ReviewJob) async {
        defer { reviewing -= 1 }
        let screen = job.event
        // The cap and the screens shown before are counted here, in the order of the plan, so the run reviews the same screens and
        // numbers their frames the same way whichever branch ended first.
        let signature = QAScreen.signature(address: screen.observation.address, snapshot: screen.observation.snapshot)
        guard reviewsMade < Self.maxReviews, reviewed.insert(signature).inserted else { return }
        reviewsMade += 1
        let number = reviewsMade
        guard !Task.isCancelled, let scenario, let root, let png = screen.png else { return }
        guard let node = screen.node.flatMap({ scenario.node($0) }), let app = scenario.app(scenario.appID(of: node) ?? "") else { return }
        let actorName = screen.actor.flatMap { id in scenario.actors.first { $0.id == id }?.name } ?? "the user"
        let input = QAReviewInput(app: app, node: node, actorName: actorName, screenAddress: screen.observation.address, screenTitle: screen.observation.title,
                                  snapshot: screen.observation.snapshot, effort: screen.stepEffort, branchEffort: screen.branchEffort, evidence: screen.evidence,
                                  alreadyReported: findings.map(\.title), endOfStep: job.endOfStep, language: QALanguage.name(of: scenario))
        let folder = QAStore.runFolder(root, runID: runID)
        let relative = "frames/\(number).png"
        let file = folder.appendingPathComponent(relative)
        guard await Self.writeFrame(png, to: file), !Task.isCancelled else { return }

        var request = CLICompletion.Request(project: root, prompt: QAReview.prompt(input) + "\n\nThe screenshot is the image file at \(file.path). Open it and look at it before you answer.",
                                            systemPrompt: QAReview.systemPrompt(), jsonSchema: QAReview.schema, readableFolder: folder)
        request.timeout = 150
        request.assistantOverride = selectedAssistant
        request.images = [file]
        request.effort = "low"
        request.task = .qa(scenario: scenario.id, run: runID)
        do {
            let result = try await AIOperation<CLICompletion.Request, CLICompletion.Result>.ask(request, as: .qaReview)
            reviewCost += result.costUSD ?? 0
            let found = QAReview.parse(result.structured, input: input, firstFindingNumber: findings.count + 1)
            add(found, from: job, app: app, frame: relative, png: png)
        } catch is CancellationError {
            return
        } catch {
            notice = "A screen could not be reviewed: \(error.localizedDescription)"
        }
    }

    /// Writes the screen the assistant is to look at, off the main thread; false when it could not be written.
    private static func writeFrame(_ png: Data, to file: URL) async -> Bool {
        await Task.detached(priority: .utility) { () -> Bool in
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try AtomicFile.write(png, to: file)
                return true
            } catch {
                AppLog.app.error("QA review frame could not be written: \(error.localizedDescription)")
                return false
            }
        }.value
    }

    private func add(_ found: [QAFinding], from job: ReviewJob, app: QAApp, frame: String, png: Data) {
        let screen = job.event
        let picture = QAFrameComposer.thumbnail(from: png)
        let at = job.shownAt
        for var finding in found {
            finding.frame = frame
            finding.time = at
            finding.app = app.id
            finding.branch = screen.branch
            findings.append(finding)
            addFeed(FeedItem(id: 0, time: at, kind: .observation, actor: screen.actor, node: screen.node, text: finding.title, picture: picture, screenshot: png,
                             screen: -(findings.count), finding: finding), of: screen.branch)
        }
    }
}
