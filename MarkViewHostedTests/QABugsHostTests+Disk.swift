import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension QABugChecks {
    func checkDiskFiles() async {
        let work = tempFolder()
        defer { try? FileManager.default.removeItem(at: work) }
        let bugs = work.appendingPathComponent("docs/bugs", isDirectory: true)
        let tricky = finding("F 1 #x", .init(node: "n3"), .init(kind: .defect, severity: .high), "Save: \"Done\" [x] # broken", .init(isDefect: true))
        let list = drafts(findings: allFindings + [tricky])

        // Before the folder exists
        check("a bug folder that does not exist has no reports", (try? QABugIndex.filedBugs(in: bugs, keys: ["a"])) == [:])

        let filer = QABugFiler(sink: QABugDiskSink(folder: bugs))
        let first = await filer.file(list)
        check("candidates are written as numbered bug files", first.allSatisfy(isCreated) && first.first?.status == .created(id: "BUG-001") && first.last?.status == .created(id: "BUG-006"))
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: bugs.path)) ?? []).sorted()
        check("six files exist", names.count == 6 && names.allSatisfy { $0.hasPrefix("BUG-") && $0.hasSuffix(".md") })
        checkWrittenFrontMatter(list: list, bugs: bugs, names: names)
        checkKeysFoundInFiles(list: list, bugs: bugs)
        await checkRestartCreatesNothing(list: list, bugs: bugs)
        await checkLaterRun(list: list, bugs: bugs)
        await checkForeignAndDeletedFiles(list: list, bugs: bugs, names: names)
        await checkNothingIsOverwritten(bugs: bugs)
    }

    func checkWrittenFrontMatter(list: [QABugCandidate], bugs: URL, names: [String]) {
        let text = (try? String(contentsOf: bugs.appendingPathComponent(names[0]), encoding: .utf8)) ?? ""
        let (front, body) = FrontMatter.split(text)
        check("the file has the standard front matter and the QA fields",
              front.string("type") == "bug" && front.string("id") == "BUG-001" && front.string("status") == "open" && front.string("severity") == "high"
                  && front.string("qa_key") == list[0].key && front.string("qa_run") == "20261109-101500-ab12" && front.string("qa_outcome") == "failed"
                  && front.string("provenance").hasPrefix("Created by End-to-End QA"))
        check("the file keeps the title and the body", front.string("title") == list[0].title && body.contains("## Steps to reproduce") && body.hasPrefix("# \(list[0].title)"))
        let trickyFront = FrontMatter.split((try? String(contentsOf: bugs.appendingPathComponent(names[5]), encoding: .utf8)) ?? "").0
        check("a title with a colon, quotes, brackets and a hash survives the front matter", trickyFront.string("title") == "QA defect: Save: \"Done\" [x] # broken")
        check("a key from an id with white space and a hash survives the front matter", trickyFront.string("qa_key") == "20261109-101500-ab12:finding:F_1_#x")
    }

    func checkKeysFoundInFiles(list: [QABugCandidate], bugs: URL) {
        // Found again from the files
        let index = (try? QABugIndex.filedBugs(in: bugs, keys: Set(list.map(\.key)))) ?? [:]
        check("every key is found in the files, with the report's id", index.count == 6 && index[list[0].key] == "BUG-001" && index[list[5].key] == "BUG-006")
        check("a key no file names is not found", (try? QABugIndex.filedBugs(in: bugs, keys: ["nope"])) == [:])
    }

    func checkRestartCreatesNothing(list: [QABugCandidate], bugs: URL) async {
        // A new filer over the same folder, as after a restart
        let again = await QABugFiler(sink: QABugDiskSink(folder: bugs)).file(list)
        check("after a restart the same candidates create nothing", again.allSatisfy(isAlreadyFiled) && ((try? FileManager.default.contentsOfDirectory(atPath: bugs.path)) ?? []).count == 6)
    }

    func checkLaterRun(list: [QABugCandidate], bugs: URL) async {
        // Only what is not in a file yet is created
        let next = drafts(run(id: "20261110-090000-cd34", [failedMain]), findings: [])
        let mixedAgain = await QABugFiler(sink: QABugDiskSink(folder: bugs)).file(list + next)
        check("a later run's bug is created next to the earlier ones", mixedAgain.map(isCreated) == [false, false, false, false, false, false, true] && mixedAgain.last?.status == .created(id: "BUG-007"))
    }

    func checkForeignAndDeletedFiles(list: [QABugCandidate], bugs: URL, names: [String]) async {
        // Files that are not QA bugs
        try? "# Notes without front matter\n".write(to: bugs.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try? "---\ntype: bug\nid: BUG-050\ntitle: Hand written\n---\n\nbody\n".write(to: bugs.appendingPathComponent("BUG-050-hand-written.md"), atomically: true, encoding: .utf8)
        try? Data([0xFF, 0xFE, 0x00]).write(to: bugs.appendingPathComponent("BUG-051-broken.md"))
        check("other files in the folder do not disturb the look-up", ((try? QABugIndex.filedBugs(in: bugs, keys: Set(list.map(\.key)))) ?? [:]).count == 6)
        let deletedKey = list[2].key
        try? FileManager.default.removeItem(at: bugs.appendingPathComponent(names[2]))
        let afterDelete = await QABugFiler(sink: QABugDiskSink(folder: bugs)).file(list)
        check("a report that was deleted is filed again", afterDelete.filter(isCreated).count == 1 && afterDelete[2].key == deletedKey && isCreated(afterDelete[2]))
    }

    func checkNothingIsOverwritten(bugs: URL) async {
        // A report is never written over a file, and a folder that refuses it keeps the files as they were with no partial file added.
        func listing() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: bugs.path)) ?? []).sorted() }
        let existing = listing().first { $0.hasPrefix("BUG-001-") } ?? ""
        let existingBytes = try? Data(contentsOf: bugs.appendingPathComponent(existing))
        let slug = String(existing.dropFirst("BUG-001-".count).dropLast(".md".count))
        let intruder = BugReportDraft(title: "Another report", body: "different", status: "open", severity: "high", reporter: "Tester", provenance: "test")
        let beforeIntruder = listing()
        check("a report with a taken id and name is refused, and the file keeps its bytes",
              (try? BugReportWriter.write(intruder, id: "BUG-001", slug: slug, created: "2026-11-16", in: bugs)) == nil
                  && (try? Data(contentsOf: bugs.appendingPathComponent(existing))) == existingBytes && existingBytes != nil && listing() == beforeIntruder)
        let beforeRefusal = listing()
        let later = drafts(run(id: "20261116-090000-ff00", [failedMain]), findings: [])
        chmod(bugs.path, 0o555)
        let refused = await QABugFiler(sink: QABugDiskSink(folder: bugs)).file(later)
        chmod(bugs.path, 0o755)
        check("a folder that refuses the file fails the filing, with nothing added", refused.allSatisfy(isFailed) && listing() == beforeRefusal)
    }

    func checkTriage() async {
        let work = tempFolder()
        defer { try? FileManager.default.removeItem(at: work) }
        let bugs = work.appendingPathComponent("bugs", isDirectory: true)
        let list = drafts()
        let filer = QABugFiler(sink: QABugDiskSink(folder: bugs))
        _ = await filer.file(list)
        guard let defect = list.first(where: { if case .finding = $0.origin { return true } else { return false } }) else { check("triage: a defect was filed", false); return }
        let before = read(defect.key, in: bugs)
        await checkTriageConfirmed(defect: defect, before: before, bugs: bugs, filer: filer)
        await checkTriageUnmarking(defect: defect, before: before, bugs: bugs, filer: filer)
        await checkTriageForeignFlag(defect: defect, bugs: bugs, filer: filer)
        await checkTriageWithoutReport(filer: filer)
    }

    func checkTriageConfirmed(defect: QABugCandidate, before: (front: FrontMatter, body: String), bugs: URL, filer: QABugFiler) async {
        check("triage: the file of a report is found by its key", ((try? QABugIndex.file(forKey: defect.key, in: bugs)) ?? nil) != nil && ((try? QABugIndex.file(forKey: "nope", in: bugs)) ?? nil) == nil && ((try? QABugIndex.file(forKey: "", in: bugs)) ?? nil) == nil)
        check("triage: a report no one marked has no mark", before.front.string("qa_triage").isEmpty && before.front.string("ready_to_fix").isEmpty && !before.body.contains("## Workaround"))

        let confirmed = try? await filer.applyTriage(key: defect.key, QABugTriageChange.make(.confirmed, note: ""))
        var now = read(defect.key, in: bugs)
        check("triage: a confirmed bug is ready to fix and carries its mark", { if case .updated? = confirmed { return true } else { return false } }() && now.front.string("ready_to_fix") == "true" && now.front.string("qa_triage") == "confirmed")
        check("triage: the title, the key and the body of the report are untouched", now.front.string("title") == before.front.string("title") && now.front.string("qa_key") == defect.key && now.body == before.body)
    }

    func checkTriageUnmarking(defect: QABugCandidate, before: (front: FrontMatter, body: String), bugs: URL, filer: QABugFiler) async {
        _ = try? await filer.applyTriage(key: defect.key, QABugTriageChange.make(.workaround, note: "Use the keyboard shortcut"))
        var now = read(defect.key, in: bugs)
        check("triage: a workaround is written into the report and the ready flag this app set is taken back", now.front.string("qa_triage") == "workaround" && now.front.string("ready_to_fix").isEmpty && now.body.contains("## Workaround\n\nUse the keyboard shortcut"))

        _ = try? await filer.applyTriage(key: defect.key, QABugTriageChange.make(.notABug, note: ""))
        now = read(defect.key, in: bugs)
        check("triage: not a bug leaves the workaround out and says so in the mark", now.front.string("qa_triage") == "notABug" && !now.body.contains("## Workaround"))

        _ = try? await filer.applyTriage(key: defect.key, QABugTriageChange.make(nil, note: ""))
        now = read(defect.key, in: bugs)
        check("triage: taking the mark back leaves the report as it was filed", now.front.string("qa_triage").isEmpty && now.front.string("ready_to_fix").isEmpty && now.body == before.body)
    }

    func checkTriageForeignFlag(defect: QABugCandidate, bugs: URL, filer: QABugFiler) async {
        // A flag set by someone else is not this app's to take away
        if let file = try? QABugIndex.file(forKey: defect.key, in: bugs) {
            var (front, body) = FrontMatter.split((try? String(contentsOf: file, encoding: .utf8)) ?? "")
            front.set("ready_to_fix", "true")
            try? front.join(body: body).write(to: file, atomically: true, encoding: .utf8)
            _ = body
        }
        _ = try? await filer.applyTriage(key: defect.key, QABugTriageChange.make(.workaround, note: "Wait a minute"))
        check("triage: a ready flag someone else set stays when a workaround is marked", read(defect.key, in: bugs).front.string("ready_to_fix") == "true")
    }

    func checkTriageWithoutReport(filer: QABugFiler) async {
        let none = try? await filer.applyTriage(key: "no-such-key", QABugTriageChange.make(.confirmed, note: ""))
        check("triage: a finding with no report only carries the mark itself", none == .noReport)

        let fake = QABugFakeSink()
        let fakeFiler = QABugFiler(sink: fake)
        _ = try? await fakeFiler.applyTriage(key: "k", QABugTriageChange.make(.confirmed, note: ""))
        let passed = await fake.triaged
        check("triage: the filer passes the change to the sink as it is", passed.map(\.key) == ["k"] && passed.first?.change.readyToFix == true)
    }

    func checkBranchVideos() {
        let videos = [mainBranch: QABugVideo(path: ".dde/qa/runs/r/branch-1.mp4", startsAt: 0),
                      declinedBranch: QABugVideo(path: ".dde/qa/runs/r/branch-2.mp4", startsAt: 40)]
        let late = finding("f9", .init(node: "c1"), .init(kind: .defect, severity: .medium), "Decline message is cut off", .init(isDefect: true, time: 52.5))
        let list = QABugDrafts.drafts(run: mixed, scenario: shop(), findings: [confirmDefect, late], media: QABugMedia(videos: videos), now: now)
        let main = list.first { $0.title.contains("Add a product") || $0.origin == .check(branch: mainBranch, outcome: .failed) }
        let declined = list.first { $0.origin == .check(branch: declinedBranch, outcome: .blocked) }
        let slow = list.first { $0.origin == .check(branch: slowBranch, outcome: .interrupted) }
        let first = list.first { $0.origin == .finding(id: "f1") }
        let second = list.first { $0.origin == .finding(id: "f9") }
        checkVideosOfChecks(main: main, declined: declined, slow: slow)
        checkVideosOfDefects(first: first, second: second, videos: videos)
    }

    func checkVideosOfChecks(main: QABugCandidate?, declined: QABugCandidate?, slow: QABugCandidate?) {
        check("videos: a failed check names the recording of its own branch", main?.body.contains("branch-1.mp4") == true && main?.body.contains("branch-2.mp4") == false)
        check("videos: a blocked check names the recording of its own branch", declined?.body.contains("branch-2.mp4") == true && declined?.body.contains("branch-1.mp4") == false)
        check("videos: a branch with no recording names none", slow?.body.contains("mp4") == false && slow?.body.contains("Video") == false)
    }

    func checkVideosOfDefects(first: QABugCandidate?, second: QABugCandidate?, videos: [String: QABugVideo]) {
        check("videos: a defect names the recording of the branch that covers its step, at the time in that recording",
              first?.body.contains("branch-1.mp4") == true && first?.body.contains("- At 12.5 s of the video") == true)
        check("videos: a time after the recording began is counted from its start (52.5 s into the run, 40 s in: 12.5 s)",
              second?.body.contains("branch-2.mp4") == true && second?.body.contains("- At 12.5 s of the video") == true)
        let early = finding("f8", .init(node: "c1"), .init(kind: .defect, severity: .low), "Early", .init(isDefect: true, time: 10))
        check("videos: a time before the recording began is not negative",
              QABugDrafts.drafts(run: mixed, scenario: shop(), findings: [early], media: QABugMedia(videos: videos), now: now).first { $0.origin == .finding(id: "f8") }?.body.contains("- At 0.0 s of the video") == true)
    }

    func read(_ key: String, in bugs: URL) -> (front: FrontMatter, body: String) {
        guard let file = try? QABugIndex.file(forKey: key, in: bugs), let text = try? String(contentsOf: file, encoding: .utf8) else { return (FrontMatter.split("").0, "") }
        return FrontMatter.split(text)
    }
}
