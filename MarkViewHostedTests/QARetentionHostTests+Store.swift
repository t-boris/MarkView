import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension QARetentionChecks {
    func storeChecks() throws {
        let root = tempProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let sizes = try (1...4).map { try makeRun(root, $0, files: .init(video: 1000 * $0)) }
        let sentinel = root.appendingPathComponent("docs/keep.txt")
        try FileManager.default.createDirectory(at: sentinel.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "keep".write(to: sentinel, atomically: true, encoding: .utf8)
        let ignore = QAStore.localFolder(root).appendingPathComponent(".gitignore")

        check("size: a run's size is the bytes in its files", QAStore.sizeOfRuns(root, runIDs: [runName(1)]) == sizes[0])
        check("size: the size of several runs is the sum", QAStore.sizeOfRuns(root, runIDs: names([1, 2, 3])) == sizes[0] + sizes[1] + sizes[2])
        check("size: a run that is not there counts for nothing", QAStore.sizeOfRuns(root, runIDs: [runName(30)]) == 0)
        check("size: an id that is not a run id counts for nothing", QAStore.sizeOfRuns(root, runIDs: ["..", "", "../docs", "a/b"]) == 0)

        var removed = false
        do { removed = try QAStore.deleteRun(root, runID: runName(2)) } catch { removed = false }
        check("delete: a run's folder is removed from the disk", removed && !exists(QAStore.runFolder(root, runID: runName(2))))
        check("delete: the other runs are left as they were",
              runFolders(root) == names([1, 3, 4]).sorted() && QAStore.loadRuns(root).map(\.id).sorted() == names([1, 3, 4]).sorted()
                  && QAStore.sizeOfRuns(root, runIDs: [runName(3)]) == sizes[2])
        check("delete: the files around the runs are left alone", exists(sentinel) && exists(ignore) && exists(QAStore.runsFolder(root)))

        var again = true
        var againFailed = false
        do { again = try QAStore.deleteRun(root, runID: runName(2)) } catch { againFailed = true }
        check("delete: a run that is gone is not an error", again == false && !againFailed)
        let many = QAStore.deleteRuns(root, runIDs: [runName(2), runName(77), runName(1)])
        check("delete: missing runs are not counted, the others go", many == QARunDeletion(deleted: 1, failed: 0, firstFailure: nil) && runFolders(root) == names([3, 4]).sorted())
        check("delete: nothing to delete is nothing done", QAStore.deleteRuns(root, runIDs: []) == QARunDeletion())
        try checkRefusedIDs(root, sentinel: sentinel)
        try checkRunFolderLink(root)
        try checkLinksAreRemovedAsLinks(root, sentinel: sentinel)
        try checkLinkedRunsFolder()
    }

    func checkRefusedIDs(_ root: URL, sentinel: URL) throws {
        // Ids that are not run ids are refused before any path is made from them.
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try "precious".write(to: outside.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
        let hostile = ["", "..", ".", "../outside", "../../docs", "a/b", "/etc", "/tmp", "x/../y", "..\\outside", "~", "Run-A", "a b", "a\u{0}b", "a/", "outside/.."]
        for id in hostile {
            var error: Error?
            do { try QAStore.deleteRun(root, runID: id) } catch let caught { error = caught }
            check("delete: \"\(id.replacingOccurrences(of: "\u{0}", with: "\\0"))\" is refused", (error as? QAStoreError) == .badID(id))
        }
        let refused = QAStore.deleteRuns(root, runIDs: hostile)
        check("delete: refused ids are counted as failures and nothing else goes", refused.deleted == 0 && refused.failed == hostile.count && refused.firstFailure != nil
                  && runFolders(root) == names([3, 4]).sorted() && exists(outside.appendingPathComponent("file.txt")) && exists(sentinel))
    }

    func checkRunFolderLink(_ root: URL) throws {
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        // A folder in the runs folder that is a link to somewhere else is not followed out.
        let escape = QAStore.runsFolder(root).appendingPathComponent("escape")
        try FileManager.default.createSymbolicLink(at: escape, withDestinationURL: outside)
        var leaving: Error?
        do { try QAStore.deleteRun(root, runID: "escape") } catch let caught { leaving = caught }
        check("delete: a run folder that leads out of the runs folder is refused", (leaving as? QAStoreError) == .outsideRuns("escape"))
        check("delete: ... and neither the link nor what it leads to is touched", exists(escape) && exists(outside.appendingPathComponent("file.txt")))
        check("size: ... and what it leads to is not counted", QAStore.sizeOfRuns(root, runIDs: ["escape"]) == 0)
        try FileManager.default.removeItem(at: escape)
    }

    func checkLinksAreRemovedAsLinks(_ root: URL, sentinel: URL) throws {
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        let escape = QAStore.runsFolder(root).appendingPathComponent("escape")
        // A link to nothing cannot be followed anywhere: it is removed as the link it is.
        try FileManager.default.createSymbolicLink(at: escape, withDestinationURL: root.appendingPathComponent("nowhere"))
        let danglingRemoved = (try? QAStore.deleteRun(root, runID: "escape")) ?? false
        check("delete: a link to nothing is removed as a link", danglingRemoved && !exists(escape) && exists(outside.appendingPathComponent("file.txt")) && exists(sentinel))

        // A link inside the runs folder is removed as a link: the run it points to stays.
        let alias = QAStore.runsFolder(root).appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: QAStore.runFolder(root, runID: runName(3)))
        let aliasRemoved = (try? QAStore.deleteRun(root, runID: "alias")) ?? false
        check("delete: a link to another run is removed and the run it points to stays", aliasRemoved && !exists(alias) && exists(QAStore.runURL(root, runID: runName(3))))

        // A link inside a run's folder is removed as a link: what it points to stays.
        let inner = QAStore.runFolder(root, runID: runName(4)).appendingPathComponent("link-out")
        try FileManager.default.createSymbolicLink(at: inner, withDestinationURL: outside)
        try QAStore.deleteRun(root, runID: runName(4))
        check("delete: a link inside a run is not followed", !exists(QAStore.runFolder(root, runID: runName(4))) && exists(outside.appendingPathComponent("file.txt")))
    }

    func checkLinkedRunsFolder() throws {
        // The runs folder itself may be a link (the runs on another disk): runs in it are deleted like any other.
        let moved = tempProject()
        defer { try? FileManager.default.removeItem(at: moved) }
        let elsewhere = tempProject()
        defer { try? FileManager.default.removeItem(at: elsewhere) }
        try FileManager.default.createDirectory(at: QAStore.localFolder(moved), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: QAStore.runsFolder(moved), withDestinationURL: elsewhere)
        try makeRun(moved, 5)
        let viaLink = QAStore.deleteRuns(moved, runIDs: [runName(5)])
        check("delete: a runs folder that is a link to another place still works", viaLink.deleted == 1 && runFolders(moved).isEmpty)
    }
}
