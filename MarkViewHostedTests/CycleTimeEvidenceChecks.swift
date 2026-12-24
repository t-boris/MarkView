import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The delivery-evidence timeline and the cycle-time settings file.
extension CycleTimeFixture {
    func checkEvidenceAndSettings() {
        checkPullRequestEvidence()
        checkDirectEvidence()
        checkSettingsFiles()
    }

    private func pullRequestEvents() -> [LifecycleEvent] {
        [
            event(.workStarted, "Implement with AI · Claude", at: at(0), model: "Claude Opus 5.5"),
            event(.pullRequestOpened, "PR #7", at: at(2)),
            event(.ciRequested, "PR #7", at: at(2.1)),
            event(.ciStarted, "PR #7", at: at(2.2)),
            event(.ciRequested, "PR #7 · re-run 2 of run 9", at: at(3)),
            event(.ciPassed, "PR #7", at: at(4)),
            event(.approved, "PR #7", at: at(5)),
            event(.mergedToMain, "PR #7", at: at(6)),
            event(.pullRequestOpened, "Status implemented", at: at(7)),
            event(.approved, "PR #8", at: at(8), source: .manual),
        ]
    }

    private func checkPullRequestEvidence() {
        let events = pullRequestEvents()
        let pr = EvidenceTimings.timeline(events, directToMain: false)
        check("evidence: the model is the one on the start event", pr.model == "Claude Opus 5.5" && pr.started == at(0))
        check("evidence: lines of the retired observer and of manual marks are not read", pr.units.map(\.name) == ["PR #7"] && events.filter(\.isEvidence).count == 8)
        let unit = pr.units[0]
        check("evidence: a pull request process shows the opening, the approval and the merge, in time order",
              unit.rows.map(\.stage) == [.pullRequestOpened, .ciRequested, .ciStarted, .ciPassed, .approved, .mergedToMain])
        check("evidence: each row is timed from the one before, the first from the start", unit.rows.first?.since == 2 * hour && unit.rows.last?.since == hour)
        check("evidence: CI queue, CI time and re-runs", abs((unit.queue ?? 0) - 0.1 * hour) < 1 && abs((unit.ciTime ?? 0) - 1.8 * hour) < 1 && unit.reruns == 1)
    }

    private func checkDirectEvidence() {
        let events = pullRequestEvents()
        let direct = EvidenceTimings.timeline([
            event(.workStarted, "Implement with AI", at: at(0)),
            event(.mergedToMain, "commit abc1234", at: at(1)),
            event(.pullRequestOpened, "commit abc1234", at: at(1.5)),
            event(.ciRequested, "commit abc1234", at: at(1.1)),
            event(.ciPassed, "commit abc1234", at: at(1.6)),
        ], directToMain: true)
        check("evidence: a direct process has no pull request or review row and CI may follow the merge",
              direct.units.first?.rows.map(\.stage) == [.mergedToMain, .ciRequested, .ciPassed])
        let reused = EvidenceTimings.timeline(events, directToMain: false, since: at(5.5))
        check("evidence: lines recorded before the item existed are left out", reused.started == nil && reused.units.map(\.name) == ["PR #7"] && reused.units[0].rows.map(\.stage) == [.mergedToMain])
        check("evidence: none gives an empty timeline", EvidenceTimings.timeline([], directToMain: false) == EvidenceTimeline(started: nil, model: nil, units: []))
    }

    private func checkSettingsFiles() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cycle-time-checks-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = CycleSettingsFile.url(projectRoot: folder)
        let settings = CycleSettings(since: Date(timeIntervalSince1970: 1_790_000_000), excluded: []).excluding(.bug, "BUG-1", reason: "import", at: Date(timeIntervalSince1970: 1_790_000_100))
        checkSettingsRoundTrip(settings, url: url)
        checkDamagedSettings(settings, url: url)

        // The file is a schema-versioned store (AR-36). The legacy fixture is the bare settings the previous version wrote (ISO 8601 dates).
        let legacyURL = CycleSettingsFile.url(projectRoot: folder.appendingPathComponent("legacy", isDirectory: true))
        checkLegacySettings(legacyURL)
        checkNewerSettings(settings, url: legacyURL)
    }

    private func checkSettingsRoundTrip(_ settings: CycleSettings, url: URL) {
        check("settings file: where it lives", url.path.hasSuffix("/.dde/lifecycle/cycle-time.json"))
        check("settings file: none is the empty settings", CycleSettingsFile.load(url) == .settings(.empty))
        do {
            try CycleSettingsFile.save(settings, to: url)
            check("settings file: a round trip keeps the date and the exclusions", CycleSettingsFile.load(url) == .settings(settings))
        } catch { check("settings file: saved (\(error))", false) }
    }

    private func checkDamagedSettings(_ settings: CycleSettings, url: URL) {
        try? "not json".write(to: url, atomically: true, encoding: .utf8)
        if case .unreadable(let message) = CycleSettingsFile.load(url) { check("settings file: a damaged file is reported", message.contains("cycle-time.json")) } else { check("settings file: a damaged file is reported", false) }
        check("settings file: and left as it was", (try? String(contentsOf: url, encoding: .utf8)) == "not json")
        do {
            try CycleSettingsFile.save(settings, to: url)
            check("settings file: a save over a damaged file keeps its bytes in a dated backup",
                  StoreFixture.backups(of: url).count == 1 && StoreFixture.bytes(StoreFixture.backups(of: url)[0]) == Data("not json".utf8)
                  && CycleSettingsFile.load(url) == .settings(settings))
        } catch { check("settings file: saved over a damaged file (\(error))", false) }
    }

    private func checkLegacySettings(_ legacyURL: URL) {
        StoreFixture.write("""
        {
          "excluded" : [ { "at" : "2026-10-01T10:00:00Z", "issue" : "BUG-1", "kind" : "bug", "reason" : "import" } ],
          "since" : "2026-09-01T00:00:00Z"
        }
        """, to: legacyURL)
        if case .settings(let upgraded) = CycleSettingsFile.load(legacyURL) {
            check("settings legacy: the date and the exclusion survive", upgraded.since != nil && upgraded.isExcluded(.bug, "BUG-1") && upgraded.exclusion(.bug, "BUG-1")?.reason == "import")
            check("settings legacy: reading leaves the file as written", StoreFixture.envelope(legacyURL) == nil)
            do {
                try CycleSettingsFile.save(upgraded, to: legacyURL)
                check("settings legacy: the next save writes the envelope and it reloads",
                      StoreFixture.envelope(legacyURL)?.schema == 1 && CycleSettingsFile.load(legacyURL) == .settings(upgraded) && StoreFixture.backups(of: legacyURL).isEmpty)
            } catch { check("settings legacy: saved (\(error))", false) }
        } else { check("settings legacy: the file loads", false) }
    }

    private func checkNewerSettings(_ settings: CycleSettings, url legacyURL: URL) {
        let futureBytes = Data(StoreFixture.newerFile(payload: "{}").utf8)
        try? futureBytes.write(to: legacyURL)
        if case .unreadable(let message) = CycleSettingsFile.load(legacyURL) { check("settings newer: it is reported as from a newer MarkView", message.contains("newer")) } else { check("settings newer: it is reported", false) }
        var refusedNewer = false
        do { try CycleSettingsFile.save(settings, to: legacyURL) } catch SchemaStoreError.newerSchemaVersion { refusedNewer = true } catch {}
        check("settings newer: a save is refused and the file is untouched", refusedNewer && StoreFixture.bytes(legacyURL) == futureBytes)
    }
}
