import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private func check(_ condition: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(condition, message, file: file, line: line)
}

/// What the jobs wrote, and which ones were cut off.
@MainActor
final class NewProjectJobLog {
    var written: [String] = []
    var cancelled: [String] = []
    /// The folder the store had when a job woke up and read it through its assistant (nil: a folder is not open, which a new draft never has).
    var woke: [String] = []

    func work(_ label: String, nanoseconds: UInt64) -> @MainActor (FeatureAssistant) async -> Void {
        return { [self] assistant in
            try? await Task.sleep(nanoseconds: nanoseconds)
            // The way every AI step reads the store once more after its call.
            _ = assistant.store.root
            woke.append(label)
            if Task.isCancelled {
                cancelled.append(label)
                return
            }
            written.append(label)
        }
    }
}

/// Closing the New Project sheet cancels what it runs, and the store stays for a job still in flight.
@MainActor
struct NewProjectCancelChecks {
    let isolatedSettings: Settings
    let draftStore: ProjectDraftStore

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return condition()
    }

    func startAndRestart() async {
        print("-- a job started through the assistant")
        let flow = NewProjectFlow(settings: isolatedSettings, drafts: draftStore)
        let log = NewProjectJobLog()
        check(flow.assistant.start("explore:a", log.work("a", nanoseconds: 300_000_000)), "the job starts")
        check(flow.store.jobs.isRunning("explore:a"), "it runs under its key in the store's jobs")
        check(!flow.assistant.start("explore:a", log.work("again", nanoseconds: 10_000_000)), "a second start of the key is refused")
        check(flow.assistant.error?.contains("already running") == true, "and says the step is already running")
        check(flow.assistant.start("decide:a", log.work("other", nanoseconds: 10_000_000)), "another key runs beside it")
        check(await waitUntil { log.written.contains("a") && log.written.contains("other") }, "both finish and write")
        check(!log.written.contains("again"), "the refused work never ran")
        check(await waitUntil { !flow.store.jobs.isRunning("explore:a") }, "a finished job leaves its key free")
        check(flow.assistant.start("explore:a", log.work("a2", nanoseconds: 10_000_000)), "the same key starts again")
        check(await waitUntil { log.written.contains("a2") }, "and writes")
    }

    func closeEndsTheJobs() async {
        print("-- the sheet closes while a job runs")
        let flow = NewProjectFlow(settings: isolatedSettings, drafts: draftStore)
        let log = NewProjectJobLog()
        check(flow.assistant.start("explore:slow", log.work("slow", nanoseconds: 5_000_000_000)), "a slow job starts")
        flow.close()
        check(!flow.store.jobs.isRunning("explore:slow"), "closing frees its key at once")
        check(await waitUntil(1) { log.cancelled == ["slow"] }, "the job is cut off without waiting for its call")
        check(log.written.isEmpty, "a cut off job writes nothing")
        check(flow.assistant.start("explore:slow", log.work("again", nanoseconds: 10_000_000)), "the same key starts again after a close")
        check(await waitUntil { log.written == ["again"] }, "and writes")
    }

    func closeEndsTheStep() async {
        print("-- the sheet closes while a step is started")
        var fired = 0
        let open = NewProjectFlow(settings: isolatedSettings, drafts: draftStore)
        open.startDiscard { fired += 1 }
        check(await waitUntil { fired == 1 }, "a step that is not cut off runs to its end")
        let closed = NewProjectFlow(settings: isolatedSettings, drafts: draftStore)
        closed.startDiscard { fired += 10 }
        closed.close()
        try? await Task.sleep(nanoseconds: 300_000_000)
        check(fired == 1, "a step that the close cut off does not report its end")
    }

    func storeOutlivesTheSheet() async {
        print("-- the sheet is gone before the job wakes")
        let log = NewProjectJobLog()
        weak var weakFlow: NewProjectFlow?
        weak var weakStore: FeatureStore?
        do {
            let flow = NewProjectFlow(settings: isolatedSettings, drafts: draftStore)
            weakFlow = flow
            weakStore = flow.store
            flow.assistant.start("explore:late", log.work("late", nanoseconds: 400_000_000))
            flow.close()
        }
        check(weakFlow == nil, "the flow is released when the sheet lets go of it")
        check(weakStore != nil, "the store is still there for the job in flight")
        check(await waitUntil { log.woke == ["late"] }, "the cut off job wakes and reads its store without a trap")
        check(log.cancelled == ["late"], "and sees that it was cut off")
        check(await waitUntil { weakStore == nil }, "the store is released once the job has ended")
    }
}
