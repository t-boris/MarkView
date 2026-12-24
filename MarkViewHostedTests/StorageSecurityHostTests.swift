import Foundation
import MarkViewCore
import XCTest
@testable import MarkView


private struct StorageSecuritySample: Codable, Equatable {
    var recentPaths: [String]
    var maxItems: Int
}

extension EditorHostTests {
    @MainActor func testVersionedStorageAndSecurityConfiguration() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("mv-phase6-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. AR-36, AR-39 & FU-04: SchemaVersionedStore, non-clobbering corrupt backups, and downgrade refusal
        let store = SchemaVersionedStore<StorageSecuritySample>(currentSchemaVersion: 2)
        checkMissingAndLegacyStoreFiles(store, in: tempDir)
        let updatedRecord = StorageSecuritySample(recentPaths: ["/tmp/a", "/tmp/b"], maxItems: 25)
        checkCorruptStoreBackups(store, updatedRecord: updatedRecord, in: tempDir)
        checkNewerSchemaRefusal(store, updatedRecord: updatedRecord, in: tempDir)
        checkLegacyVersionField(store, in: tempDir)

        // The contract every store of AR-36/AR-39 relies on, beyond the legacy upgrade above.
        let optionalStore = checkedOptionalPayloadStore(in: tempDir)
        checkStoreDates(in: tempDir)
        checkRecentFilesStore(in: tempDir)
        checkStoreFileModes(optionalStore, in: tempDir)

        // 2. AR-40: the control socket token, its file, the peer check and the shared server protection are checked over real
        //    sockets by the MarkViewCore PrivateSocketTests (and, per server, remote-browser-, remote-workspace- and cockpit-host-bridge-tests).
        let ancestors = BrowserAgentTools.ancestorPIDs(startingAt: getpid())
        expectTrue(ancestors.first == getpid(), "AR-40: ancestorPIDs(startingAt:) starts from kernel-verified peer PID")
        checkTransportSecurity()
    }
}

/// An envelope payload of optional fields only.
private struct AllOptional: Codable, Equatable { var a: String?; var b: Int? }

private extension EditorHostTests {
    func checkMissingAndLegacyStoreFiles(_ store: SchemaVersionedStore<StorageSecuritySample>, in tempDir: URL) {
        let fileURL = tempDir.appendingPathComponent("prefs.json")

        let missingResult = store.load(from: fileURL)
        if case .missing = missingResult {
            expectTrue(true, "AR-36: StoreLoadResult returns .missing when file does not exist")
        } else {
            expectTrue(false, "AR-36: StoreLoadResult returns .missing when file does not exist")
        }

        // Legacy unversioned JSON upgrades transparently with schemaVersion == 0
        let legacyData = try! JSONEncoder().encode(StorageSecuritySample(recentPaths: ["/tmp/a"], maxItems: 10))
        try! legacyData.write(to: fileURL)
        let legacyResult = store.load(from: fileURL)
        if case .loaded(let val, let version) = legacyResult {
            expectTrue(val == StorageSecuritySample(recentPaths: ["/tmp/a"], maxItems: 10) && version == 0,
                  "AR-36: SchemaVersionedStore transparently loads legacy unversioned JSON as schemaVersion 0")
        } else {
            expectTrue(false, "AR-36: SchemaVersionedStore transparently loads legacy unversioned JSON")
        }
    }

    /// Corrupted file detection & multiple non-clobbering .corrupt-<timestamp>-<suffix> backups
    func checkCorruptStoreBackups(_ store: SchemaVersionedStore<StorageSecuritySample>, updatedRecord: StorageSecuritySample, in tempDir: URL) {
        let fileURL = tempDir.appendingPathComponent("prefs.json")
        try! Data("{broken json 1".utf8).write(to: fileURL)
        let corruptResult = store.load(from: fileURL)
        expectTrue(corruptResult.isCorrupted, "AR-36: StoreLoadResult distinguishes .corrupted from .missing")
        try! store.save(updatedRecord, to: fileURL, permissions: 0o600)

        try! Data("{broken json 2".utf8).write(to: fileURL)
        try! store.save(updatedRecord, to: fileURL, permissions: 0o600)
        let backups = ((try? FileManager.default.contentsOfDirectory(atPath: tempDir.path)) ?? [])
            .filter { $0.hasPrefix("prefs.json.corrupt-") }
        expectTrue(backups.count == 2,
              "FU-04: SchemaVersionedStore preserves non-clobbering timestamped .corrupt backups across repeated failures")

        let perms = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0
        expectTrue(perms == 0o600, "AR-39/FU-04: SchemaVersionedStore writes private files atomically with 0o600 permissions")

        let savedResult = store.load(from: fileURL)
        if case .loaded(let val, let version) = savedResult {
            expectTrue(val == updatedRecord && version == 2, "AR-36: SchemaVersionedStore writes and reloads schemaVersion 2 envelope atomically")
        } else {
            expectTrue(false, "AR-36: SchemaVersionedStore writes and reloads schemaVersion 2 envelope")
        }
    }

    /// Newer-schema downgrade protection (`FU-04`)
    func checkNewerSchemaRefusal(_ store: SchemaVersionedStore<StorageSecuritySample>, updatedRecord: StorageSecuritySample, in tempDir: URL) {
        let futureURL = tempDir.appendingPathComponent("future-prefs.json")
        let futurePayload = Data(#"{"schema":99,"updatedAt":"2026-11-15T00:00:00Z","data":{"recentPaths":[],"maxItems":1}}"#.utf8)
        try! futurePayload.write(to: futureURL)
        let newerLoad = store.load(from: futureURL)
        expectTrue(newerLoad.isNewerSchema, "FU-04: SchemaVersionedStore returns .newerSchema when on-disk schema exceeds currentSchemaVersion")
        var threwNewer = false
        do {
            try store.save(updatedRecord, to: futureURL)
        } catch let err as SchemaStoreError {
            if case .newerSchemaVersion(_, let found, let supported) = err, found == 99, supported == 2 {
                threwNewer = true
            }
        } catch {}
        let preservedFutureData = try? Data(contentsOf: futureURL)
        expectTrue(threwNewer && preservedFutureData == futurePayload,
              "FU-04: SchemaVersionedStore.save throws SchemaStoreError.newerSchemaVersion and leaves newer file untouched")
    }

    func checkLegacyVersionField(_ store: SchemaVersionedStore<StorageSecuritySample>, in tempDir: URL) {
        struct LegacyRecordWithVersionField: Codable, Equatable {
            var recentPaths: [String]
            var maxItems: Int
            var version: Int
        }
        let legacyVersionFieldURL = tempDir.appendingPathComponent("legacy-version-field.json")
        let legacyVersionFieldData = try! JSONEncoder().encode(
            LegacyRecordWithVersionField(recentPaths: ["/tmp/legacy"], maxItems: 5, version: 99)
        )
        try! legacyVersionFieldData.write(to: legacyVersionFieldURL)
        let legacyVersionLoad = store.load(from: legacyVersionFieldURL)
        if case .loaded(let val, let schemaVer) = legacyVersionLoad {
            expectTrue(val == StorageSecuritySample(recentPaths: ["/tmp/legacy"], maxItems: 5) && schemaVer == 0,
                  "FU-04/FU-14: SchemaVersionedStore ignores legacy payload version field instead of mistaking it for envelope schema")
        } else {
            expectTrue(false, "FU-04/FU-14: SchemaVersionedStore loads legacy payload with version field as schemaVersion 0")
        }
    }

    /// An envelope whose payload cannot be read is damage, never an empty legacy payload: a payload of optional fields would
    /// otherwise load as empty and the next save would replace the real content.
    func checkedOptionalPayloadStore(in tempDir: URL) -> SchemaVersionedStore<AllOptional> {
        let optionalStore = SchemaVersionedStore<AllOptional>()
        let wrongEnvelope = tempDir.appendingPathComponent("wrong-envelope.json")
        let wrongBytes = Data(#"{"schema":1,"updatedAt":"2026-11-15T00:00:00Z","data":{"a":["not","a","string"]}}"#.utf8)
        try! wrongBytes.write(to: wrongEnvelope)
        expectTrue(optionalStore.load(from: wrongEnvelope).isCorrupted, "AR-36: an envelope with an unreadable payload is corrupted, not an empty legacy payload")
        // A legacy document that is not an envelope still loads when every field is optional.
        let bareOptional = tempDir.appendingPathComponent("bare-optional.json")
        try! Data(#"{"a":"x"}"#.utf8).write(to: bareOptional)
        expectTrue(optionalStore.load(from: bareOptional).value == AllOptional(a: "x", b: nil), "AR-36: a bare payload of optional fields loads as schema 0")
        return optionalStore
    }

    /// Dates: a store whose old files used the default numeric dates reads them, and the same store reads ISO 8601 ones.
    func checkStoreDates(in tempDir: URL) {
        struct Stamped: Codable, Equatable { var at: Date }
        let numeric = SchemaVersionedStore<Stamped>(dates: .referenceDate)
        let numericURL = tempDir.appendingPathComponent("numeric.json")
        try! JSONEncoder().encode(Stamped(at: Date(timeIntervalSinceReferenceDate: 800_000_000))).write(to: numericURL)
        expectTrue(numeric.load(from: numericURL).value == Stamped(at: Date(timeIntervalSinceReferenceDate: 800_000_000)), "AR-36: a legacy file with numeric dates loads")
        try! numeric.save(Stamped(at: Date(timeIntervalSinceReferenceDate: 800_000_000)), to: numericURL)
        expectTrue(numeric.load(from: numericURL).value == Stamped(at: Date(timeIntervalSinceReferenceDate: 800_000_000)) && StoreFixture.envelope(numericURL)?.schema == 1,
              "AR-36: the envelope keeps numeric dates exact")
        let isoURL = tempDir.appendingPathComponent("iso.json")
        try! Data(#"{"at":"2026-11-01T10:00:00Z"}"#.utf8).write(to: isoURL)
        expectTrue(numeric.load(from: isoURL).value != nil, "AR-36: a legacy file with ISO 8601 dates loads in a numeric-dates store")
    }

    /// recentFiles.json: the previous version wrote a bare JSON array of paths.
    func checkRecentFilesStore(in tempDir: URL) {
        let recents = SchemaVersionedStore<[String]>()
        let recentsURL = tempDir.appendingPathComponent("recentFiles.json")
        try! Data(#"["/Users/me/a.md","/Users/me/b.md"]"#.utf8).write(to: recentsURL)
        expectTrue(recents.load(from: recentsURL).value == ["/Users/me/a.md", "/Users/me/b.md"], "AR-36: a legacy recent-files array loads intact")
        try! recents.save(["/Users/me/c.md", "/Users/me/a.md"], to: recentsURL)
        expectTrue(StoreFixture.envelope(recentsURL)?.schema == 1 && recents.load(from: recentsURL).value == ["/Users/me/c.md", "/Users/me/a.md"],
              "AR-36: the recent-files list is written in the envelope and reloads")
    }

    /// A file is written with the mode it already had; a new file is not made private unless the caller asks.
    func checkStoreFileModes(_ optionalStore: SchemaVersionedStore<AllOptional>, in tempDir: URL) {
        let modeURL = tempDir.appendingPathComponent("mode.json")
        try! optionalStore.save(AllOptional(a: "1", b: nil), to: modeURL)
        expectTrue(((try? FileManager.default.attributesOfItem(atPath: modeURL.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0) == 0o644, "AR-39: a new store file gets the ordinary mode")
        try! FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: modeURL.path)
        try! optionalStore.save(AllOptional(a: "2", b: nil), to: modeURL)
        expectTrue(((try? FileManager.default.attributesOfItem(atPath: modeURL.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0) == 0o640, "AR-39: a save keeps the mode the file already had")
    }

    /// 3. AR-41: Info.plist App Transport Security configuration parsed structurally
    func checkTransportSecurity() {
        if let plistData = try? Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("MarkView/Info.plist")),
           let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] {
            let principal = plist["NSPrincipalClass"] as? String
            let ats = plist["NSAppTransportSecurity"] as? [String: Any]
            let arbitrary = ats?["NSAllowsArbitraryLoads"] as? Bool
            let webContent = ats?["NSAllowsArbitraryLoadsInWebContent"] as? Bool
            let localNet = ats?["NSAllowsLocalNetworking"] as? Bool
            expectTrue(principal == "NSApplication" && arbitrary == false && webContent == true && localNet == true,
                  "AR-41: Info.plist PropertyList enforces NSAllowsArbitraryLoads=false while allowing web content and local networking")
        } else {
            expectTrue(false, "AR-41: MarkView/Info.plist parses cleanly as a PropertyList dictionary")
        }
    }
}
