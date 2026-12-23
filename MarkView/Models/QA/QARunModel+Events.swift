import AppKit
import MarkViewCore

// End-to-End QA: what the runner's events change on screen: the players' tiles, the feed, the branches in progress.

extension QARunModel {
    // MARK: Events

    func handle(_ event: QARunEvent) {
        switch event {
        case .runStarted, .runFinished:
            keepRecord(event)
        case .branchStarted(let branch, _):
            running.insert(branch, at: running.firstIndex { planIndex($0) > planIndex(branch) } ?? running.endIndex)
            runningNodes[branch] = nil
            showPlayers(of: branch)
            startVideo(branch)
        case .narration(let entry):
            recordings[entry.branch]?.subtitle = entry.text
            let key = entry.actor ?? Self.setupPlayer
            addFeed(FeedItem(id: 0, time: entry.time, kind: entry.kind, actor: entry.actor, node: entry.node, text: entry.text, picture: thumbnails[entry.branch]?[key],
                             screenshot: screenshots[entry.branch]?[key], screen: screenNumbers[entry.branch]?[key] ?? 0), of: entry.branch)
            addFrame(entry.branch)
        case .paused(let branch, let paused):
            showPause(of: branch, paused)
        case .screen(let screen):
            show(screen)
        case .input(let branch, let actor, let mark, let png):
            let key = actor ?? Self.setupPlayer
            var shown = recordings[branch]?.pictures ?? [:]
            if let png, let image = QAFrameComposer.image(from: png) { shown[key] = image }
            addFrame(branch, input: (key, mark), pictures: shown)
        case .nodeStarted, .nodeFinished:
            trackStep(event)
        case .branchFinished(let result):
            finishBranch(result)
        }
    }

    /// The record of the whole run arrives with its end.
    private func keepRecord(_ event: QARunEvent) {
        if case .runFinished(let finished) = event { record = finished }
    }

    private func showPause(of branch: String, _ paused: Bool) {
        if paused { pausedBranches.insert(branch) } else { pausedBranches.remove(branch) }
        isPaused = !pausedBranches.isEmpty
        pauseRequested = false
        recordings[branch]?.subtitle = paused ? "Execution paused" : "Execution resumed"
        addFrame(branch)
    }

    /// Where a branch is, and the review of the screen a step ended on.
    private func trackStep(_ event: QARunEvent) {
        if case .nodeStarted(let branch, let node, _, _) = event {
            runningNodes[branch] = node
            players.removeAll { $0.id == Self.tile(branch, nil) }
        } else if case .nodeFinished(let branch, let node, let effort) = event {
            if reviewDepth != .off, var last = pendingScreen.removeValue(forKey: Self.tile(branch, node)) {
                last.event.stepEffort = effort
                enqueue(last.event, shownAt: last.shownAt, endOfStep: true)
            }
        }
    }

    private func finishBranch(_ result: QACheckResult) {
        let branch = result.branch
        results.insert(result, at: results.firstIndex { planIndex($0.branch) > planIndex(branch) } ?? results.endIndex)
        running.removeAll { $0 == branch }
        runningNodes[branch] = nil
        pausedBranches.remove(branch)
        isPaused = !pausedBranches.isEmpty
        pendingScreen = pendingScreen.filter { $0.value.event.branch != branch }
        finishVideo(branch)
        reviewQueues[branch]?.finish()
    }

    /// The id of a player's tile: each branch in progress shows its own players, and the session that prepares data is nobody's.
    static func tile(_ branch: String, _ actor: String?) -> String { "\(branch)|\(actor ?? setupPlayer)" }

    /// Where a branch is in the plan; a branch the plan does not have comes last.
    private func planIndex(_ branch: String) -> Int { plan?.branches.firstIndex { $0.id == branch } ?? Int.max }

    /// A branch that starts takes the place of the branches that have ended: their tiles and pictures go, its players' tiles come.
    private func showPlayers(of branch: String) {
        players.removeAll { !running.contains($0.branch) }
        screenshots = screenshots.filter { running.contains($0.key) }
        thumbnails = thumbnails.filter { running.contains($0.key) }
        guard let scenario, let found = plan?.branches.first(where: { $0.id == branch }) else { return }
        for actor in scenario.actors(in: found) {
            let name = scenario.actors.first { $0.id == actor }?.name ?? actor
            players.append(Player(id: Self.tile(branch, actor), branch: branch, actor: actor, name: playerName(name, branch)))
        }
    }

    private func playerName(_ name: String, _ branch: String) -> String {
        guard let label = branchLabel(branch) else { return name }
        return "\(name) · \(label)"
    }

    /// The label that tells a branch's tiles and feed lines from the other branches' when they run side by side; nil when one runs at a
    /// time, whose tiles and lines need none.
    private func branchLabel(_ branch: String) -> String? {
        guard sideBySide else { return nil }
        return labels[branch] ?? branch
    }

    private func show(_ screen: QAScreenEvent) {
        let branch = screen.branch
        let key = screen.actor ?? Self.setupPlayer
        let id = Self.tile(branch, screen.actor)
        if screen.actor == nil, !players.contains(where: { $0.id == id }) {
            let first = players.firstIndex { $0.branch == branch } ?? players.endIndex
            players.insert(Player(id: id, branch: branch, actor: key, name: playerName("Preparation", branch)), at: first)
        }
        guard let index = players.firstIndex(where: { $0.id == id }) else { return }
        players[index].address = screen.observation.address
        players[index].title = screen.observation.title
        guard let png = screen.png, let full = QAFrameComposer.image(from: png) else { return }
        recordings[branch]?.pictures[key] = full
        screenshots[branch, default: [:]][key] = png
        screenCount += 1
        screenNumbers[branch, default: [:]][key] = screenCount
        let thumbnail = QAFrameComposer.thumbnail(from: png)
        thumbnails[branch, default: [:]][key] = thumbnail
        players[index].picture = thumbnail
        addFrame(branch)
        guard screen.isNew, let node = screen.node, reviewDepth != .off else { return }
        let shown = PendingScreen(event: screen, shownAt: max(0, Date().timeIntervalSince(runStart)))
        if let earlier = pendingScreen.updateValue(shown, forKey: Self.tile(branch, node)), reviewDepth == .screens {
            enqueue(earlier.event, shownAt: earlier.shownAt, endOfStep: false)
        }
    }

    /// A line of the feed. The lines of branches running side by side interleave, so each begins with its branch's label, the one its
    /// players' tiles carry, to be read in turn and matched to the branch's video.
    func addFeed(_ item: FeedItem, of branch: String) {
        var line = item
        line.id = nextFeedID
        if let label = branchLabel(branch) { line.text = "\(label) · \(item.text)" }
        feed.append(line)
        nextFeedID += 1
    }

    /// The newest screenshot of a player's tile as it was taken, for the viewer; nil before the first one and once the tile is gone.
    func screenshot(ofPlayer id: String) -> Data? {
        guard let player = players.first(where: { $0.id == id }) else { return nil }
        return screenshots[player.branch]?[player.actor]
    }
}
