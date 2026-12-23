import Foundation
import os
import XCTest
@testable import MarkView

extension QAScenarioHostTests {
    func checkStore() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qa-checks-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        checkStoreLocations(root: root)
        let scenario = changed(shop()) { $0.selected = [slow] }
        try checkStoreSaveAndBadID(root: root, scenario: scenario)
        checkStoreListingAndDeletion(root: root)
        try checkStoreRuns(root: root)
        try checkStoreLegacyRuns()
    }

    func checkStoreLocations(root: URL) {
        check("store: scenarios are reusable assets under .markview/qa", QAStore.scenariosFolder(root).path.hasSuffix("/.markview/qa/scenarios"))
        check("store: runs are local data under .dde/qa", QAStore.runURL(root, runID: "r1").path.hasSuffix("/.dde/qa/runs/r1/run.json"))
        check("store: an id is a plain file name", QAStore.safeID("Checkout / Card!") == "checkout-card" && QAStore.safeID("../../etc") == "etc" && QAStore.safeID("") == "scenario")
        check("store: an id is not longer than 60 characters", QAStore.safeID(String(repeating: "a", count: 200)).count == 60)
        check("store: a new scenario id is not one in use", QAStore.newScenarioID(title: "Checkout", existing: ["checkout"]) == "checkout-2" && QAStore.newScenarioID(title: "Checkout", existing: ["checkout", "checkout-2"]) == "checkout-3" && QAStore.newScenarioID(title: "Checkout", existing: []) == "checkout")
        let runID = QAStore.newRunID(at: now, suffix: "AB12")
        check("store: a run id carries the time and a suffix", runID.range(of: #"^\d{8}-\d{6}-ab12$"#, options: .regularExpression) != nil)
    }

    func checkStoreSaveAndBadID(root: URL, scenario: QAScenario) throws {
        do {
            try QAStore.saveScenario(scenario, root: root)
            check("store: a scenario is saved under its id", FileManager.default.fileExists(atPath: QAStore.scenariosFolder(root).appendingPathComponent("checkout.json").path))
            let listing = QAStore.loadScenarios(root)
            check("store: a saved scenario with its selection is read back whole", listing.scenarios == [scenario] && listing.unreadable.isEmpty)
        } catch { check("store: scenario saved (\(error))", false) }

        do {
            try QAStore.saveScenario(changed(shop()) { $0.id = "../x" }, root: root)
            check("store: an id that is a path is refused", false)
        } catch { check("store: an id that is a path is refused", (error as? QAStoreError) == .badID("../x")) }
    }

    func checkStoreListingAndDeletion(root: URL) {
        let folder = QAStore.scenariosFolder(root)
        try? "not json".write(to: folder.appendingPathComponent("broken.json"), atomically: true, encoding: .utf8)
        try? QAStore.save(changed(shop()) { $0.id = "future"; $0.schema = QAScenario.currentSchema + 1 }, to: folder.appendingPathComponent("future.json"))
        try? QAStore.save(changed(shop()) { $0.id = "other" }, to: folder.appendingPathComponent("misnamed.json"))
        let listing = QAStore.loadScenarios(root)
        check("store: only the usable scenario is listed", listing.scenarios.map(\.id) == ["checkout"])
        check("store: a damaged file, a newer one and a misnamed one are each reported", Set(listing.unreadable.map(\.file)) == ["broken.json", "future.json", "misnamed.json"])
        check("store: the reasons are told apart", listing.unreadable.first { $0.file == "future.json" }?.message.contains("newer") == true && listing.unreadable.first { $0.file == "misnamed.json" }?.message.contains("file name") == true)
        check("store: a damaged file is left as it was", (try? String(contentsOf: folder.appendingPathComponent("broken.json"), encoding: .utf8)) == "not json")

        let outside = QAStore.configFolder(root).appendingPathComponent("victim.json")
        try? "keep".write(to: outside, atomically: true, encoding: .utf8)
        QAStore.deleteScenario("../victim", root: root)
        check("store: a path is not a scenario to delete", FileManager.default.fileExists(atPath: outside.path) && FileManager.default.fileExists(atPath: folder.appendingPathComponent("checkout.json").path))
        QAStore.deleteScenario("checkout", root: root)
        check("store: delete removes that scenario only", !FileManager.default.fileExists(atPath: folder.appendingPathComponent("checkout.json").path) && FileManager.default.fileExists(atPath: folder.appendingPathComponent("broken.json").path))
    }

    func checkStoreRuns(root: URL) throws {
        let first = QARunRecord(id: "20261109-120000-aaaa", scenarioID: "checkout", targetID: "local", targetKind: .local, selected: [main], startedAt: now)
        let second = QARunRecord(id: "20261109-130000-bbbb", scenarioID: "checkout", targetID: "prod", targetKind: .production, selected: [slow], startedAt: now.addingTimeInterval(3600))
        do {
            try QAStore.saveRun(first, root: root)
            try QAStore.saveRun(second, root: root)
            check("store: runs are read back, newest first", QAStore.loadRuns(root).map(\.id) == [second.id, first.id])
            check("store: a run is read by its id", QAStore.loadRun(root, runID: first.id) == first && QAStore.loadRun(root, runID: "../x") == nil)
            let ignore = try? String(contentsOf: QAStore.localFolder(root).appendingPathComponent(".gitignore"), encoding: .utf8)
            check("store: runs are kept out of Git", ignore?.contains("\n*\n") == true)
            try "# mine\n".write(to: QAStore.localFolder(root).appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
            QAStore.prepareLocalFolder(root)
            check("store: an edited ignore file is not overwritten", (try? String(contentsOf: QAStore.localFolder(root).appendingPathComponent(".gitignore"), encoding: .utf8)) == "# mine\n")
        } catch { check("store: runs saved (\(error))", false) }
    }

    func checkStoreLegacyRuns() throws {
        // A run record is a schema-versioned store (AR-36). The legacy fixture is what the previous version wrote: the bare record, with
        // the `schema` field it carried inside it.
        do {
            let legacyRoot = FileManager.default.temporaryDirectory.appendingPathComponent("qa-legacy-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: legacyRoot) }
            let legacyRun = QARunRecord(id: "20261108-090000-cccc", scenarioID: "checkout", targetID: "local", targetKind: .local, selected: [main], startedAt: now)
            var bare = try JSONSerialization.jsonObject(with: QAStore.encoder.encode(legacyRun)) as? [String: Any] ?? [:]
            bare["schema"] = 1
            let file = QAStore.runURL(legacyRoot, runID: legacyRun.id)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: bare, options: [.prettyPrinted, .sortedKeys]).write(to: file)
            check("store legacy: a run written before the envelope loads intact", QAStore.loadRun(legacyRoot, runID: legacyRun.id) == legacyRun)
            check("store legacy: the list holds it and reading leaves it as written", QAStore.loadRuns(legacyRoot).map(\.id) == [legacyRun.id] && StoreFixture.envelope(file) == nil)
            try QAStore.saveRun(legacyRun, root: legacyRoot)
            check("store legacy: the next save writes the envelope and it reloads",
                  StoreFixture.envelope(file)?.schema == 1 && QAStore.loadRun(legacyRoot, runID: legacyRun.id) == legacyRun && StoreFixture.backups(of: file).isEmpty)

            try checkStoreDamagedAndNewerRuns(root: legacyRoot, legacyRun: legacyRun, file: file)
        } catch { check("store legacy: checks ran (\(error))", false) }
    }

    func checkStoreDamagedAndNewerRuns(root legacyRoot: URL, legacyRun: QARunRecord, file: URL) throws {
        let junk = Data("{ \"id\": ".utf8)
        try junk.write(to: file)
        check("store damaged: the run is not listed and the file is left as it is",
              QAStore.loadRun(legacyRoot, runID: legacyRun.id) == nil && QAStore.loadRuns(legacyRoot).isEmpty && StoreFixture.bytes(file) == junk)
        try QAStore.saveRun(legacyRun, root: legacyRoot)
        check("store damaged: a save keeps the old bytes in a dated backup",
              StoreFixture.backups(of: file).count == 1 && StoreFixture.bytes(StoreFixture.backups(of: file)[0]) == junk && QAStore.loadRun(legacyRoot, runID: legacyRun.id) == legacyRun)

        let future = Data(StoreFixture.newerFile(payload: "{}").utf8)
        try future.write(to: file)
        var refused = false
        do { try QAStore.saveRun(legacyRun, root: legacyRoot) } catch SchemaStoreError.newerSchemaVersion { refused = true }
        check("store newer: a save is refused and the file is untouched", refused && StoreFixture.bytes(file) == future && QAStore.loadRun(legacyRoot, runID: legacyRun.id) == nil)
    }
}
