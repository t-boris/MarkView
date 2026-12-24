import Foundation
import XCTest
@testable import MarkViewCore

extension OrganismModelAndLayoutTests {
    // MARK: - Test 1: Multi-Language Zero-Setup Model Build (Go, Python, Swift + Unparsed + Extra Languages)

    func testMultiLanguageModelBuildGoPythonSwiftAndUnparsedFiles() throws {
        try assertGoRepositoryModel()
        try assertPythonRepositoryModel()
        let swiftCommit = try assertSwiftRepositoryModel()
        try assertRegexRecognizedLanguages(commit: swiftCommit)
    }

    private func committedRepo(name: String, sources: [String: String], message: String) throws -> (url: URL, commit: String) {
        let repo = try makeTempGitRepo(name: name)
        for (path, content) in sources {
            try writeRepoFile(path, content: content, in: repo)
        }
        return (repo, try commitAll(message, in: repo))
    }

    private func assertGoRepositoryModel() throws {
        // 1. Go repository
        let repo = try makeTempGitRepo(name: "go")
        for (path, content) in Self.goSources {
            try writeRepoFile(path, content: content, in: repo)
        }
        try writeRepoData("assets/icon.bin", data: Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01, 0x02]), in: repo)
        let goCommit = try commitAll("Initial Go repo", in: repo)

        XCTAssertTrue(OrganismSnapshotIdentity.isValidCommitHash(goCommit))
        let goHints = [OrganismExternalEntryHint(name: "Checkout Flow", filePath: "pkg/billing/engine.go", line: 6)]
        let goModel = try OrganismModelBuilder.buildFromGitRevision(
            repoRoot: repo,
            gitRevision: goCommit,
            processEntryHints: goHints
        )

        try assertGoFiles(goModel, commit: goCommit)
        try assertGoEntryPoints(goModel)
        try assertGoDependencies(goModel)
        try assertGoLanguageReports(goModel)
        try assertGoModuleEntryPoints(goModel)
    }

    private func assertGoFiles(_ goModel: OrganismProgramModel, commit goCommit: String) throws {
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
    }

    private func assertGoEntryPoints(_ goModel: OrganismProgramModel) throws {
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
    }

    private func assertGoDependencies(_ goModel: OrganismProgramModel) throws {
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
    }

    private func assertGoLanguageReports(_ goModel: OrganismProgramModel) throws {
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
    }

    private func assertGoModuleEntryPoints(_ goModel: OrganismProgramModel) throws {
        let goMain = try XCTUnwrap(goModel.functions.first { $0.name == "main" })
        let goHandler = try XCTUnwrap(goModel.functions.first { $0.name == "HandlePayment" })

        // Module entry points include programEntry, handler, and processWorkflow.
        let cmdModule = try XCTUnwrap(goModel.modules.first { $0.id == "mod:cmd/app" })
        XCTAssertTrue(cmdModule.entryPoints.contains { $0.kind == "programEntry" && $0.functionId == goMain.id })
        let httpModule = try XCTUnwrap(goModel.modules.first { $0.id == "mod:pkg/httpapi" })
        XCTAssertTrue(httpModule.entryPoints.contains { $0.kind == "handler" && $0.functionId == goHandler.id })
        let billingModule = try XCTUnwrap(goModel.modules.first { $0.id == "mod:pkg/billing" })
        XCTAssertTrue(billingModule.entryPoints.contains { $0.kind == "processWorkflow" && $0.name == "Checkout Flow" })
    }

    private func assertPythonRepositoryModel() throws {
        // 2. Python repository
        let repo = try committedRepo(name: "python", sources: Self.pythonSources, message: "Initial Python repo")

        let pyModel = try OrganismModelBuilder.buildFromGitRevision(repoRoot: repo.url, gitRevision: repo.commit)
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
    }

    private func assertSwiftRepositoryModel() throws -> String {
        // 3. Swift repository
        let repo = try committedRepo(name: "swift", sources: Self.swiftSources, message: "Initial Swift repo")

        let swiftModel = try OrganismModelBuilder.buildFromGitRevision(repoRoot: repo.url, gitRevision: repo.commit)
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

        return repo.commit
    }

    private func assertRegexRecognizedLanguages(commit: String) throws {
        // 4. Extra X-Ray regex-recognized languages reach .filesAndFunctions
        let extraModel = OrganismModelBuilder.buildFromFiles(
            snapshotId: "commit:\(commit)",
            sourceKind: .committed,
            gitRevision: commit,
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
}

extension OrganismModelAndLayoutTests {
    /// A Go program with a billing engine, an HTTP handler and two files no parser reads.
    private static let goSources: [String: String] = [
        "go.mod": "module example.com/payments\n\ngo 1.22\n",
        "cmd/app/main.go": """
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
        "pkg/billing/engine.go": """
        package billing

        type BillingEngine struct{}

        func (b *BillingEngine) Charge(amount int) int {
            return amount
        }

        func (b *BillingEngine) Refund(amount int) int {
            return -amount
        }
        """,
        "pkg/httpapi/handler.go": """
        package httpapi

        import "example.com/payments/pkg/billing"

        func HandlePayment(engine *billing.BillingEngine) int {
            return engine.Charge(50)
        }
        """,
        "extra/notes.custom": "line 1\nline 2\nline 3\nline 4\n",
        "extra/helper.zig": "pub fn add(a: i32, b: i32) i32 {\n    return a + b;\n}\n",
    ]

    /// A Python program that calls a billing service.
    private static let pythonSources: [String: String] = [
        "app/main.py": """
        from services.billing import BillingEngine

        def main():
            engine = BillingEngine()
            return engine.charge(42)

        if __name__ == "__main__":
            main()
        """,
        "services/billing.py": """
        class BillingEngine:
            def charge(self, amount: int) -> int:
                return amount

            def audit(self) -> str:
                return "ok"
        """,
        "docs/notes.custom": "readme note\n",
    ]

    /// A Swift program that calls a billing engine.
    private static let swiftSources: [String: String] = [
        "Sources/App/AppMain.swift": """
        @main
        struct PaymentApp {
            static func main() {
                let engine = BillingEngine()
                _ = engine.charge(amount: 99)
            }
        }
        """,
        "Sources/Billing/BillingEngine.swift": """
        struct BillingEngine {
            func charge(amount: Int) -> Int {
                return amount
            }

            func refund(amount: Int) -> Int {
                return -amount
            }
        }
        """,
        "Sources/Extra/raw.custom": "unparsed swift sibling\nsecond line\n",
    ]
}
