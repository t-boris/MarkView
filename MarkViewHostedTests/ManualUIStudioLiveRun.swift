import Foundation
@testable import MarkView

/// One manual run against an open Studio session: what it waits for and reports.
@MainActor
struct LiveStudioRun {
    let session: StudioSession
    let totals: LiveTotals
    let started: Date

    func elapsed() -> String {
        String(format: "%4.0fs", Date().timeIntervalSince(started))
    }

    func open(_ target: WebAppTarget) async {
        session.start(target)
        _ = await waitUntil(600) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
        print("[\(elapsed())] opened: \(session.state) \(session.stateDetail)")
    }

    func problems() -> [String] {
        session.sessionLog.entries.filter(\.problem).map { String($0.text.prefix(220)).replacingOccurrences(of: "\n", with: " ") }
    }

    func repairLines() -> [String] {
        session.sessionLog.entries.map(\.text).filter { $0.hasPrefix("Repair") || $0.hasPrefix("Not caused") || $0.hasPrefix("Fixed data") }
            .map { String($0.prefix(260)).replacingOccurrences(of: "\n", with: " ") }
    }

    func activate(_ scenarioName: String) async -> Bool {
        guard let wanted = session.savedScenarios.first(where: { $0.name == scenarioName || $0.id == scenarioName }) else {
            print("No scenario named \(scenarioName); saved: \(session.savedScenarios.map(\.name))")
            await session.close()
            return false
        }
        print("[\(elapsed())] activating scenario \(wanted.name)")
        session.activate(wanted)
        _ = await waitUntil(300) { session.busy == nil }
        return true
    }

    func waitUntil(_ timeout: TimeInterval, _ condition: @escaping () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return condition()
    }
}
