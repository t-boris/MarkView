import Foundation
import XCTest
@testable import MarkViewCore

final class OrganismModelAndLayoutTests: XCTestCase {

    // MARK: - Helpers

    private func makeTempGitRepo(name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mv-organism-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        try runGit(["init", "-b", "main"], in: dir)
        try runGit(["config", "user.name", "Organism Test"], in: dir)
        try runGit(["config", "user.email", "organism@example.com"], in: dir)
        return dir
    }

    @discardableResult
    private func runGit(_ args: [String], in dir: URL) throws -> String {
        let res = Subprocess.runBlocking(SubprocessSpec(
            executable: "git",
            arguments: ["-C", dir.path] + args,
            timeout: 20
        ))
        guard res.succeeded else {
            throw XCTSkip("git \(args.joined(separator: " ")) failed: \(res.stderr)")
        }
        return res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func writeRepoFile(_ relPath: String, content: String, in repo: URL) throws {
        try AtomicFile.write(content, to: repo.appendingPathComponent(relPath))
    }

    private func writeRepoData(_ relPath: String, data: Data, in repo: URL) throws {
        try AtomicFile.write(data, to: repo.appendingPathComponent(relPath))
    }

    @discardableResult
    private func commitAll(_ message: String, in repo: URL) throws -> String {
        try runGit(["add", "-A"], in: repo)
        try runGit(["commit", "-m", message], in: repo)
        return try runGit(["rev-parse", "HEAD"], in: repo)
    }

    // MARK: - Test 1: Multi-Language Zero-Setup Model Build (Go, Python, Swift + Unparsed + Extra Languages)

    func testMultiLanguageModelBuildGoPythonSwiftAndUnparsedFiles() throws {
        // 1. Go repository
        let goRepo = try makeTempGitRepo(name: "go")
        try writeRepoFile("go.mod", content: "module example.com/payments\n\ngo 1.22\n", in: goRepo)
        try writeRepoFile(
            "cmd/app/main.go",
            content: """
            package main

            import (
                "fmt"
                "example.com/payments/pkg/billing"
            )

            func main() {
                engine := &billing.BillingEngine{}
                fmt.Println(engine.Charge(100))
            }
            """,
            in: goRepo
        )
        try writeRepoFile(
            "pkg/billing/engine.go",
            content: """
            package billing

            type BillingEngine struct{}

            func (b *BillingEngine) Charge(amount int) int {
                return amount
            }

            func (b *BillingEngine) Refund(amount int) int {
                return -amount
            }
            """,
            in: goRepo
        )
        try writeRepoFile(
            "pkg/httpapi/handler.go",
            content: """
            package httpapi

            import "example.com/payments/pkg/billing"

            func HandlePayment(engine *billing.BillingEngine) int {
                return engine.Charge(50)
            }
            """,
            in: goRepo
        )
        try writeRepoFile("extra/notes.custom", content: "line 1\nline 2\nline 3\nline 4\n", in: goRepo)
        try writeRepoFile("extra/helper.zig", content: "pub fn add(a: i32, b: i32) i32 {\n    return a + b;\n}\n", in: goRepo)
        try writeRepoData("assets/icon.bin", data: Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01, 0x02]), in: goRepo)
        let goCommit = try commitAll("Initial Go repo", in: goRepo)

        XCTAssertTrue(OrganismSnapshotIdentity.isValidCommitHash(goCommit))
        let goHints = [OrganismExternalEntryHint(name: "Checkout Flow", filePath: "pkg/billing/engine.go", line: 6)]
        let goModel = try OrganismModelBuilder.buildFromGitRevision(
            repoRoot: goRepo,
            gitRevision: goCommit,
            processEntryHints: goHints
        )

        XCTAssertEqual(goModel.snapshotId, OrganismSnapshotIdentity.committedId(gitRevision: goCommit))
        XCTAssertEqual(goModel.sourceKind, .committed)
        XCTAssertEqual(goModel.gitRevision, goCommit)

        // Binary asset skipped, unparsed files included as cells sized by LOC.
        XCTAssertNil(goModel.files.first { $0.filePath == "assets/icon.bin" })
        let customFile = try XCTUnwrap(goModel.files.first { $0.filePath == "extra/notes.custom" })
        XCTAssertEqual(customFile.language, "unknown")
        XCTAssertEqual(customFile.precision, .filesOnly)
        XCTAssertFalse(customFile.isParsed)
        XCTAssertEqual(customFile.loc, 4)

        let zigFile = try XCTUnwrap(goModel.files.first { $0.filePath == "extra/helper.zig" })
        XCTAssertEqual(zigFile.language, "unknown")
        XCTAssertEqual(zigFile.precision, .filesOnly)
        XCTAssertEqual(zigFile.loc, 3)

        // Functions with enclosingType and entry points.
        let goCharge = try XCTUnwrap(goModel.functions.first { $0.name == "Charge" })
        XCTAssertEqual(goCharge.enclosingType, "BillingEngine")
        XCTAssertEqual(goCharge.qualifiedName, "BillingEngine.Charge")
        XCTAssertEqual(goCharge.id, "fn:pkg/billing|pkg/billing/engine.go|BillingEngine|Charge")
        XCTAssertTrue(goCharge.isEntryPoint, "Process workflow hint should mark enclosing function as entry point")

        let goMain = try XCTUnwrap(goModel.functions.first { $0.name == "main" })
        XCTAssertNil(goMain.enclosingType)
        XCTAssertTrue(goMain.isEntryPoint)

        let goHandler = try XCTUnwrap(goModel.functions.first { $0.name == "HandlePayment" })
        XCTAssertTrue(goHandler.isEntryPoint)

        // Confirmed import dependencies with exact line numbers & snippets.
        let mainToBilling = try XCTUnwrap(goModel.fileDependencies.first {
            $0.sourceFileId == "file:cmd/app/main.go" && $0.targetFileId == "file:pkg/billing/engine.go"
        })
        XCTAssertEqual(mainToBilling.confidence, .confirmed)
        XCTAssertEqual(mainToBilling.evidence.count, 1)
        XCTAssertEqual(mainToBilling.evidence[0].line, 5)
        XCTAssertTrue(mainToBilling.evidence[0].snippet.contains("example.com/payments/pkg/billing"))

        let goVessel = try XCTUnwrap(goModel.moduleVessels.first {
            $0.sourceModuleId == "mod:cmd/app" && $0.targetModuleId == "mod:pkg/billing"
        })
        XCTAssertEqual(goVessel.confidence, .confirmed)
        XCTAssertEqual(goVessel.distinctLineCount, 1)

        // Language reports distinguish filesAndFunctions vs filesOnly.
        let goLangReport = try XCTUnwrap(goModel.languageReports.first { $0.language == "go" })
        XCTAssertEqual(goLangReport.precision, .filesAndFunctions)
        XCTAssertEqual(goLangReport.fileCount, 3)
        XCTAssertEqual(goLangReport.parsedFileCount, 3)
        XCTAssertEqual(goLangReport.functionCount, 4)

        let unknownReport = try XCTUnwrap(goModel.languageReports.first { $0.language == "unknown" })
        XCTAssertEqual(unknownReport.precision, .filesOnly)
        XCTAssertEqual(unknownReport.parsedFileCount, 0)
        XCTAssertEqual(unknownReport.functionCount, 0)

        // Module entry points include programEntry, handler, and processWorkflow.
        let cmdModule = try XCTUnwrap(goModel.modules.first { $0.id == "mod:cmd/app" })
        XCTAssertTrue(cmdModule.entryPoints.contains { $0.kind == "programEntry" && $0.functionId == goMain.id })
        let httpModule = try XCTUnwrap(goModel.modules.first { $0.id == "mod:pkg/httpapi" })
        XCTAssertTrue(httpModule.entryPoints.contains { $0.kind == "handler" && $0.functionId == goHandler.id })
        let billingModule = try XCTUnwrap(goModel.modules.first { $0.id == "mod:pkg/billing" })
        XCTAssertTrue(billingModule.entryPoints.contains { $0.kind == "processWorkflow" && $0.name == "Checkout Flow" })

        // 2. Python repository
        let pyRepo = try makeTempGitRepo(name: "python")
        try writeRepoFile(
            "app/main.py",
            content: """
            from services.billing import BillingEngine

            def main():
                engine = BillingEngine()
                return engine.charge(42)

            if __name__ == "__main__":
                main()
            """,
            in: pyRepo
        )
        try writeRepoFile(
            "services/billing.py",
            content: """
            class BillingEngine:
                def charge(self, amount: int) -> int:
                    return amount

                def audit(self) -> str:
                    return "ok"
            """,
            in: pyRepo
        )
        try writeRepoFile("docs/notes.custom", content: "readme note\n", in: pyRepo)
        let pyCommit = try commitAll("Initial Python repo", in: pyRepo)

        let pyModel = try OrganismModelBuilder.buildFromGitRevision(repoRoot: pyRepo, gitRevision: pyCommit)
        let pyCharge = try XCTUnwrap(pyModel.functions.first { $0.name == "charge" })
        XCTAssertEqual(pyCharge.enclosingType, "BillingEngine")
        XCTAssertEqual(pyCharge.id, "fn:services|services/billing.py|BillingEngine|charge")

        let pyMain = try XCTUnwrap(pyModel.functions.first { $0.name == "main" })
        XCTAssertTrue(pyMain.isEntryPoint)

        let pyDep = try XCTUnwrap(pyModel.fileDependencies.first {
            $0.sourceFileId == "file:app/main.py" && $0.targetFileId == "file:services/billing.py"
        })
        XCTAssertEqual(pyDep.confidence, .confirmed)
        XCTAssertEqual(pyDep.evidence.first?.line, 1)
        XCTAssertEqual(pyDep.evidence.first?.snippet, "from services.billing import BillingEngine")

        let pyReport = try XCTUnwrap(pyModel.languageReports.first { $0.language == "python" })
        XCTAssertEqual(pyReport.precision, .filesAndFunctions)
        XCTAssertEqual(pyReport.functionCount, 3)

        // 3. Swift repository
        let swiftRepo = try makeTempGitRepo(name: "swift")
        try writeRepoFile(
            "Sources/App/AppMain.swift",
            content: """
            @main
            struct PaymentApp {
                static func main() {
                    let engine = BillingEngine()
                    _ = engine.charge(amount: 99)
                }
            }
            """,
            in: swiftRepo
        )
        try writeRepoFile(
            "Sources/Billing/BillingEngine.swift",
            content: """
            struct BillingEngine {
                func charge(amount: Int) -> Int {
                    return amount
                }

                func refund(amount: Int) -> Int {
                    return -amount
                }
            }
            """,
            in: swiftRepo
        )
        try writeRepoFile("Sources/Extra/raw.custom", content: "unparsed swift sibling\nsecond line\n", in: swiftRepo)
        let swiftCommit = try commitAll("Initial Swift repo", in: swiftRepo)

        let swiftModel = try OrganismModelBuilder.buildFromGitRevision(repoRoot: swiftRepo, gitRevision: swiftCommit)
        let swiftMain = try XCTUnwrap(swiftModel.functions.first { $0.name == "main" })
        XCTAssertEqual(swiftMain.enclosingType, "PaymentApp")
        XCTAssertTrue(swiftMain.isEntryPoint)

        let swiftCharge = try XCTUnwrap(swiftModel.functions.first { $0.name == "charge" })
        XCTAssertEqual(swiftCharge.enclosingType, "BillingEngine")

        let swiftDep = try XCTUnwrap(swiftModel.fileDependencies.first {
            $0.sourceFileId == "file:Sources/App/AppMain.swift"
                && $0.targetFileId == "file:Sources/Billing/BillingEngine.swift"
        })
        XCTAssertEqual(swiftDep.confidence, .inferred)
        XCTAssertEqual(swiftDep.evidence.first?.line, 4)
        XCTAssertEqual(swiftDep.evidence.first?.snippet, "let engine = BillingEngine()")

        let swiftVessel = try XCTUnwrap(swiftModel.moduleVessels.first {
            $0.sourceModuleId == "mod:Sources/App" && $0.targetModuleId == "mod:Sources/Billing"
        })
        XCTAssertEqual(swiftVessel.confidence, .inferred)
        XCTAssertEqual(swiftVessel.distinctLineCount, 1)

        // 4. Extra X-Ray regex-recognized languages reach .filesAndFunctions
        let extraModel = OrganismModelBuilder.buildFromFiles(
            snapshotId: "commit:\(swiftCommit)",
            sourceKind: .committed,
            gitRevision: swiftCommit,
            files: [
                "lib/calc.rb": "class Calc\n  def add(a, b)\n    a + b\n  end\nend\n",
                "lib/calc.php": "<?php\nclass Calc {\n  public function run() {\n    return 1;\n  }\n}\n",
                "lib/calc.lua": "function Calc.run(x)\n  return x\nend\n",
                "lib/Calc.scala": "object Calc {\n  def compute(x: Int): Int = {\n    x + 1\n  }\n}\n",
                "lib/calc.dart": "class Calc {\n  int run(int x) {\n    return x;\n  }\n}\n",
                "scripts/deploy.sh": "deploy_app() {\n  echo ok\n}\n",
            ]
        )
        for lang in ["ruby", "php", "lua", "scala", "dart", "shell"] {
            let report = try XCTUnwrap(extraModel.languageReports.first { $0.language == lang }, "Missing report for \(lang)")
            XCTAssertEqual(report.precision, .filesAndFunctions, "\(lang) should reach filesAndFunctions")
            XCTAssertGreaterThanOrEqual(report.functionCount, 1, "\(lang) should extract functions")
        }
    }

    // MARK: - Test 2: Local-Edit Snapshot Capture Including Untracked Files & Working-Tree Immutability

    func testLocalEditSnapshotCaptureAndImmutabilityAfterWorkingTreeMutations() throws {
        let repo = try makeTempGitRepo(name: "local-edits")
        try writeRepoFile("go.mod", content: "module example.com/local\n\ngo 1.22\n", in: repo)
        try writeRepoFile("app/main.go", content: "package main\n\nfunc main() {}\n", in: repo)
        let baseCommit = try commitAll("Base commit", in: repo)

        // Modify tracked file AND add an untracked file.
        let editedMain = "package main\n\nimport \"example.com/local/helper\"\n\nfunc main() {\n\thelper.Run()\n}\n"
        let untrackedHelper = "package helper\n\nfunc Run() int {\n\treturn 7\n}\n"
        try writeRepoFile("app/main.go", content: editedMain, in: repo)
        try writeRepoFile("helper/run.go", content: untrackedHelper, in: repo)

        let capture1 = try OrganismModelBuilder.captureWorkingTreeSnapshot(repoRoot: repo)
        let committedId = OrganismSnapshotIdentity.committedId(gitRevision: baseCommit)

        XCTAssertEqual(capture1.gitRevision, baseCommit)
        XCTAssertNotEqual(capture1.snapshotId, committedId, "Local-edit snapshot must be distinct from base commit")
        XCTAssertTrue(capture1.snapshotId.hasPrefix("local:\(baseCommit):"))
        XCTAssertEqual(String(data: try XCTUnwrap(capture1.files["app/main.go"]), encoding: .utf8), editedMain)
        XCTAssertEqual(String(data: try XCTUnwrap(capture1.files["helper/run.go"]), encoding: .utf8), untrackedHelper)

        // Persist captured sources and snapshot artifact.
        let persistedDir = try OrganismStorage.persistCapturedSources(
            capture1.files,
            snapshotId: capture1.snapshotId,
            in: repo
        )
        let capturedModel = try OrganismModelBuilder.buildFromCapturedDirectory(
            sourceDirectory: persistedDir,
            snapshotId: capture1.snapshotId,
            gitRevision: baseCommit
        )
        XCTAssertEqual(capturedModel.sourceKind, .localEdits)
        XCTAssertNotNil(capturedModel.files.first { $0.filePath == "helper/run.go" })
        XCTAssertNotNil(capturedModel.functions.first { $0.name == "Run" })

        let capturedLayout = OrganismLayoutEngine.computeInitialLayout(model: capturedModel)
        let relSources = OrganismStorage.capturedSourcesRelativePath(for: capture1.snapshotId, in: repo)
        try OrganismStorage.saveSnapshot(
            OrganismSnapshotArtifact(model: capturedModel, layout: capturedLayout, capturedSourcesRelativePath: relSources),
            in: repo
        )

        // Different local edit at the same base commit produces a distinct snapshot identity.
        try writeRepoFile("helper/run.go", content: "package helper\n\nfunc Run() int {\n\treturn 99\n}\n", in: repo)
        let capture2 = try OrganismModelBuilder.captureWorkingTreeSnapshot(repoRoot: repo)
        XCTAssertEqual(capture2.gitRevision, baseCommit)
        XCTAssertNotEqual(capture2.snapshotId, capture1.snapshotId)
        XCTAssertNotEqual(capture2.snapshotId, committedId)

        // Now mutate AND delete working-tree files.
        try writeRepoFile("app/main.go", content: "package main\n// completely overwritten\nfunc main() {}\n", in: repo)
        try FileManager.default.removeItem(at: repo.appendingPathComponent("helper/run.go"))

        // Captured snapshot 1 files remain intact and readable unchanged!
        let savedMainURL = try XCTUnwrap(
            OrganismStorage.capturedSourceFileURL(snapshotId: capture1.snapshotId, relativePath: "app/main.go", in: repo)
        )
        let savedHelperURL = try XCTUnwrap(
            OrganismStorage.capturedSourceFileURL(snapshotId: capture1.snapshotId, relativePath: "helper/run.go", in: repo)
        )
        XCTAssertEqual(try String(contentsOf: savedMainURL, encoding: .utf8), editedMain)
        XCTAssertEqual(try String(contentsOf: savedHelperURL, encoding: .utf8), untrackedHelper)

        // Overlay materialization also captures untracked overlay files + deletions cleanly.
        let overlayDir = FileManager.default.temporaryDirectory.appendingPathComponent("mv-overlay-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: overlayDir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: overlayDir) }
        try writeRepoFile("extra/overlay_only.go", content: "package extra\nfunc Overlay() {}\n", in: overlayDir)
        let overlay = try OrganismModelBuilder.materializeLocalOverlaySnapshot(
            repoRoot: repo,
            baseCommit: baseCommit,
            overlayDirectory: overlayDir,
            deletedFiles: ["app/main.go"]
        )
        XCTAssertNil(overlay.files["app/main.go"])
        XCTAssertNotNil(overlay.files["extra/overlay_only.go"])
        XCTAssertNotNil(overlay.files["go.mod"])
        XCTAssertNotEqual(overlay.snapshotId, committedId)

        // Path traversal is rejected by OrganismStorage.
        XCTAssertThrowsError(try OrganismStorage.persistCapturedSources(
            ["../escape.txt": Data("bad".utf8)],
            snapshotId: capture1.snapshotId,
            in: repo
        ))
        XCTAssertNil(OrganismStorage.capturedSourceFileURL(
            snapshotId: capture1.snapshotId,
            relativePath: "../escape.txt",
            in: repo
        ))
    }

    // MARK: - Test 3: Spatial Persistence & Cross-Revision Carry-Forward Across Go, Python, and Swift

    func testPersistenceAndCarryForwardAcrossGoPythonAndSwift() throws {
        // Run the full REQ-003 carry-forward contract across Go, Python, and Swift repositories.
        try verifyLanguageCarryForward(
            languageName: "go",
            initialFiles: [
                "go.mod": "module example.com/shop\n\ngo 1.22\n",
                "cmd/app/main.go": "package main\n\nimport \"example.com/shop/pkg/billing\"\n\nfunc main() {\n\t_ = billing.Charge(1)\n}\n",
                "pkg/billing/engine.go": "package billing\n\ntype Engine struct{}\n\nfunc Charge(amount int) int {\n\treturn amount\n}\n\nfunc (e *Engine) Audit() int {\n\treturn 1\n}\n",
                "pkg/unrelated/util.go": "package unrelated\n\nfunc Helper() int {\n\treturn 0\n}\n",
            ],
            commentTargetPath: "pkg/billing/engine.go",
            leadingComment: "// leading comment added for REQ-003\n",
            addedFunctionFilePath: "pkg/billing/engine.go",
            addedFunctionSnippet: "\nfunc (e *Engine) Capture() int {\n\treturn 2\n}\n",
            expectedAddedFunctionName: "Capture",
            newModuleFiles: [
                "pkg/receipts/printer.go": "package receipts\n\nimport \"example.com/shop/pkg/billing\"\n\nfunc Print() int {\n\treturn billing.Charge(5)\n}\n",
            ],
            newModuleId: "mod:pkg/receipts",
            dependedOnModuleId: "mod:pkg/billing",
            renameFrom: "pkg/unrelated/util.go",
            renameTo: "pkg/unrelated/util_renamed.go"
        )

        try verifyLanguageCarryForward(
            languageName: "python",
            initialFiles: [
                "app/main.py": "from services.billing import BillingEngine\n\ndef main():\n    return BillingEngine().charge(1)\n",
                "services/billing.py": "class BillingEngine:\n    def charge(self, amount: int) -> int:\n        return amount\n\n    def audit(self) -> int:\n        return 1\n",
                "unrelated/util.py": "def helper() -> int:\n    return 0\n",
            ],
            commentTargetPath: "services/billing.py",
            leadingComment: "# leading comment added for REQ-003\n",
            addedFunctionFilePath: "services/billing.py",
            addedFunctionSnippet: "\n    def capture(self) -> int:\n        return 2\n",
            expectedAddedFunctionName: "capture",
            newModuleFiles: [
                "receipts/printer.py": "from services.billing import BillingEngine\n\ndef print_receipt():\n    return BillingEngine().charge(5)\n",
            ],
            newModuleId: "mod:receipts",
            dependedOnModuleId: "mod:services",
            renameFrom: "unrelated/util.py",
            renameTo: "unrelated/util_renamed.py"
        )

        try verifyLanguageCarryForward(
            languageName: "swift",
            initialFiles: [
                "Sources/App/Main.swift": "@main\nstruct ShopApp {\n    static func main() {\n        let engine = BillingEngine()\n        _ = engine.charge(amount: 1)\n    }\n}\n",
                "Sources/Billing/BillingEngine.swift": "struct BillingEngine {\n    func charge(amount: Int) -> Int {\n        return amount\n    }\n\n    func audit() -> Int {\n        return 1\n    }\n}\n",
                "Sources/Unrelated/Util.swift": "struct UtilHelper {\n    func help() -> Int { return 0 }\n}\n",
            ],
            commentTargetPath: "Sources/Billing/BillingEngine.swift",
            leadingComment: "// leading comment added for REQ-003\n",
            addedFunctionFilePath: "Sources/Billing/BillingEngine.swift",
            addedFunctionSnippet: nil,
            addedFunctionFullContent: """
            // leading comment added for REQ-003
            struct BillingEngine {
                func charge(amount: Int) -> Int {
                    return amount
                }

                func audit() -> Int {
                    return 1
                }

                func capture() -> Int {
                    return 2
                }
            }
            """,
            expectedAddedFunctionName: "capture",
            newModuleFiles: [
                "Sources/Receipts/ReceiptPrinter.swift": "struct ReceiptPrinter {\n    func render() -> Int {\n        return BillingEngine().charge(amount: 5)\n    }\n}\n",
            ],
            newModuleId: "mod:Sources/Receipts",
            dependedOnModuleId: "mod:Sources/Billing",
            renameFrom: "Sources/Unrelated/Util.swift",
            renameTo: "Sources/Unrelated/UtilRenamed.swift"
        )
    }

    private func verifyLanguageCarryForward(
        languageName: String,
        initialFiles: [String: String],
        commentTargetPath: String,
        leadingComment: String,
        addedFunctionFilePath: String,
        addedFunctionSnippet: String?,
        addedFunctionFullContent: String? = nil,
        expectedAddedFunctionName: String,
        newModuleFiles: [String: String],
        newModuleId: String,
        dependedOnModuleId: String,
        renameFrom: String,
        renameTo: String
    ) throws {
        let repo = try makeTempGitRepo(name: "carry-\(languageName)")
        for (path, content) in initialFiles {
            try writeRepoFile(path, content: content, in: repo)
        }
        let commit1 = try commitAll("Commit 1", in: repo)
        let model1 = try OrganismModelBuilder.buildFromGitRevision(repoRoot: repo, gitRevision: commit1)

        // Determinism check: initial layout is 100% deterministic.
        let layout1a = OrganismLayoutEngine.computeInitialLayout(model: model1)
        let layout1b = OrganismLayoutEngine.computeInitialLayout(model: model1)
        XCTAssertEqual(layout1a.modulePositions, layout1b.modulePositions, "\(languageName): deterministic module layout")
        XCTAssertEqual(layout1a.filePositions, layout1b.filePositions, "\(languageName): deterministic file layout")
        XCTAssertEqual(layout1a.functionPositions, layout1b.functionPositions, "\(languageName): deterministic function layout")
        XCTAssertEqual(layout1a.camera, layout1b.camera, "\(languageName): deterministic camera")

        // Persistence & camera update check.
        let customCamera = OrganismCameraState(
            position: OrganismVec3(x: 11.5, y: 22.25, z: 33.75),
            target: OrganismVec3(x: 1.0, y: -2.0, z: 0.5),
            fov: 50.0
        )
        try OrganismStorage.saveSnapshot(OrganismSnapshotArtifact(model: model1, layout: layout1a), in: repo)
        try OrganismStorage.updateCamera(customCamera, snapshotId: model1.snapshotId, in: repo)

        let reopened = try XCTUnwrap(OrganismStorage.loadSnapshot(snapshotId: model1.snapshotId, in: repo))
        XCTAssertEqual(reopened.layout.modulePositions, layout1a.modulePositions)
        XCTAssertEqual(reopened.layout.filePositions, layout1a.filePositions)
        XCTAssertEqual(reopened.layout.functionPositions, layout1a.functionPositions)
        XCTAssertEqual(reopened.layout.camera, customCamera)
        XCTAssertTrue(OrganismStorage.listSnapshots(in: repo).contains { $0.snapshotId == model1.snapshotId })

        // (a) Add leading comment -> source lines shift by +1, geometry is 100% identical!
        let originalTarget = try XCTUnwrap(initialFiles[commentTargetPath])
        let commentedTarget = leadingComment + originalTarget
        try writeRepoFile(commentTargetPath, content: commentedTarget, in: repo)
        let commit2 = try commitAll("Add leading comment", in: repo)
        let model2 = try OrganismModelBuilder.buildFromGitRevision(repoRoot: repo, gitRevision: commit2)

        for fn1 in model1.functions where fn1.filePath == commentTargetPath {
            let fn2 = try XCTUnwrap(model2.functions.first { $0.id == fn1.id })
            XCTAssertEqual(fn2.sourceLocation.line, fn1.sourceLocation.line + 1, "\(languageName): line shifted +1")
        }

        let layout2 = OrganismLayoutEngine.carryForwardLayout(
            newModel: model2,
            previousLayout: reopened.layout,
            previousModel: model1
        )
        XCTAssertEqual(layout2.modulePositions, reopened.layout.modulePositions, "\(languageName): comment preserves modules")
        XCTAssertEqual(layout2.filePositions, reopened.layout.filePositions, "\(languageName): comment preserves files")
        XCTAssertEqual(layout2.functionPositions, reopened.layout.functionPositions, "\(languageName): comment preserves functions")
        XCTAssertEqual(layout2.camera, customCamera, "\(languageName): comment preserves camera")

        // (b) Add a function -> placed inside its existing file cell, all other positions preserved!
        let withNewFunction: String
        if let full = addedFunctionFullContent {
            withNewFunction = full
        } else {
            withNewFunction = commentedTarget + (addedFunctionSnippet ?? "")
        }
        try writeRepoFile(addedFunctionFilePath, content: withNewFunction, in: repo)
        let commit3 = try commitAll("Add function", in: repo)
        let model3 = try OrganismModelBuilder.buildFromGitRevision(repoRoot: repo, gitRevision: commit3)
        let layout3 = OrganismLayoutEngine.carryForwardLayout(
            newModel: model3,
            previousLayout: layout2,
            previousModel: model2
        )

        XCTAssertEqual(layout3.modulePositions, layout2.modulePositions, "\(languageName): adding fn preserves modules")
        XCTAssertEqual(layout3.filePositions, layout2.filePositions, "\(languageName): adding fn preserves files")
        for (oldFnId, oldPlacement) in layout2.functionPositions {
            XCTAssertEqual(layout3.functionPositions[oldFnId], oldPlacement, "\(languageName): existing fn \(oldFnId) stays put")
        }

        let addedFn = try XCTUnwrap(model3.functions.first { $0.name == expectedAddedFunctionName })
        let addedFnPlacement = try XCTUnwrap(layout3.functionPositions[addedFn.id])
        let parentFilePlacement = try XCTUnwrap(layout3.filePositions[addedFn.fileId])
        XCTAssertLessThanOrEqual(
            addedFnPlacement.position.distance(to: parentFilePlacement.position) + addedFnPlacement.radius,
            parentFilePlacement.radius + 1e-6,
            "\(languageName): new function must lie inside its existing file cell"
        )

        // (c) Add a new module depending on an existing module -> free collision-free position near dependency, existing modules unmoved!
        for (path, content) in newModuleFiles {
            try writeRepoFile(path, content: content, in: repo)
        }
        let commit4 = try commitAll("Add new dependent module", in: repo)
        let model4 = try OrganismModelBuilder.buildFromGitRevision(repoRoot: repo, gitRevision: commit4)
        let layout4 = OrganismLayoutEngine.carryForwardLayout(
            newModel: model4,
            previousLayout: layout3,
            previousModel: model3
        )

        for (oldModId, oldPlacement) in layout3.modulePositions {
            XCTAssertEqual(layout4.modulePositions[oldModId], oldPlacement, "\(languageName): existing module \(oldModId) stays put")
        }
        let newModPlacement = try XCTUnwrap(layout4.modulePositions[newModuleId])
        let depModPlacement = try XCTUnwrap(layout4.modulePositions[dependedOnModuleId])
        for (otherId, otherPlacement) in layout3.modulePositions {
            let minNonOverlap = newModPlacement.radius + otherPlacement.radius
            XCTAssertGreaterThanOrEqual(
                newModPlacement.position.distance(to: otherPlacement.position),
                minNonOverlap,
                "\(languageName): new module must not overlap \(otherId)"
            )
        }
        // New module should be positioned close to the module it depends on.
        let distToDep = newModPlacement.position.distance(to: depModPlacement.position)
        XCTAssertLessThan(distToDep, newModPlacement.radius + depModPlacement.radius + 18.0)

        // (d) Git rename (`git mv`) preserves file's exact position!
        try runGit(["mv", renameFrom, renameTo], in: repo)
        let commit5 = try commitAll("Rename file via git mv", in: repo)
        let renames = OrganismModelBuilder.detectGitRenames(repoRoot: repo, fromCommit: commit4, toCommit: commit5)
        XCTAssertEqual(renames[renameFrom], renameTo, "\(languageName): git diff must report rename")

        let model5 = try OrganismModelBuilder.buildFromGitRevision(repoRoot: repo, gitRevision: commit5)
        let layout5 = OrganismLayoutEngine.carryForwardLayout(
            newModel: model5,
            previousLayout: layout4,
            previousModel: model4,
            gitRenames: renames
        )
        let oldFilePos = try XCTUnwrap(layout4.filePositions["file:\(renameFrom)"])
        let renamedFilePos = try XCTUnwrap(layout5.filePositions["file:\(renameTo)"])
        XCTAssertEqual(renamedFilePos, oldFilePos, "\(languageName): git mv must preserve exact file position")
        XCTAssertNil(layout5.filePositions["file:\(renameFrom)"])
    }

    func testAmbiguousMatchAppearsAsRemovalAndAddition() throws {
        let rev = String(repeating: "a", count: 40)
        let modelA = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.committedId(gitRevision: rev),
            sourceKind: .committed,
            gitRevision: rev,
            files: [
                "pkg/alpha/one.go": "package alpha\nfunc One() {}\n",
                "pkg/alpha/two.go": "package alpha\nfunc Two() {}\n",
                "pkg/core/core.go": "package core\nfunc Core() {}\n",
            ]
        )
        let layoutA = OrganismLayoutEngine.computeInitialLayout(model: modelA)

        // Split vanished module `pkg/alpha` across two new modules `pkg/split_a` and `pkg/split_b` (ambiguous module match).
        let rev2 = String(repeating: "b", count: 40)
        let modelB = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.committedId(gitRevision: rev2),
            sourceKind: .committed,
            gitRevision: rev2,
            files: [
                "pkg/split_a/one.go": "package split_a\nfunc One() {}\n",
                "pkg/split_b/two.go": "package split_b\nfunc Two() {}\n",
                "pkg/core/core.go": "package core\nfunc Core() {}\n",
            ]
        )
        // Also pass conflicting duplicate file renames targeting the same path to test ambiguous file rename rejection.
        let layoutB = OrganismLayoutEngine.carryForwardLayout(
            newModel: modelB,
            previousLayout: layoutA,
            previousModel: modelA,
            gitRenames: [
                "pkg/alpha/one.go": "pkg/split_a/one.go",
                "pkg/alpha/two.go": "pkg/split_b/two.go",
            ]
        )

        // Old vanished module is removed; neither split module inherits its exact coordinates.
        let oldAlphaPos = try XCTUnwrap(layoutA.modulePositions["mod:pkg/alpha"])
        XCTAssertNil(layoutB.modulePositions["mod:pkg/alpha"])
        let splitAPos = try XCTUnwrap(layoutB.modulePositions["mod:pkg/split_a"])
        let splitBPos = try XCTUnwrap(layoutB.modulePositions["mod:pkg/split_b"])
        XCTAssertNotEqual(splitAPos.position, oldAlphaPos.position)
        XCTAssertNotEqual(splitBPos.position, oldAlphaPos.position)
        XCTAssertGreaterThanOrEqual(
            splitAPos.position.distance(to: splitBPos.position),
            splitAPos.radius + splitBPos.radius
        )
        // Unchanged `pkg/core` stays at exact saved position.
        XCTAssertEqual(layoutB.modulePositions["mod:pkg/core"], layoutA.modulePositions["mod:pkg/core"])

        // Conflicting many-to-one file renames are rejected as ambiguous (removal + addition).
        let modelC = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.committedId(gitRevision: rev2),
            sourceKind: .committed,
            gitRevision: rev2,
            files: [
                "pkg/core/merged.go": "package core\nfunc Merged() {}\n",
                "pkg/core/core.go": "package core\nfunc Core() {}\n",
            ]
        )
        let layoutC = OrganismLayoutEngine.carryForwardLayout(
            newModel: modelC,
            previousLayout: layoutA,
            previousModel: modelA,
            gitRenames: [
                "pkg/alpha/one.go": "pkg/core/merged.go",
                "pkg/alpha/two.go": "pkg/core/merged.go",
            ]
        )
        let oldOnePos = try XCTUnwrap(layoutA.filePositions["file:pkg/alpha/one.go"])
        let oldTwoPos = try XCTUnwrap(layoutA.filePositions["file:pkg/alpha/two.go"])
        let mergedPos = try XCTUnwrap(layoutC.filePositions["file:pkg/core/merged.go"])
        XCTAssertNil(layoutC.filePositions["file:pkg/alpha/one.go"])
        XCTAssertNil(layoutC.filePositions["file:pkg/alpha/two.go"])
        XCTAssertNotEqual(mergedPos.position, oldOnePos.position)
        XCTAssertNotEqual(mergedPos.position, oldTwoPos.position)
    }

    // MARK: - Test 4: Folder Scope Filtering (DEC-011)

    func testFolderScopeFilteringPreservesCoordinatesAndRestoresOverview() throws {
        let rev = String(repeating: "c", count: 40)
        let model = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.committedId(gitRevision: rev),
            sourceKind: .committed,
            gitRevision: rev,
            files: [
                "go.mod": "module example.com/org\n\ngo 1.22\n",
                "cmd/api/main.go": "package main\n\nimport \"example.com/org/services/billing\"\n\nfunc main() { billing.Bill() }\n",
                "services/billing/bill.go": "package billing\n\nimport \"example.com/org/services/ledger\"\n\nfunc Bill() { ledger.Record() }\n",
                "services/ledger/record.go": "package ledger\n\nfunc Record() {}\n",
            ]
        )
        let fullLayout = OrganismLayoutEngine.computeInitialLayout(model: model)

        // Apply folder scope "services".
        let scoped = OrganismLayoutEngine.applyFolderScope(model: model, layout: fullLayout, folderPath: "services")
        XCTAssertEqual(scoped.folderPath, "services")

        let visibleModules = Set(scoped.model.modules.map(\.id))
        XCTAssertEqual(visibleModules, ["mod:services/billing", "mod:services/ledger"])
        XCTAssertFalse(visibleModules.contains("mod:cmd/api"))
        XCTAssertFalse(visibleModules.contains("mod:."))

        let visibleFiles = Set(scoped.model.files.map(\.filePath))
        XCTAssertEqual(visibleFiles, ["services/billing/bill.go", "services/ledger/record.go"])

        // Only internal vessel (billing -> ledger) remains; cross-boundary (cmd/api -> billing) is filtered out.
        XCTAssertEqual(scoped.model.moduleVessels.count, 1)
        XCTAssertEqual(scoped.model.moduleVessels[0].sourceModuleId, "mod:services/billing")
        XCTAssertEqual(scoped.model.moduleVessels[0].targetModuleId, "mod:services/ledger")

        XCTAssertEqual(scoped.model.fileDependencies.count, 1)
        XCTAssertEqual(scoped.model.fileDependencies[0].sourceFileId, "file:services/billing/bill.go")
        XCTAssertEqual(scoped.model.fileDependencies[0].targetFileId, "file:services/ledger/record.go")

        // Visible elements retain their exact saved repository map coordinates.
        for (modId, placement) in scoped.layout.modulePositions {
            XCTAssertEqual(placement, fullLayout.modulePositions[modId])
        }
        for (fileId, placement) in scoped.layout.filePositions {
            XCTAssertEqual(placement, fullLayout.filePositions[fileId])
        }
        for (fnId, placement) in scoped.layout.functionPositions {
            XCTAssertEqual(placement, fullLayout.functionPositions[fnId])
        }
        XCTAssertEqual(scoped.layout.camera, fullLayout.camera)

        // Returning to repository overview restores every hidden element at its exact saved coordinates.
        let restored = OrganismLayoutEngine.applyFolderScope(model: model, layout: fullLayout, folderPath: nil)
        XCTAssertNil(restored.folderPath)
        XCTAssertEqual(restored.model.modules.count, model.modules.count)
        XCTAssertEqual(restored.model.moduleVessels.count, model.moduleVessels.count)
        XCTAssertEqual(restored.layout.modulePositions, fullLayout.modulePositions)
        XCTAssertEqual(restored.layout.filePositions, fullLayout.filePositions)
        XCTAssertEqual(restored.layout.functionPositions, fullLayout.functionPositions)
    }

    // MARK: - Test 5: Enclosing Type Clustering Inside File Cell

    func testFunctionsClusterByEnclosingTypeInsideFileCell() throws {
        let rev = String(repeating: "d", count: 40)
        let model = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.committedId(gitRevision: rev),
            sourceKind: .committed,
            gitRevision: rev,
            files: [
                "Sources/Billing.swift": """
                struct Invoice {
                    func total() -> Int { return 1 }
                    func tax() -> Int { return 2 }
                    func format() -> String { return "x" }
                }

                struct Receipt {
                    func printLine() -> String { return "y" }
                    func timestamp() -> Int { return 3 }
                    func footer() -> String { return "z" }
                }
                """
            ]
        )
        let layout = OrganismLayoutEngine.computeInitialLayout(model: model)
        let filePlacement = try XCTUnwrap(layout.filePositions["file:Sources/Billing.swift"])

        let invoiceFns = model.functions.filter { $0.enclosingType == "Invoice" }
        let receiptFns = model.functions.filter { $0.enclosingType == "Receipt" }
        XCTAssertEqual(invoiceFns.count, 3)
        XCTAssertEqual(receiptFns.count, 3)

        // All functions strictly inside file cell.
        for fn in model.functions {
            let p = try XCTUnwrap(layout.functionPositions[fn.id])
            XCTAssertLessThanOrEqual(
                p.position.distance(to: filePlacement.position) + p.radius,
                filePlacement.radius + 1e-6
            )
        }

        // Mean intra-type distance < mean inter-type distance.
        func meanDistance(_ a: [OrganismFunction], _ b: [OrganismFunction], sameSet: Bool) throws -> Double {
            var sum = 0.0
            var count = 0
            for i in 0..<a.count {
                let startJ = sameSet ? (i + 1) : 0
                for j in startJ..<b.count {
                    let pa = try XCTUnwrap(layout.functionPositions[a[i].id])
                    let pb = try XCTUnwrap(layout.functionPositions[b[j].id])
                    sum += pa.position.distance(to: pb.position)
                    count += 1
                }
            }
            return sum / Double(max(1, count))
        }

        let intraInvoice = try meanDistance(invoiceFns, invoiceFns, sameSet: true)
        let intraReceipt = try meanDistance(receiptFns, receiptFns, sameSet: true)
        let inter = try meanDistance(invoiceFns, receiptFns, sameSet: false)
        XCTAssertLessThan((intraInvoice + intraReceipt) * 0.5, inter)
    }

    func testOverloadedFunctionsDisambiguateWithoutLineNumbersAndMultilinePythonImports() throws {
        let rev = String(repeating: "e", count: 40)
        let baseFiles: [String: String] = [
            "Sources/Overload.swift": """
            struct Router {
                func route(_ path: String) -> Int { return 1 }
                func route(_ id: Int) -> Int { return 2 }
            }
            """,
            "app/runner.py": """
            from services import (
                billing,
                ledger,
            )

            def main():
                return 0
            """,
            "services/billing.py": "def charge():\n    return 1\n",
            "services/ledger.py": "def record():\n    return 2\n",
        ]
        let model1 = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.committedId(gitRevision: rev),
            sourceKind: .committed,
            gitRevision: rev,
            files: baseFiles
        )
        let routes = model1.functions.filter { $0.name == "route" }.sorted { $0.sourceLocation.line < $1.sourceLocation.line }
        XCTAssertEqual(routes.count, 2)
        XCTAssertEqual(routes[0].id, "fn:Sources|Sources/Overload.swift|Router|route")
        XCTAssertEqual(routes[1].id, "fn:Sources|Sources/Overload.swift|Router|route#2")

        // Leading comment shifts lines without changing overloaded function IDs.
        var shiftedFiles = baseFiles
        shiftedFiles["Sources/Overload.swift"] = "// comment\n" + (baseFiles["Sources/Overload.swift"] ?? "")
        let model2 = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.committedId(gitRevision: rev),
            sourceKind: .committed,
            gitRevision: rev,
            files: shiftedFiles
        )
        let shiftedRoutes = model2.functions.filter { $0.name == "route" }.sorted { $0.sourceLocation.line < $1.sourceLocation.line }
        XCTAssertEqual(shiftedRoutes.map(\.id), routes.map(\.id))
        XCTAssertEqual(shiftedRoutes[0].sourceLocation.line, routes[0].sourceLocation.line + 1)
        XCTAssertEqual(shiftedRoutes[1].sourceLocation.line, routes[1].sourceLocation.line + 1)

        // Multi-line Python `from services import (billing, ledger)` resolves both submodules.
        let pyTargets = Set(model1.fileDependencies.filter { $0.sourceFileId == "file:app/runner.py" }.map(\.targetFileId))
        XCTAssertEqual(pyTargets, ["file:services/billing.py", "file:services/ledger.py"])
    }
}
