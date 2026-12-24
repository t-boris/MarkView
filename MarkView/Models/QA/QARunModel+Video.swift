import AppKit
import MarkViewCore
import OSLog

// End-to-End QA: the recording of each branch with its subtitles (REQ-009).

extension QARunModel {
    // MARK: The video (REQ-009)

    func startVideo(_ branch: String) {
        guard recordVideo, let root, let scenario, scenario.appKind != .api, let plan, let index = plan.branches.firstIndex(where: { $0.id == branch }) else { return }
        var slots = scenario.actors(in: plan.branches[index])
        if slots.isEmpty { slots = [Self.setupPlayer] }
        let size = QAFrameComposer.pictureSize(players: slots.count)
        // Numbered by the branch's place in the plan, as the run's report looks for it (QARunArchive).
        let url = QAStore.runFolder(root, runID: runID).appendingPathComponent("branch-\(index + 1).mp4")
        let start = Date()
        do {
            recordings[branch] = Recording(writer: try QAVideoWriter(url: url, pictureSize: size), slots: slots, start: start)
            videoStarts[branch] = start.timeIntervalSince(runStart)
        } catch { notice = "The video could not be started: \(error.localizedDescription)" }
    }

    /// The latest pictures of a branch's players, side by side, with the subtitle that is current, at this second of the branch.
    func addFrame(_ branch: String, input: (String, QAInputMark)? = nil, pictures source: [String: CGImage]? = nil) {
        guard let recording = recordings[branch] else { return }
        let slots = recording.slots
        let pictures = source ?? recording.pictures
        var shown = slots.map { pictures[$0] }
        // The session that prepares data is nobody's: it takes the first player's place until the steps begin.
        if let setup = pictures[Self.setupPlayer], !shown.isEmpty, shown[0] == nil { shown[0] = setup }
        var marks: [Int: QAInputMark] = [:]
        if let (key, mark) = input, let index = key == Self.setupPlayer ? (shown.isEmpty ? nil : 0) : slots.firstIndex(of: key) { marks[index] = mark }
        let names = slots.map(videoName)
        guard let composed = QAFrameComposer.compose(shown, marks: marks, names: names) else { return }
        do { try recording.writer.append(composed, at: max(0, Date().timeIntervalSince(recording.start)), subtitle: recording.subtitle,
                                         minimumDuration: input == nil ? 0 : 0.75) } catch {
            notice = "The video stopped: \(error.localizedDescription)"
            recordings[branch] = nil
        }
    }

    /// The name a player has in a branch's video, which is the branch's own: without the branch's name that its tile may carry.
    private func videoName(_ id: String) -> String {
        if id == Self.setupPlayer { return "Preparation" }
        return scenario?.actors.first { $0.id == id }?.name ?? id
    }

    func finishVideo(_ branch: String) {
        guard let writer = recordings.removeValue(forKey: branch)?.writer else { return }
        let task = Task { [weak self] in
            do {
                let url = try await writer.finish()
                self?.videos[branch] = url
            } catch QAVideoError.noFrames {
                // Nothing was shown, so the writer removed the file and there is nothing to keep.
                AppLog.app.debug("QA recording had no frames; no video is kept")
            } catch {
                self?.notice = "The video could not be finished: \(error.localizedDescription)"
            }
        }
        videoTasks.append(task)
    }
}
