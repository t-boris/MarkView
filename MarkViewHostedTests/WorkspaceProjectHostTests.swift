import AppKit
import Foundation
import MarkViewCore
import XCTest
@testable import MarkView


extension EditorHostTests {
    func testProjectOperationPrimaryOrder() {
        func operation(_ id: String, _ kind: String, _ label: String? = nil) -> ProjectOperation {
            let json = """
            {"id":"\(id)","label":"\(label ?? id)","kind":"\(kind)","nodes":[],"command":"echo \(id)","cwd":".",
             "origin":"discovered","provenance":[],"prerequisites":[],"remoteTrigger":false}
            """
            return try! JSONDecoder().decode(ProjectOperation.self, from: Data(json.utf8))
        }

        let many = [operation("docs", "other"), operation("clean", "clean"), operation("build-web", "build"),
                    operation("build-app", "build"), operation("install", "install"), operation("restart", "restart"),
                    operation("deploy-prod", "deploy"), operation("deploy-stage", "deploy"), operation("migrate", "other")]
        let ids = { (list: [ProjectOperation]) in list.map(\.id) }

        expectEqual("five at most, by kind then label",
              ids(ProjectOperation.primary(many, running: [], lastStarted: [:])),
              ["deploy-prod", "deploy-stage", "build-app", "build-web", "install"])
        expectEqual("running comes first",
              ids(ProjectOperation.primary(many, running: ["migrate"], lastStarted: [:])).prefix(1).map { $0 }, ["migrate"])
        let now = Date()
        expectEqual("recently started before unused",
              ids(ProjectOperation.primary(many, running: [], lastStarted: ["clean": now, "docs": now.addingTimeInterval(-60)])),
              ["clean", "docs", "deploy-prod", "deploy-stage", "build-app"])
        expectEqual("fewer than five: all of them", ids(ProjectOperation.primary(Array(many.prefix(2)), running: [], lastStarted: [:])),
              ["clean", "docs"])
        expectEqual("test and run precede install and clean",
              ids(ProjectOperation.primary([operation("clean", "clean"), operation("run", "run"),
                                            operation("test", "test"), operation("install", "install")], running: [], lastStarted: [:])),
              ["test", "run", "install", "clean"])
        expectEqual("unknown kind ranks last", ids(ProjectOperation.primary([operation("x", "weird"), operation("y", "other")],
                                                                      running: [], lastStarted: [:])), ["y", "x"])
    }

    @MainActor func testIntakeClipboardAttachments() throws {
        func expectTrue(_ name: String, _ condition: Bool, line: UInt = #line) {
            XCTAssertTrue(condition, name, line: line)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("intake-paste-tests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("ordinary text", forType: .string)
        expectTrue("plain text stays with the editor", try IntakeClipboard.attachments(from: board, folder: folder) == nil)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let blue = NSColor(deviceRed: 0.1, green: 0.4, blue: 0.9, alpha: 1)
        for x in 0..<32 { for y in 0..<32 { bitmap.setColor(blue, atX: x, y: y) } }
        let png = bitmap.representation(using: .png, properties: [:])!
        board.clearContents(); board.setData(png, forType: .png)
        let first = try IntakeClipboard.attachments(from: board, folder: folder)!
        let second = try IntakeClipboard.attachments(from: board, folder: folder)!
        expectTrue("PNG clipboard becomes a readable image attachment", first.count == 1 && NSImage(contentsOf: first[0]) != nil)
        expectTrue("repeated image paste never overwrites", first != second && FileManager.default.fileExists(atPath: first[0].path))
        board.clearContents(); board.setData(bitmap.tiffRepresentation!, forType: .tiff)
        let tiff = try IntakeClipboard.attachments(from: board, folder: folder)!
        expectTrue("TIFF screenshot paste converts to PNG", tiff[0].pathExtension == "png" && NSImage(contentsOf: tiff[0]) != nil)
        board.clearContents(); board.writeObjects([first[0] as NSURL])
        expectTrue("Finder file paste attaches the file", try IntakeClipboard.attachments(from: board, folder: folder) == first)
        board.clearContents(); board.setString("<p>text only</p>", forType: .html)
        expectTrue("HTML without an image remains text paste", try IntakeClipboard.attachments(from: board, folder: folder) == nil)
        do {
            board.clearContents(); board.setData(png, forType: .png)
            _ = try IntakeClipboard.attachments(from: board, folder: first[0])
            expectTrue("image write failure is reported", false)
        } catch { expectTrue("image write failure is reported", true) }
        // Also supply an image for native Preview → Copy → intake paste verification.
        if let output = ProcessInfo.processInfo.environment["MARKVIEW_INTAKE_IMAGE_OUTPUT"], !output.isEmpty {
            try png.write(to: URL(fileURLWithPath: output))
        }
    }

    @MainActor func testProjectColorSelectionAndMigration() {
        checkProjectPalette()

        // Project key: standardized path after resolving symbolic links.
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("pc-\(UUID().uuidString)", isDirectory: true)
        let real = base.appendingPathComponent("a/my-project", isDirectory: true)
        let other = base.appendingPathComponent("b/my-project", isDirectory: true)
        let link = base.appendingPathComponent("link", isDirectory: true)
        try! FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try! FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try! FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        defer { try? FileManager.default.removeItem(at: base) }
        let key = ProjectColor.projectKey(for: real)
        checkProjectKeys(key: key, real: real, link: link, other: other)
        checkAutomaticColors(key: key, other: other)
        checkChosenColors(key: key, other: other)
    }

    @MainActor func testAllFilesAndExplainRouting() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let folder = ScratchFolder(root: root)
        try checkEveryFileOpens(folder)
        checkSourceLanguages(folder)
        try checkFileTree(folder)
        try checkTextDecoding(folder)
        try checkBinaryAndLargeFiles(folder)
        checkExplanationPrompts(folder)
    }

    func testGitHubActivityWindowAndPrompts() {
        let clock = ChicagoClock()
        checkWeekdayWindows(clock)
        let custom = checkedOtherActivityWindows(clock)
        checkActivityPrompts(custom: custom)
    }
}

/// Fixed calendar and time format of the activity checks.
private struct ChicagoClock {
    let calendar: Calendar
    private let formatter = DateFormatter()

    init() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        self.calendar = calendar
    }

    func date(_ value: String) -> Date { formatter.date(from: value)! }
}

private extension EditorHostTests {
    func checkProjectPalette() {
        expectEqual("eight colors", String(ProjectColor.palette.count), "8")
        expectEqual("distinct ids", String(Set(ProjectColor.palette.map(\.id)).count), "8")
        expectEqual("distinct values", String(Set(ProjectColor.palette.map { "\($0.red) \($0.green) \($0.blue)" }).count), "8")
    }

    func checkProjectKeys(key: String, real: URL, link: URL, other: URL) {
        expectEqual("key is the path", key, real.path)
        expectEqual("symlink resolves to the same project", ProjectColor.projectKey(for: link), key)
        expectEqual("dot segments are standardized", ProjectColor.projectKey(for: real.appendingPathComponent("../my-project")), key)
        expectEqual("trailing slash is the same project", ProjectColor.projectKey(for: URL(fileURLWithPath: real.path + "/")), key)
        expectEqual("same name, other path is another project", String(ProjectColor.projectKey(for: other) == key), "false")
    }

    /// Automatic color (DEC-014): a fixed value per folder name, ignoring case, identical in every
    /// process (not Swift's seeded hash).
    func checkAutomaticColors(key: String, other: URL) {
        expectEqual("stable across calls", ProjectColor.automatic(forKey: key).id, ProjectColor.automatic(forKey: key).id)
        expectEqual("same name, other path, same color", ProjectColor.automatic(forKey: ProjectColor.projectKey(for: other)).id,
              ProjectColor.automatic(forKey: key).id)
        expectEqual("worktree clone of the same name", ProjectColor.automatic(forKey: "/private/tmp/broker-fabric").id,
              ProjectColor.automatic(forKey: "/Users/boris/github.com/broker-fabric").id)
        expectEqual("case is ignored", ProjectColor.automatic(forKey: "/a/MarkView").id, ProjectColor.automatic(forKey: "/b/markview").id)
        expectEqual("known name, known color", ProjectColor.automatic(forKey: "/Users/boris/github.com/MarkView").id,
              ProjectColor.palette[Int(fnv("markview") % 8)].id)
        // Pinned: changing the hash or the palette order would recolor every project without a choice.
        expectEqual("pinned color 1", ProjectColor.automatic(forKey: "/Users/boris/github.com/MarkView").id, "orange")
        expectEqual("pinned color 2", ProjectColor.automatic(forKey: "/Users/boris/github.com/broker-fabric").id, "yellow")
        let spread = Set((0..<200).map { ProjectColor.automatic(forKey: "/projects/p\($0)").id })
        expectEqual("uses the whole palette", String(spread.count), "8")
        func fnv(_ s: String) -> UInt64 {
            var h: UInt64 = 14695981039346656037
            for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
            return h
        }
    }

    /// Store: only chosen colors persist; one shared value for every window.
    @MainActor func checkChosenColors(key: String, other: URL) {
        let suite = "ProjectColorTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        MainActor.assumeIsolated {
            // Colors saved before DEC-014 (automatic and chosen alike) are dropped once.
            defaults.set([key: "teal"], forKey: Setting.projectColors.name)
            let migrated = ProjectColorStore(defaults: defaults)
            expectEqual("old saved colors are dropped", String(migrated.assignments.isEmpty), "true")
            expectEqual("migration runs once", String(Settings(defaults).value(Setting.projectColorsByName)), "true")

            let store = ProjectColorStore(defaults: defaults)
            expectEqual("reading does not persist", String(store.assignments.isEmpty), "true")
            expectEqual("no choice shows the automatic color", store.color(forKey: key).id, ProjectColor.automatic(forKey: key).id)
            let chosen = ProjectColor.palette.first { $0 != store.color(forKey: key) }!
            store.set(chosen, forKey: key)
            expectEqual("a choice is saved", store.assignments[key] ?? "", chosen.id)
            expectEqual("a choice stays with its folder", store.color(forKey: ProjectColor.projectKey(for: other)).id,
                  ProjectColor.automatic(forKey: key).id)
            let relaunched = ProjectColorStore(defaults: defaults)
            expectEqual("choice survives a relaunch", relaunched.color(forKey: key).id, chosen.id)
            relaunched.set(ProjectColor.automatic(forKey: key), forKey: key)
            expectEqual("choosing the automatic color clears the choice", String(relaunched.assignments[key] == nil), "true")
            defaults.set([key: "no-such-color"], forKey: Setting.projectColors.name)
            let damaged = ProjectColorStore(defaults: defaults)
            expectEqual("unknown stored id falls back to automatic", damaged.color(forKey: key).id, ProjectColor.automatic(forKey: key).id)
        }
    }

    func checkEveryFileOpens(_ folder: ScratchFolder) throws {
        for name in [".env", ".env.local", ".custom", "settings.mystery", "NO_EXTENSION", "notes.txt", ".gitignore"] {
            try folder.write(name, "SERVICE_PORT=8080\n")
            expectTrue(FileType.isOpenable(folder.file(name)), "\(name) can open")
            expectTrue(FileType.from(url: folder.file(name)) == .code, "\(name) uses text/code instead of Markdown")
        }
    }

    func checkSourceLanguages(_ folder: ScratchFolder) {
        expectTrue(FileType.codeLanguage(for: folder.file(".env.local")) == "properties", "environment variants have known highlighting")
        expectTrue(FileType.codeLanguage(for: folder.file(".custom")) == nil, "unknown dotfiles have no guessed highlighting")
        expectTrue(FileType.sourceLanguage(for: folder.file("settings.mystery")) == "", "unknown extensions stay plain text")
        expectTrue(FileType.sourceLanguage(for: folder.file("NO_EXTENSION")) == "", "unknown extensionless names stay plain text")
        expectTrue(FileType.sourceLanguage(for: folder.file("main.swift")) == "swift", "known source retains highlighting")
        for (name, language) in [("config.yaml", "yaml"), ("config.json", "json"), ("config.xml", "xml"), ("README.md", "markdown"), ("board.canvas", "json")] {
            expectTrue(FileType.sourceLanguage(for: folder.file(name)) == language, "\(name) has highlighted Explain source")
            expectTrue(FileType.from(url: folder.file(name)) != .code, "\(name) retains its dedicated viewer")
        }
    }

    @MainActor func checkFileTree(_ folder: ScratchFolder) throws {
        let fm = FileManager.default
        let root = folder.root
        try fm.createDirectory(at: folder.file(".private"), withIntermediateDirectories: true)
        try fm.createDirectory(at: folder.file(".git"), withIntermediateDirectories: true)
        try folder.write(".private/hidden.unknown", "hidden text")
        try fm.createSymbolicLink(at: folder.file("linked.unknown"), withDestinationURL: folder.file("notes.txt"))
        // FileNode belongs to the main actor (the tree the views observe); the checks run there, as the window's own code does.
        MainActor.assumeIsolated { checkTree(of: root) }
    }

    @MainActor func checkTree(of root: URL) {
        let node = FileNode.buildTree(from: root)
        let names = Set((node.children ?? []).map(\.name))
        expectTrue(names.contains(".env") && names.contains(".env.local") && names.contains("settings.mystery"), "tree includes hidden and unknown files")
        expectTrue(names.contains(".private") && names.contains(".git") && names.contains("linked.unknown"), "tree includes hidden folders and file symlinks")
        let hidden = node.children!.first { $0.name == ".private" }!
        hidden.loadChildren()
        expectTrue(hidden.children?.first?.name == "hidden.unknown", "hidden folders can be browsed")
    }

    func checkTextDecoding(_ folder: ScratchFolder) throws {
        expectTrue(try FileType.readText(at: folder.file("linked.unknown")) == "SERVICE_PORT=8080\n", "file symlinks decode their target")
        for encoding in [String.Encoding.utf8, .utf16, .utf32] {
            try "port: 8080\r\nname: café 🌱\n".data(using: encoding)!.write(to: folder.file("unicode"))
            expectTrue(try FileType.readText(at: folder.file("unicode")) == "port: 8080\r\nname: café 🌱\n", "Unicode \(encoding.rawValue) decoded without changing lines")
        }
        try Data([0xEF, 0xBB, 0xBF] + Array("plain".utf8)).write(to: folder.file("bom"))
        expectTrue(try FileType.readText(at: folder.file("bom")) == "plain", "UTF-8 BOM is removed")
    }

    func checkBinaryAndLargeFiles(_ folder: ScratchFolder) throws {
        let fm = FileManager.default
        try Data([0, 1, 2, 0xFF]).write(to: folder.file("binary.unknown"))
        expectTrue(FileType.isOpenable(folder.file("binary.unknown")), "binary files remain visible")
        do { _ = try FileType.readText(at: folder.file("binary.unknown")); expectTrue(false, "binary bytes rejected") }
        catch FileType.TextReadError.binary { print("ok   binary bytes rejected") }
        try Data().write(to: folder.file("empty"))
        expectTrue(try FileType.readText(at: folder.file("empty")) == "", "empty files open as text")
        let large = folder.file("large")
        fm.createFile(atPath: large.path, contents: nil)
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: 33 * 1024 * 1024)
        try handle.close()
        do { _ = try FileType.readText(at: large); expectTrue(false, "oversized generic text is bounded") }
        catch FileType.TextReadError.tooLarge { print("ok   oversized generic text is bounded") }
    }

    func checkExplanationPrompts(_ folder: ScratchFolder) {
        for name in ["config.yaml", "config.json", "config.xml", ".env.local", "settings.toml"] {
            let prompt = FileExplanationPrompt.instructions(path: name)
            expectTrue(prompt.contains("what it is responsible for") && prompt.contains("effect of changing") && prompt.contains("without repeating their values"), "\(name) explains configuration responsibilities without echoing secrets")
        }
        expectTrue(FileExplanationPrompt.instructions(path: "unusual.xyz").contains("actual contents"), "unknown text explanation follows contents")
        expectTrue(FileExplanationPrompt.instructions(path: "README.md").contains("documentation file"), "Markdown keeps document explanation")
        expectTrue(FileExplanationPrompt.instructions(path: "main.swift").contains("source code"), "source keeps code explanation")
        expectTrue(FileType.hasTextSource(folder.file("data.csv")) && FileType.hasTextSource(folder.file("app.log")), "text data has Explain source")
        expectTrue(!FileType.hasTextSource(folder.file("data.parquet")) && !FileType.hasTextSource(folder.file("book.xlsx")), "binary data is never sent as text")
    }

    func checkWeekdayWindows(_ clock: ChicagoClock) {
        let calendar = clock.calendar
        func date(_ value: String) -> Date { clock.date(value) }

        func weekdays(_ count: Int, end: String, start: String, _ message: String) {
            let window = GitHubActivityWindow.make(period: .weekdays, count: count, now: date(end), calendar: calendar)
            expectTrue(window?.start == date(start) && window?.end == date(end), message)
        }

        weekdays(2, end: "2026-10-26 09:00:00", start: "2026-10-22 09:00:00", "Monday morning reaches Thursday morning")
        weekdays(2, end: "2026-10-27 09:00:00", start: "2026-10-23 09:00:00", "Tuesday morning reaches Friday morning")
        weekdays(2, end: "2026-10-30 16:23:45", start: "2026-10-28 16:23:45", "ordinary weekdays preserve time to the second")
        weekdays(2, end: "2026-10-26 00:00:00", start: "2026-10-22 00:00:00", "midnight skips the entire weekend")
        weekdays(2, end: "2026-10-31 12:00:00", start: "2026-10-29 00:00:00", "Saturday consumes no weekday hours")
        weekdays(2, end: "2026-11-01 12:00:00", start: "2026-10-29 00:00:00", "Sunday consumes no weekday hours")
        weekdays(2, end: "2026-11-02 09:00:00", start: "2026-10-29 09:00:00", "fall DST weekend preserves local weekday bounds")
        weekdays(2, end: "2026-03-09 09:00:00", start: "2026-03-05 09:00:00", "spring DST weekend preserves local weekday bounds")
        weekdays(1, end: "2026-10-26 09:00:00", start: "2026-10-23 09:00:00", "one weekday is configurable")
        weekdays(5, end: "2026-10-26 09:00:00", start: "2026-10-19 09:00:00", "five weekdays span a calendar week")
        weekdays(2, end: "2026-12-28 09:00:00", start: "2026-12-24 09:00:00", "holidays count as weekdays")
    }

    /// Returns the custom window the prompt checks use.
    func checkedOtherActivityWindows(_ clock: ChicagoClock) -> GitHubActivityWindow {
        let calendar = clock.calendar
        func date(_ value: String) -> Date { clock.date(value) }

        let now = date("2026-10-26 09:00:00")
        let elapsed = GitHubActivityWindow.make(period: .hours, count: 48, now: now, calendar: calendar)!
        expectTrue(elapsed.start == date("2026-10-24 09:00:00"), "calendar hours do not skip weekends")
        let custom = GitHubActivityWindow.make(period: .custom,
                                               custom: .init(from: date("2026-10-01 12:00:00"), to: date("2026-10-25 18:30:00")), now: now)!
        expectTrue(custom.end == date("2026-10-25 18:30:00"), "custom historical end is preserved")
        expectTrue(GitHubActivityWindow.make(period: .custom, custom: .init(from: now, to: now), now: now) == nil,
              "empty custom range is rejected")
        expectTrue(GitHubActivityWindow.make(period: .custom, custom: .init(from: now, to: elapsed.start), now: now) == nil,
              "reversed custom range is rejected")
        expectTrue(GitHubActivityWindow.make(period: .custom,
                                        custom: .init(from: elapsed.start, to: now.addingTimeInterval(60)), now: now) == nil,
              "future end is rejected")
        for period in [GitHubActivityPeriod.weekdays, .hours] {
            expectTrue(GitHubActivityWindow.make(period: period, count: 0) == nil, "zero \(period) is rejected")
            expectTrue(GitHubActivityWindow.make(period: period, count: Int.max) == nil, "unbounded \(period) is rejected")
        }
        return custom
    }

    func checkActivityPrompts(custom: GitHubActivityWindow) {
        // Use a volatile defaults domain so checks never persist or alter app settings.
        let previousArguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(previousArguments, forName: UserDefaults.argumentDomain) }
        UserDefaults.standard.setVolatileDomain([Setting.outputLanguage.name: "Russian"], forName: UserDefaults.argumentDomain)
        let prompt = TerminalPrompt.all.first { $0.id == "github-activity" }!
        let rendered = prompt.text(file: nil, pullRequest: nil, activityWindow: custom)
        checkActivityPromptContent(rendered, prompt: prompt)
        UserDefaults.standard.setVolatileDomain([Setting.outputLanguage.name: ActionOutputLanguage.documentLanguage], forName: UserDefaults.argumentDomain)
        expectTrue(prompt.text(file: nil, pullRequest: nil, activityWindow: custom).contains("Write the final report in Russian."),
              "report defaults to Russian without changing repository language rules")
        UserDefaults.standard.setVolatileDomain([Setting.outputLanguage.name: "English"], forName: UserDefaults.argumentDomain)
        expectTrue(prompt.text(file: nil, pullRequest: nil, activityWindow: custom).contains("Write the final report in English."),
              "explicit output language overrides the report default")
        UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)

        let review = TerminalPrompt.all.first { $0.id == "review-pr" }!
        expectTrue(review.text(file: nil, pullRequest: "#123").contains("Review #123"), "existing PR substitution still works")
        expectTrue(TerminalPrompt.all.first { $0.id == "explain-file" }!.text(file: "src/demo.swift", pullRequest: nil)
                .contains("Explain src/demo.swift"), "existing file substitution still works")
    }

    func checkActivityPromptContent(_ rendered: String, prompt: TerminalPrompt) {
        expectTrue(prompt.input == .githubActivity, "button asks for its activity period")
        expectTrue(rendered.contains("2026-10-01T17:00:00.000Z") && rendered.contains("2026-10-25T23:30:00.000Z"),
              "prompt contains exact UTC bounds, including the custom end")
        expectTrue(!rendered.contains("{window}"), "no unresolved window placeholder")
        expectTrue(rendered.contains("updated AFTER the window") && rendered.contains("complete\npagination"),
              "historical scans retain candidates updated later and require pagination")
        expectTrue(rendered.contains("including weekend activity"), "weekend events remain inside the scan")
        expectTrue(rendered.contains("ALL existing local features and bugs"), "matching covers older local records")
        expectTrue(rendered.contains("not application implementation or GitHub\nmutations"), "scope is local reconciliation")
        expectTrue(rendered.contains("Write the final report in Russian."), "selected report language is used")
    }
}
