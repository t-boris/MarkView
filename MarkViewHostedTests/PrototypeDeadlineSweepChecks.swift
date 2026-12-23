import Foundation
import XCTest
@testable import MarkView

extension PrototypeDeadlineChecks {
    /// The five-file site the sweep cases run on, and the progress lines its runs report.
    private struct SweepSite {
        let root: URL
        let folder: URL
        let stages = Phases()
        var site: URL { PrototypeFiles.site(of: folder) }
        let original = ["index.html": "<h1>Fixture title</h1>\n<!--SCREENS-->\n", "app.js": "window.App = {};",
                        "data.js": "window.DB = {};", "styles.css": "body { color: black; }",
                        "screens/home.js": "App.register({id: 'home'});"]

        init(root: URL) {
            self.root = root
            folder = PrototypeFiles.folder(root: root, slug: "fixture")
        }

        func reset() throws {
            let fm = FileManager.default
            try? fm.removeItem(at: root)
            for (path, text) in original {
                let url = site.appendingPathComponent(path)
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try text.write(to: url, atomically: true, encoding: .utf8)
            }
            // The copied originals are never read, revised or listed.
            let kept = site.appendingPathComponent("original/theme.css")
            try fm.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "a { color: red; }".write(to: kept, atomically: true, encoding: .utf8)
        }

        func files() -> [String: String] { Dictionary(uniqueKeysWithValues: PrototypeFiles.read(site: site).map { ($0.path, $0.content) }) }

        var events: PrototypeAI.Stage {
            let stages = stages
            return { event in if case .log(let text) = event { stages.add(text) } else if case .step(let text) = event { stages.add(text) } }
        }

        func revise(sweep: Bool = true, concurrency: Int = 2) async throws -> PrototypeAI.Outcome {
            try await PrototypeAI.revise(.init(folder: folder, instruction: "Convert all preview to English", sweep: sweep,
                                               concurrency: concurrency), in: prototypeRunContext(root, stage: events))
        }
    }

    /// What the preview of the sweep site reported.
    private static let previewProblems = ["Screen \"Home\" (#/, screens/home.js) renders nothing: the page has no content besides the shell.",
                                          "TypeError: Attempted to assign to readonly property. (app.js:93)",
                                          "ReferenceError: nope is not defined (data.js:5)",
                                          "Unexpected token (styles.css:2)",
                                          "ResizeObserver loop completed with undelivered notifications."]

    /// A request for many files (BUG-051): the first run lists them, each file is revised by a run of its own, and one
    /// write at the end applies them all. Partial failure, retry, an explanation without a change, silence, a prototype
    /// fix round and cancellation are each checked on a five-file site.
    static func sweepMode() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("mv-prototype-sweep-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let fixture = SweepSite(root: root)

        try await assertListedFiles(fixture)
        try await assertFixRoundDoesNotFanOut(fixture)
        try await assertAllFailingSweep(fixture)
        try await assertExplanationIsAReply(fixture)
        try await assertSilenceIsAnError(fixture)
        try await assertCancelledSweep(fixture)
        try await assertNamedFilesFixRound(fixture)
        try await assertDeclinedFixRound(fixture)

        await PrototypeAssistantFixture.audit.set(variant: "")
        print("Prototype sweep: a request for many files is revised file by file (retry, partial failure, no change, cancel), written once; an explanation is a reply, silence an error; a fix round that names its files starts one run per file, and a decline there fans out too; a run that cannot fan out is told so.")
    }

    // 1. Five listed files: three revised (one after a retry), one needs nothing, one fails; the rest of the site is as it was.
    private static func assertListedFiles(_ fixture: SweepSite) async throws {
        await PrototypeAssistantFixture.audit.reset(); await PrototypeAssistantFixture.audit.set(variant: "sweep")
        try fixture.reset()
        let outcome = try await fixture.revise()
        XCTAssertTrue(outcome.written == ["data.js", "index.html", "styles.css"], "written: \(outcome.written)")
        XCTAssertTrue(outcome.summary.hasPrefix("Listed the files.\n\nRevised 3 of 5 files; 1 needed no change; could not revise screens/home.js"),
                     "summary: \(outcome.summary)")
        try assertRevisedFiles(fixture)
        await assertListedRuns()
        try await assertProgressLines(fixture)
    }

    private static func assertRevisedFiles(_ fixture: SweepSite) throws {
        let (site, original, after) = (fixture.site, fixture.original, fixture.files())
        XCTAssertTrue(after["index.html"]?.contains("Titre du fixture") == true && after["index.html"]?.contains("WRONG") == false,
                     "a run owns its file: \(after["index.html"] ?? "")")
        XCTAssertTrue(after["styles.css"] == "body { color: navy; }" && after["data.js"] == "window.DB = { ok: 1 };")
        XCTAssertTrue(after["app.js"] == original["app.js"] && after["screens/home.js"] == original["screens/home.js"],
                     "a delete or a failed run left a file changed")
        let theme = try String(contentsOf: site.appendingPathComponent("original/theme.css"), encoding: .utf8)
        XCTAssertTrue(theme == "a { color: red; }")
    }

    private static func assertListedRuns() async {
        let labels = await PrototypeAssistantFixture.audit.labels
        XCTAssertTrue(labels == ["prototype:revise", "prototype:revise:index.html", "prototype:revise:app.js", "prototype:revise:data.js",
                                "prototype:revise:styles.css", "prototype:revise:screens/home.js"],
                     "one run per listed file, the ghost, the repeat and the outside path dropped: \(labels.sorted())")
        let firstPrompt = await PrototypeAssistantFixture.audit.prompts["prototype:revise"] ?? ""
        XCTAssertTrue(!firstPrompt.contains("answered in this one run"), "a request that can fan out may decline into `remaining`")
        let filePrompt = await PrototypeAssistantFixture.audit.prompts["prototype:revise:index.html"] ?? ""
        XCTAssertTrue(filePrompt.contains("revises one file of it, `index.html`") && filePrompt.contains("=== index.html ===\n<h1>Fixture title</h1>")
                     && filePrompt.hasSuffix("Reviewer's request:\nConvert all preview to English"), "the file run is given its file whole")
        let efforts = await PrototypeAssistantFixture.audit.efforts
        XCTAssertTrue(efforts["prototype:revise:index.html"] == "low", "file runs are low effort")
    }

    private static func assertProgressLines(_ fixture: SweepSite) async throws {
        let stages = fixture.stages
        let failure = CLICompletion.Failure.invalidOutput(try XCTUnwrap(CLITool(rawValue: "claude")), "fixture: home cannot be revised")
        XCTAssertTrue(stages.all.contains("Could not revise screens/home.js: " + failure.localizedDescription)
                     && stages.all.contains("No change needed in app.js") && stages.all.contains("Revised data.js"), "progress lines: \(stages.all)")
    }

    // 2. A fix round never fans out: the same listing is only an explanation, nothing is written.
    private static func assertFixRoundDoesNotFanOut(_ fixture: SweepSite) async throws {
        let original = fixture.original
        await PrototypeAssistantFixture.audit.reset(); try fixture.reset()
        let fix = try await fixture.revise(sweep: false)
        XCTAssertTrue(fix.written.isEmpty && fix.summary == "Listed the files.\n\nNo files were changed." && fixture.files() == original, "fix round: \(fix.summary)")
        let fixLabels = await PrototypeAssistantFixture.audit.labels
        XCTAssertTrue(fixLabels == ["prototype:revise"], "a fix round starts no per-file run")
        let aloneRun = await PrototypeAssistantFixture.audit.prompts["prototype:revise"] ?? ""
        XCTAssertTrue(aloneRun.contains("answered in this one run") && aloneRun.contains("leave `remaining` empty"),
                     "a run that cannot fan out is not asked to decline into `remaining` (BUG-062)")
    }

    // 3. Every file run fails: the request fails and the site is as it was.
    private static func assertAllFailingSweep(_ fixture: SweepSite) async throws {
        let original = fixture.original
        await PrototypeAssistantFixture.audit.reset(); await PrototypeAssistantFixture.audit.set(variant: "sweep-all-fail"); try fixture.reset()
        do {
            _ = try await fixture.revise()
            XCTFail("a sweep in which no file could be revised must fail")
        } catch let error as PrototypeFiles.Failure {
            XCTAssertTrue(error.localizedDescription.contains("index.html") && error.localizedDescription.contains("failed"), "\(error.localizedDescription)")
        }
        XCTAssertTrue(fixture.files()["index.html"] == original["index.html"] && fixture.files()["styles.css"] == original["styles.css"])
    }

    // 4. An answer without a change that explains itself is a reply, not an error.
    private static func assertExplanationIsAReply(_ fixture: SweepSite) async throws {
        await PrototypeAssistantFixture.audit.reset(); await PrototypeAssistantFixture.audit.set(variant: "explain"); try fixture.reset()
        let explained = try await fixture.revise()
        XCTAssertTrue(explained.written.isEmpty && explained.summary == "The prototype is already in English.\n\nNo files were changed.",
                     "\(explained.summary)")
        let explainLabels = await PrototypeAssistantFixture.audit.labels
        XCTAssertTrue(explainLabels == ["prototype:revise"])
    }

    // 5. Silence is an error, and the second attempt says why it is asked again.
    private static func assertSilenceIsAnError(_ fixture: SweepSite) async throws {
        await PrototypeAssistantFixture.audit.reset(); await PrototypeAssistantFixture.audit.set(variant: "silent"); try fixture.reset()
        do {
            _ = try await fixture.revise()
            XCTFail("an answer with no change and no summary must fail")
        } catch let error as PrototypeFiles.Failure {
            XCTAssertTrue(error.localizedDescription.contains("no change and no explanation"), "\(error.localizedDescription)")
        }
        let again = await PrototypeAssistantFixture.audit.prompts["prototype:revise"] ?? ""
        XCTAssertTrue(again.contains("Your previous answer was empty:") && !again.contains("could not be applied"), "retry text for an empty answer")
    }

    // 6. Cancelling in the middle of a sweep writes nothing.
    private static func assertCancelledSweep(_ fixture: SweepSite) async throws {
        await PrototypeAssistantFixture.audit.reset(); await PrototypeAssistantFixture.audit.set(variant: "sweep-slow"); try fixture.reset()
        let task = Task { try await fixture.revise() }
        try await Task.sleep(nanoseconds: 700_000_000)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("a cancelled sweep must not finish")
        } catch is CancellationError {}
        XCTAssertTrue(fixture.files() == fixture.original, "a cancelled sweep changed the site")
    }

    // 7. The fix round names the files its problems come from (BUG-062): no first run decides that again, each file gets a run
    // of its own with the whole list and a higher effort, and what one run cannot do does not stop the others.
    private static func assertNamedFilesFixRound(_ fixture: SweepSite) async throws {
        await PrototypeAssistantFixture.audit.reset(); await PrototypeAssistantFixture.audit.set(variant: "sweep"); try fixture.reset()
        let named = PrototypeAudit.fixFiles(problems: previewProblems, existing: Set(fixture.files().keys))
        XCTAssertTrue(named == ["screens/home.js", "app.js", "data.js", "styles.css"] && named.count > PrototypeAudit.directFixLimit,
                     "the problems name four files: \(named)")
        let split = try await PrototypeAI.revise(.init(folder: fixture.folder, instruction: "Fix the errors reported by the preview. Change nothing else.",
                                                       runtimeErrors: previewProblems, sweep: true, concurrency: 2,
                                                       sweepFiles: named, sweepEffort: "medium"), in: prototypeRunContext(fixture.root, stage: fixture.events))
        let splitLabels = await PrototypeAssistantFixture.audit.labels
        XCTAssertTrue(splitLabels == Set(named.map { "prototype:revise:" + $0 }), "one run per named file and no first run: \(splitLabels.sorted())")
        XCTAssertTrue(split.written == ["data.js", "styles.css"], "written: \(split.written)")
        XCTAssertTrue(split.summary.hasPrefix("Revised 2 of 4 files; 1 needed no change; could not revise screens/home.js"), "summary: \(split.summary)")
        await assertFixRunPrompts()
        let original = fixture.original
        let after7 = fixture.files()
        XCTAssertTrue(after7["styles.css"] == "body { color: navy; }" && after7["screens/home.js"] == original["screens/home.js"] && after7["app.js"] == original["app.js"])
    }

    private static func assertFixRunPrompts() async {
        let dataPrompt = await PrototypeAssistantFixture.audit.prompts["prototype:revise:data.js"] ?? ""
        XCTAssertTrue(dataPrompt.contains("What the preview reported (fix what concerns this file; the other runs handle the other files):")
                     && dataPrompt.contains("- TypeError: Attempted to assign to readonly property. (app.js:93)")
                     && dataPrompt.contains("- ReferenceError: nope is not defined (data.js:5)"), "every run sees the whole list")
        let splitEfforts = await PrototypeAssistantFixture.audit.efforts
        XCTAssertTrue(splitEfforts["prototype:revise:data.js"] == "medium", "a fix run is medium effort: \(String(describing: splitEfforts["prototype:revise:data.js"]))")
    }

    // The same request without a list of files still declines into `remaining` and fans out from there.
    private static func assertDeclinedFixRound(_ fixture: SweepSite) async throws {
        await PrototypeAssistantFixture.audit.reset(); try fixture.reset()
        let declined = try await PrototypeAI.revise(.init(folder: fixture.folder, instruction: "Fix the errors reported by the preview. Change nothing else.",
                                                          runtimeErrors: previewProblems, sweep: true, concurrency: 2,
                                                          sweepEffort: "medium"), in: prototypeRunContext(fixture.root, stage: fixture.events))
        let declinedLabels = await PrototypeAssistantFixture.audit.labels
        XCTAssertTrue(declinedLabels.contains("prototype:revise") && declinedLabels.contains("prototype:revise:index.html"), "a decline fans out: \(declinedLabels.sorted())")
        XCTAssertTrue(declined.written.contains("styles.css"), "the fan-out of a fix round writes: \(declined.written)")
    }
}
