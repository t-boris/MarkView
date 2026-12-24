import TestSupport
import XCTest
@testable import MarkViewCore

/// Audit: AI readiness, REQ-003 and the pull-request part of REQ-002: what the project gives an assistant before it
/// reads code, and the readiness of the files of a change before and after it.
final class AuditReadinessProjectTests: XCTestCase {
    private let sources = ["App/Cart/Store.swift", "App/Sync/Engine.swift", "web/util.js", "api/orders.py", "tools/gen.py", "main.swift"]

    func testTheInstructionsFileIsCheckedForFoldersAndCommandsWithTheirLines() {
        let text = """
        # Storefront

        The app is in `App/`, the site in web/ and the service in `api`.

        ## Verify

        ```bash
        xcodebuild -project Store.xcodeproj \\
          -scheme Store build
        swift test --package-path Packages/Core
        ```
        """
        let checked = AuditInstructions.check([AuditInstructions.File(name: "CLAUDE.md", text: text)], looked: ["CLAUDE.md", "AGENTS.md"], sourcePaths: sources)
        XCTAssertEqual(checked.instructions, ["CLAUDE.md"])
        XCTAssertEqual(checked.folders, AuditProjectReadiness.Check(found: true, file: "CLAUDE.md", line: 3,
                                                                    detail: "names 3 of 4 top-level folders that hold source; not named: tools"))
        XCTAssertEqual(checked.build, AuditProjectReadiness.Check(found: true, file: "CLAUDE.md", line: 8,
                                                                  detail: "xcodebuild -project Store.xcodeproj -scheme Store build"),
                       "a command continued over two lines is one command, at its first line")
        XCTAssertEqual(checked.test, AuditProjectReadiness.Check(found: true, file: "CLAUDE.md", line: 10, detail: "swift test --package-path Packages/Core"))
        XCTAssertEqual(checked.build.place, "CLAUDE.md:8")
        XCTAssertTrue(AuditProjectReadiness.Item.allCases.allSatisfy(checked.isFound))
    }

    func testWhatIsMissingIsNotFoundAndProseIsNotACommand() {
        let text = "We build the app every night and test it by hand.\nThe MyApp/ folder is gone. Run `npm run build` first.\n"
        let checked = AuditInstructions.check([AuditInstructions.File(name: "AGENTS.md", text: text)], looked: ["CLAUDE.md", "AGENTS.md"], sourcePaths: sources)
        XCTAssertEqual(checked.folders, AuditProjectReadiness.Check(found: false, detail: "names 0 of 4 top-level folders that hold source; not named: App, api, tools, web"),
                       "MyApp/ does not name App/")
        XCTAssertEqual(checked.build, AuditProjectReadiness.Check(found: true, file: "AGENTS.md", line: 2, detail: "npm run build"))
        XCTAssertEqual(checked.test, AuditProjectReadiness.Check(found: false, detail: "an assistant has to guess how to check its work"),
                       "the word test in a sentence is not a command")
        XCTAssertFalse(checked.isFound(.test))

        let none = AuditInstructions.check([], looked: ["CLAUDE.md", "AGENTS.md"], sourcePaths: sources)
        XCTAssertEqual(none.instructions, [String]())
        XCTAssertEqual([none.folders, none.build, none.test], Array(repeating: AuditProjectReadiness.Check(found: false, detail: "there is no instructions file"), count: 3))
        XCTAssertFalse(none.isFound(.instructions))

        // A check is found in the first file that has it: CLAUDE.md points at AGENTS.md, which has the commands.
        let two = AuditInstructions.check([AuditInstructions.File(name: "CLAUDE.md", text: "See AGENTS.md.\n"),
                                           AuditInstructions.File(name: "AGENTS.md", text: "```\n./tools/tests/run.sh --all\nmake\n```\n")],
                                          looked: ["CLAUDE.md", "AGENTS.md"], sourcePaths: ["main.swift"])
        XCTAssertEqual(two.test.place, "AGENTS.md:2")
        XCTAssertEqual(two.build.place, "AGENTS.md:3")
        XCTAssertTrue(two.folders.found, "source in the root: there is no folder to name")
    }

    func testGeneratedFilesAreCountedByFolderUnlessAnIgnoreFileExcludesThem() {
        let tracked = ["App/Store.swift", "web/vendor/a.js", "web/vendor/deep/b.js", "App/Generated/Api.swift", "web/app.min.js", "site.bundle.js",
                       "docs/build/index.html", ".vscode/settings.json", ".dde/audit/last-run.json", "README.md"]
        XCTAssertEqual(AuditInstructions.generated(tracked: tracked, excluded: []),
                       [AuditProjectReadiness.Folder(folder: "web/vendor", count: 2), AuditProjectReadiness.Folder(folder: "", count: 1),
                        AuditProjectReadiness.Folder(folder: "App/Generated", count: 1), AuditProjectReadiness.Folder(folder: "docs/build", count: 1),
                        AuditProjectReadiness.Folder(folder: "web", count: 1)])
        XCTAssertEqual(AuditInstructions.generated(tracked: tracked, excluded: ["web/vendor/a.js", "web/vendor/deep/b.js", "site.bundle.js"]).map(\.folder),
                       ["App/Generated", "docs/build", "web"])
    }

    func testAProjectFolderIsReadAndNothingIsWritten() async throws {
        let root = try TemporaryDirectory.make(prefix: "audit-readiness")
        defer { try? FileManager.default.removeItem(at: root) }
        func git(_ arguments: String...) {
            let result = Subprocess.runBlocking(SubprocessSpec(
                executable: "git",
                arguments: ["-C", root.path, "-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"] + arguments))
            XCTAssertTrue(result.succeeded, result.stderr)
        }
        func write(_ text: String, _ path: String) throws {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        func listing() throws -> [String] { try FileManager.default.subpathsOfDirectory(atPath: root.path).filter { !$0.hasPrefix(".git/") }.sorted() }

        // Not a repository and no instructions file: reported, never created.
        try write("struct Store {}\n", "App/Store.swift")
        let before = try listing()
        let bare = await AuditSource.readProjectReadiness(root: root, assistantFiles: [".clinerules"], sourcePaths: ["App/Store.swift"])
        XCTAssertEqual(bare.looked, ["CLAUDE.md", "AGENTS.md", ".clinerules"])
        XCTAssertEqual(bare.instructions, [String]())
        XCTAssertNil(bare.generated, "generated files are not checked outside a git repository")
        XCTAssertEqual(try listing(), before, "the audit wrote nothing")

        // The chosen assistant's own file (a folder of rules), vendored files tracked by git, and an ignore file that excludes some.
        try write("The code is in `App/`.\n", ".clinerules/01-map.md")
        try write("Run `npm test`.\n", ".clinerules/02-verify.md")
        try write("x\n", "web/vendor/lib.js")
        try write("x\n", "web/vendor/other.js")
        try write("x\n", "App/Generated/Api.swift")
        try write("x\n", "untracked/vendor/skip.js")
        git("init", "-q")
        git("add", "App", "web", ".clinerules")
        let read = await AuditSource.readProjectReadiness(root: root, assistantFiles: [".clinerules"], sourcePaths: ["App/Store.swift"])
        XCTAssertEqual(read.instructions, [".clinerules/01-map.md", ".clinerules/02-verify.md"])
        XCTAssertEqual(read.folders.place, ".clinerules/01-map.md:1")
        XCTAssertEqual(read.test.place, ".clinerules/02-verify.md:1")
        XCTAssertFalse(read.build.found)
        XCTAssertEqual(read.generated, [AuditProjectReadiness.Folder(folder: "web/vendor", count: 2), AuditProjectReadiness.Folder(folder: "App/Generated", count: 1)],
                       "only what git tracks")
        XCTAssertEqual(read.generatedCount, 3)
        XCTAssertEqual(read.ignoreFiles, [String]())

        try write("web/vendor/\n", ".claudeignore")
        let ignoring = await AuditSource.readProjectReadiness(root: root, assistantFiles: [], sourcePaths: ["App/Store.swift"])
        XCTAssertEqual(ignoring.ignoreFiles, [".claudeignore"])
        XCTAssertEqual(ignoring.generated, [AuditProjectReadiness.Folder(folder: "App/Generated", count: 1)])
        XCTAssertEqual(ignoring.instructions, [String](), "the other assistant's file is not looked for")
    }

    // MARK: A change (REQ-002)

    func testTheFilesOfAChangeHaveTheirNumbersBeforeAndAfter() async throws {
        var texts = AuditReadinessTests.texts
        texts["App/Big/Half.swift"] = nil
        let measured = texts.keys.sorted().compactMap { CodeAudit.measure(path: $0, text: texts[$0] ?? "") }
        let project = await AuditChange.Project(texts: texts, measurements: measured)
        func input(_ path: String, before: String?, after: String?) -> AuditChange.Input {
            let status: AuditChangeStatus = before == nil ? .added : after == nil ? .deleted : .modified
            return AuditChange.Input(file: AuditChange.DiffFile(path: path, status: status, ranges: [], added: 0, removed: 0), before: before, after: after)
        }
        let inputs = [
            // Grows past what an assistant reads in one go.
            input("App/Big/Edge.swift", before: AuditReadinessTests.sized(40_000, type: "Edge"), after: AuditReadinessTests.sized(100_004, type: "Edge")),
            // Over it before and after.
            input("App/Big/Huge.swift", before: AuditReadinessTests.sized(100_004, type: "Huge"), after: AuditReadinessTests.sized(104_000, type: "Huge")),
            // New, and uses two files of the project.
            input("App/Cart/Guest.swift", before: nil, after: "struct Guest {\n    let store = Store()\n    let price = Price()\n}\n"),
            // Gets a purpose; a test file of the change is not ranked.
            input("App/Sync/Engine.swift", before: AuditReadinessTests.engine, after: "/// Brings the local cart in line with the server's.\n" + AuditReadinessTests.engine),
            input("AppTests/EngineTests.swift", before: nil, after: "func testReconcile() { Engine().reconcile(1, weight: 2) }\n"),
        ]
        let change = AuditChange.readiness(project: project, inputs: inputs, functionLength: 50)
        XCTAssertEqual(change.files.map(\.path), ["App/Big/Edge.swift", "App/Big/Huge.swift", "App/Sync/Engine.swift", "App/Cart/Guest.swift"],
                       "what the change introduced first, then what was there, then the larger file")
        XCTAssertEqual(change.files.map(\.origin), [.introduced, .preExisting, .unchanged, .unchanged])
        XCTAssertEqual(change.files.map { [$0.before?.tokens, $0.after?.tokens] }, [[10_000, 25_001], [25_001, 26_000], [577, 590], [nil, 17]])

        let guest = try XCTUnwrap(change.files.first { $0.path == "App/Cart/Guest.swift" }?.after)
        XCTAssertEqual([guest.uses, guest.usedBy], [2, 0])
        let engine = try XCTUnwrap(change.files.first { $0.path == "App/Sync/Engine.swift" })
        XCTAssertEqual([engine.before?.purposeStated, engine.after?.purposeStated], [false, true])
        XCTAssertEqual([engine.before?.testNamesIt, engine.after?.testNamesIt], [false, true], "the test the change adds names it")
        XCTAssertEqual([engine.before?.repeatedLines, engine.after?.repeatedLines], [5, 5])
        XCTAssertEqual(change.after.files.map(\.path).sorted(), change.files.map(\.path).sorted())

        var run = AuditChangeRun(date: Date(timeIntervalSince1970: 1_800_000_000),
                                 revision: AuditChangeRevision(title: "#48", baseName: "main", base: "aaaa", head: nil),
                                 measurement: AuditChangeMeasurement(files: [], functions: [], after: AuditRun(
                                    date: Date(timeIntervalSince1970: 1_800_000_000), git: AuditSource.GitFacts(history: .unavailable(.available)),
                                    contents: AuditRun.Contents(files: [], functions: [], types: [])), ranges: [:]),
                                 coverage: AuditChangeCoverage(notMeasured: 0, overLimit: 0))
        run.readiness = change.files
        let encoded = try JSONEncoder().encode(run)
        XCTAssertEqual(try JSONDecoder().decode(AuditChangeRun.self, from: encoded), run)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object["readiness"] = nil
        XCTAssertNil(try JSONDecoder().decode(AuditChangeRun.self, from: JSONSerialization.data(withJSONObject: object)).readiness,
                     "an audit of a change saved before the feature still loads")
    }
}
