import Combine
import Foundation
@testable import MarkView

@MainActor
final class InsightFixtureHost: InsightHost {
    var sessions: [InsightSession] = []
    var active: InsightSession?
    var events: [String] = []
    var insightSessions: [InsightSession] { sessions }
    var activeInsightSession: InsightSession? { active }
    func showInsightTab(_ session: InsightSession, placeholder: URL) {
        sessions.append(session)
        active = session
        events.append("show")
    }
    func removeInsightTab(sessionID: UUID) {
        sessions.removeAll { $0.id == sessionID }
        if active?.id == sessionID { active = nil }
        events.append("remove")
    }
}

/// The editor page: it listens to the coordinator while an insight tab is routed, and records that it was asked to drop the blobs.
@MainActor
final class InsightFixturePage {
    let host: InsightFixtureHost
    private var listening: AnyCancellable?
    init(host: InsightFixtureHost, coordinator: InsightCoordinator) {
        self.host = host
        listening = coordinator.blobReleases.sink { [weak self] in self?.host.events.append("release") }
    }
}
