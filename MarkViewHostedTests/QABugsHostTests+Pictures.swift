import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension QABugChecks {
    func checkPictures() async {
        let work = tempFolder()
        defer { try? FileManager.default.removeItem(at: work) }
        let runDir = work.appendingPathComponent("run", isDirectory: true)
        let bugs = work.appendingPathComponent("bugs", isDirectory: true)
        let frames = runDir.appendingPathComponent("frames", isDirectory: true)
        try? FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])
        try? png.write(to: frames.appendingPathComponent("0003.png"))
        try? png.write(to: frames.appendingPathComponent("0002.png"))
        try? Data("not a picture".utf8).write(to: frames.appendingPathComponent("notes.txt"))
        try? Data(count: QABugFiler.maxPictureBytes + 1).write(to: frames.appendingPathComponent("huge.png"))
        try? FileManager.default.createSymbolicLink(at: frames.appendingPathComponent("link.png"), withDestinationURL: frames.appendingPathComponent("0003.png"))

        let sink = QABugFakeSink(folder: bugs)
        let filer = QABugFiler(sink: sink)
        let candidate = pictured(["0003.png", "0002.png"], in: frames)
        let outcome = await filer.file([candidate])
        let assets = bugs.appendingPathComponent("assets", isDirectory: true)
        await checkCopiedPictures(outcome: outcome, png: png, assets: assets, sink: sink, candidate: candidate)
        await checkUncopiablePictures(bugs: bugs, frames: frames)
        await checkFailedWriteRemovesCopies(bugs: bugs, assets: assets, frames: frames)
        await checkFiledCandidateCopiesNothing(filer: filer, candidate: candidate, assets: assets)
        await checkPicturesWithoutFolder(frames: frames)
        checkPictureNames()
        await checkRunFrames(runDir: runDir, bugs: bugs)
    }

    func checkCopiedPictures(outcome: [QAFilingResult], png: Data, assets: URL, sink: QABugFakeSink, candidate: QABugCandidate) async {
        let copied = ((try? FileManager.default.contentsOfDirectory(atPath: assets.path)) ?? []).sorted()
        let hash = QABugFiler.stableHash(candidate.key)
        check("the pictures are copied into the assets folder beside the reports under names made from the key",
              copied == ["qa-\(hash)-1-0003.png", "qa-\(hash)-2-0002.png"])
        check("a copy has the content of the picture", (try? Data(contentsOf: assets.appendingPathComponent(copied[0]))) == png)
        let body = await sink.created.first?.body ?? ""
        check("the body links the copies relative to the bug folder", body.contains("![Screen 0003.png (1)](assets/qa-\(hash)-1-0003.png)") && body.contains("## Pictures"))
        check("the body is the candidate's body then the pictures", body.hasPrefix(candidate.body + "\n\n## Pictures\n\n"))
        check("the report is filed without notes", isCreated(outcome[0]) && outcome[0].notes.isEmpty)
    }

    func checkUncopiablePictures(bugs: URL, frames: URL) async {
        // Left out, with a note, and the bug is still filed
        let odd = pictured(["gone.png", "notes.txt", "huge.png", "link.png", "0002.png"], key: "r:odd", in: frames)
        let oddSink = QABugFakeSink(folder: bugs)
        let oddResult = await QABugFiler(sink: oddSink).file([odd])
        check("the bug is filed when its pictures cannot be copied", isCreated(oddResult[0]))
        check("each picture that cannot be copied is named with its reason",
              oddResult[0].notes.count == 4 && oddResult[0].notes[0].contains("does not exist") && oddResult[0].notes[1].contains("not a PNG")
                  && oddResult[0].notes[2].contains("larger than") && oddResult[0].notes[3].contains("not an ordinary file"))
        let oddBody = await oddSink.created.first?.body ?? ""
        check("the notes are in the body and the good picture is linked", oddBody.contains("- Picture \"Screen gone.png (1)\" was not copied") && oddBody.contains("(assets/qa-\(QABugFiler.stableHash("r:odd"))-5-0002.png)"))
    }

    func checkFailedWriteRemovesCopies(bugs: URL, assets: URL, frames: URL) async {
        // A failed write takes the copies away
        let failing = QABugFakeSink(folder: bugs)
        await failing.setFailing(["r:fails"])
        let failed = await QABugFiler(sink: failing).file([pictured(["0003.png"], key: "r:fails", in: frames)])
        let failedName = "qa-\(QABugFiler.stableHash("r:fails"))-1-0003.png"
        check("when the report cannot be written its copied pictures are removed",
              isFailed(failed[0]) && !FileManager.default.fileExists(atPath: assets.appendingPathComponent(failedName).path))
    }

    func checkFiledCandidateCopiesNothing(filer: QABugFiler, candidate: QABugCandidate, assets: URL) async {
        // Already filed: nothing is copied
        let before = ((try? FileManager.default.contentsOfDirectory(atPath: assets.path)) ?? []).count
        _ = await filer.file([candidate])
        check("a candidate that is filed already copies nothing", ((try? FileManager.default.contentsOfDirectory(atPath: assets.path)) ?? []).count == before)
    }

    func checkPicturesWithoutFolder(frames: URL) async {
        // No project folder
        let none = QABugFakeSink(folder: nil)
        let noFolder = await QABugFiler(sink: none).file([pictured(["0003.png"], key: "r:nofolder", in: frames)])
        check("without a bug folder the report is still filed and the pictures are named as not copied",
              isCreated(noFolder[0]) && noFolder[0].notes.first?.contains("no project folder") == true)
    }

    func checkPictureNames() {
        // Names
        check("the hash of a key is stable and 16 digits", QABugFiler.stableHash("a") == QABugFiler.stableHash("a") && QABugFiler.stableHash("a").count == 16
              && QABugFiler.stableHash("a") != QABugFiler.stableHash("b"))
        check("no pictures and no notes make no section", QABugFiler.picturesSection(links: [], notes: []).isEmpty)
    }

    func checkRunFrames(runDir: URL, bugs: URL) async {
        // Same pictures from a real run folder through the mapping
        let mapped = QABugDrafts.drafts(run: mixed, scenario: shop(), findings: allFindings, media: QABugMedia(runFolder: runDir), now: now)
        let mappedSink = QABugFakeSink(folder: bugs)
        let mappedResult = await QABugFiler(sink: mappedSink).file(mapped)
        check("the frames of a run are copied beside the bugs that name them", mappedResult.allSatisfy(isCreated) && mappedResult.allSatisfy { $0.notes.isEmpty })
        let mappedFirst = await mappedSink.created.first?.body ?? ""
        check("the check bug links both frames of its findings", mappedFirst.components(separatedBy: "![").count == 3)
    }

    func pictured(_ names: [String], key: String = "r:main", in frames: URL) -> QABugCandidate {
        QABugCandidate(key: key, origin: .check(branch: "main", outcome: .failed), runID: "r", title: "QA failed: Main line — x", severity: "high", body: "# T\n\n## Summary\n\nText",
                       pictures: names.map { QABugPicture(label: "Screen \($0) [1]", file: frames.appendingPathComponent($0)) })
    }
}
