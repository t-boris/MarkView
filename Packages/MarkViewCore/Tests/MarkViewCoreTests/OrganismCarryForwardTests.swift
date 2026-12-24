import Foundation
import XCTest
@testable import MarkViewCore

/// One language's run through the carry-forward contract: the first commit and each change made after it.
struct CarryForwardCase {
    struct Addition {
        let path: String
        let snippet: String?
        let fullContent: String?
        let expectedName: String
    }

    struct NewModule {
        let files: [String: String]
        let id: String
        let dependsOn: String
    }

    struct Rename {
        let from: String
        let to: String
    }

    let languageName: String
    let initialFiles: [String: String]
    let commentTargetPath: String
    let leadingComment: String
    let addition: Addition
    let newModule: NewModule
    let rename: Rename
}

/// A committed state of the repository under test with the layout it was given.
private struct CarriedRevision {
    let commit: String
    let model: OrganismProgramModel
    let layout: OrganismLayoutSnapshot
}

extension OrganismModelAndLayoutTests {
    // MARK: - Test 3: Spatial Persistence & Cross-Revision Carry-Forward Across Go, Python, and Swift

    func testPersistenceAndCarryForwardAcrossGoPythonAndSwift() throws {
        // Run the full REQ-003 carry-forward contract across Go, Python, and Swift repositories.
        try verifyLanguageCarryForward(Self.goCarryForward)
        try verifyLanguageCarryForward(Self.pythonCarryForward)
        try verifyLanguageCarryForward(Self.swiftCarryForward)
    }

    private func verifyLanguageCarryForward(_ scenario: CarryForwardCase) throws {
        let repo = try makeTempGitRepo(name: "carry-\(scenario.languageName)")
        let initial = try commitInitialRevision(of: scenario, in: repo)
        let persisted = try assertPersistence(of: initial, languageName: scenario.languageName, in: repo)
        let commented = try assertCommentKeepsGeometry(scenario, after: persisted, in: repo)
        let added = try assertAddedFunctionPlacement(scenario, after: commented, in: repo)
        let grown = try assertNewModulePlacement(scenario, after: added, in: repo)
        try assertRenameKeepsPosition(scenario, after: grown, in: repo)
    }

    private func commitInitialRevision(of scenario: CarryForwardCase, in repo: URL) throws -> CarriedRevision {
        let languageName = scenario.languageName
        for (path, content) in scenario.initialFiles {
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
        return CarriedRevision(commit: commit1, model: model1, layout: layout1a)
    }

    /// Saves the first layout with a moved camera and returns the revision as it reopens from disk.
    private func assertPersistence(of initial: CarriedRevision, languageName: String, in repo: URL) throws -> CarriedRevision {
        let (model1, layout1a) = (initial.model, initial.layout)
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
        return CarriedRevision(commit: initial.commit, model: model1, layout: reopened.layout)
    }

    private func assertCommentKeepsGeometry(
        _ scenario: CarryForwardCase, after first: CarriedRevision, in repo: URL
    ) throws -> (revision: CarriedRevision, source: String) {
        let languageName = scenario.languageName
        let commentTargetPath = scenario.commentTargetPath
        let customCamera = first.layout.camera
        // (a) Add leading comment -> source lines shift by +1, geometry is 100% identical!
        let originalTarget = try XCTUnwrap(scenario.initialFiles[commentTargetPath])
        let commentedTarget = scenario.leadingComment + originalTarget
        try writeRepoFile(commentTargetPath, content: commentedTarget, in: repo)
        let commit2 = try commitAll("Add leading comment", in: repo)
        let model2 = try OrganismModelBuilder.buildFromGitRevision(repoRoot: repo, gitRevision: commit2)

        for fn1 in first.model.functions where fn1.filePath == commentTargetPath {
            let fn2 = try XCTUnwrap(model2.functions.first { $0.id == fn1.id })
            XCTAssertEqual(fn2.sourceLocation.line, fn1.sourceLocation.line + 1, "\(languageName): line shifted +1")
        }

        let layout2 = OrganismLayoutEngine.carryForwardLayout(
            newModel: model2,
            previousLayout: first.layout,
            previousModel: first.model
        )
        XCTAssertEqual(layout2.modulePositions, first.layout.modulePositions, "\(languageName): comment preserves modules")
        XCTAssertEqual(layout2.filePositions, first.layout.filePositions, "\(languageName): comment preserves files")
        XCTAssertEqual(layout2.functionPositions, first.layout.functionPositions, "\(languageName): comment preserves functions")
        XCTAssertEqual(layout2.camera, customCamera, "\(languageName): comment preserves camera")
        return (CarriedRevision(commit: commit2, model: model2, layout: layout2), commentedTarget)
    }

    private func assertAddedFunctionPlacement(
        _ scenario: CarryForwardCase, after commented: (revision: CarriedRevision, source: String), in repo: URL
    ) throws -> CarriedRevision {
        let languageName = scenario.languageName
        // (b) Add a function -> placed inside its existing file cell, all other positions preserved!
        let withNewFunction: String
        if let full = scenario.addition.fullContent {
            withNewFunction = full
        } else {
            withNewFunction = commented.source + (scenario.addition.snippet ?? "")
        }
        try writeRepoFile(scenario.addition.path, content: withNewFunction, in: repo)
        let commit3 = try commitAll("Add function", in: repo)
        let model3 = try OrganismModelBuilder.buildFromGitRevision(repoRoot: repo, gitRevision: commit3)
        let layout3 = OrganismLayoutEngine.carryForwardLayout(
            newModel: model3,
            previousLayout: commented.revision.layout,
            previousModel: commented.revision.model
        )

        XCTAssertEqual(layout3.modulePositions, commented.revision.layout.modulePositions, "\(languageName): adding fn preserves modules")
        XCTAssertEqual(layout3.filePositions, commented.revision.layout.filePositions, "\(languageName): adding fn preserves files")
        for (oldFnId, oldPlacement) in commented.revision.layout.functionPositions {
            XCTAssertEqual(layout3.functionPositions[oldFnId], oldPlacement, "\(languageName): existing fn \(oldFnId) stays put")
        }

        let addedFn = try XCTUnwrap(model3.functions.first { $0.name == scenario.addition.expectedName })
        let addedFnPlacement = try XCTUnwrap(layout3.functionPositions[addedFn.id])
        let parentFilePlacement = try XCTUnwrap(layout3.filePositions[addedFn.fileId])
        XCTAssertLessThanOrEqual(
            addedFnPlacement.position.distance(to: parentFilePlacement.position) + addedFnPlacement.radius,
            parentFilePlacement.radius + 1e-6,
            "\(languageName): new function must lie inside its existing file cell"
        )
        return CarriedRevision(commit: commit3, model: model3, layout: layout3)
    }

    private func assertNewModulePlacement(
        _ scenario: CarryForwardCase, after added: CarriedRevision, in repo: URL
    ) throws -> CarriedRevision {
        let languageName = scenario.languageName
        // (c) Add a new module depending on an existing module -> free collision-free position near dependency, existing modules unmoved!
        for (path, content) in scenario.newModule.files {
            try writeRepoFile(path, content: content, in: repo)
        }
        let commit4 = try commitAll("Add new dependent module", in: repo)
        let model4 = try OrganismModelBuilder.buildFromGitRevision(repoRoot: repo, gitRevision: commit4)
        let layout4 = OrganismLayoutEngine.carryForwardLayout(
            newModel: model4,
            previousLayout: added.layout,
            previousModel: added.model
        )

        for (oldModId, oldPlacement) in added.layout.modulePositions {
            XCTAssertEqual(layout4.modulePositions[oldModId], oldPlacement, "\(languageName): existing module \(oldModId) stays put")
        }
        let newModPlacement = try XCTUnwrap(layout4.modulePositions[scenario.newModule.id])
        let depModPlacement = try XCTUnwrap(layout4.modulePositions[scenario.newModule.dependsOn])
        for (otherId, otherPlacement) in added.layout.modulePositions {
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
        return CarriedRevision(commit: commit4, model: model4, layout: layout4)
    }

    private func assertRenameKeepsPosition(
        _ scenario: CarryForwardCase, after grown: CarriedRevision, in repo: URL
    ) throws {
        let languageName = scenario.languageName
        // (d) Git rename (`git mv`) preserves file's exact position!
        try runGit(["mv", scenario.rename.from, scenario.rename.to], in: repo)
        let commit5 = try commitAll("Rename file via git mv", in: repo)
        let renames = OrganismModelBuilder.detectGitRenames(repoRoot: repo, fromCommit: grown.commit, toCommit: commit5)
        XCTAssertEqual(renames[scenario.rename.from], scenario.rename.to, "\(languageName): git diff must report rename")

        let model5 = try OrganismModelBuilder.buildFromGitRevision(repoRoot: repo, gitRevision: commit5)
        let layout5 = OrganismLayoutEngine.carryForwardLayout(
            newModel: model5,
            previousLayout: grown.layout,
            previousModel: grown.model,
            gitRenames: renames
        )
        let oldFilePos = try XCTUnwrap(grown.layout.filePositions["file:\(scenario.rename.from)"])
        let renamedFilePos = try XCTUnwrap(layout5.filePositions["file:\(scenario.rename.to)"])
        XCTAssertEqual(renamedFilePos, oldFilePos, "\(languageName): git mv must preserve exact file position")
        XCTAssertNil(layout5.filePositions["file:\(scenario.rename.from)"])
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

        try assertSplitModuleIsNotInherited(modelA: modelA, layoutA: layoutA)
        try assertConflictingRenamesAreRejected(modelA: modelA, layoutA: layoutA)
    }

    private func assertSplitModuleIsNotInherited(modelA: OrganismProgramModel, layoutA: OrganismLayoutSnapshot) throws {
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
    }

    private func assertConflictingRenamesAreRejected(modelA: OrganismProgramModel, layoutA: OrganismLayoutSnapshot) throws {
        let rev2 = String(repeating: "b", count: 40)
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
}

extension OrganismModelAndLayoutTests {
    private static let goCarryForward = CarryForwardCase(
        languageName: "go",
        initialFiles: [
            "go.mod": "module example.com/shop\n\ngo 1.22\n",
            "cmd/app/main.go": "package main\n\nimport \"example.com/shop/pkg/billing\"\n\nfunc main() {\n\t_ = billing.Charge(1)\n}\n",
            "pkg/billing/engine.go": "package billing\n\ntype Engine struct{}\n\nfunc Charge(amount int) int {\n\treturn amount\n}\n\nfunc (e *Engine) Audit() int {\n\treturn 1\n}\n",
            "pkg/unrelated/util.go": "package unrelated\n\nfunc Helper() int {\n\treturn 0\n}\n",
        ],
        commentTargetPath: "pkg/billing/engine.go",
        leadingComment: "// leading comment added for REQ-003\n",
        addition: .init(path: "pkg/billing/engine.go", snippet: "\nfunc (e *Engine) Capture() int {\n\treturn 2\n}\n", fullContent: nil, expectedName: "Capture"),
        newModule: .init(files: [
            "pkg/receipts/printer.go": "package receipts\n\nimport \"example.com/shop/pkg/billing\"\n\nfunc Print() int {\n\treturn billing.Charge(5)\n}\n",
        ], id: "mod:pkg/receipts", dependsOn: "mod:pkg/billing"),
        rename: .init(from: "pkg/unrelated/util.go", to: "pkg/unrelated/util_renamed.go")
    )

    private static let pythonCarryForward = CarryForwardCase(
        languageName: "python",
        initialFiles: [
            "app/main.py": "from services.billing import BillingEngine\n\ndef main():\n    return BillingEngine().charge(1)\n",
            "services/billing.py": "class BillingEngine:\n    def charge(self, amount: int) -> int:\n        return amount\n\n    def audit(self) -> int:\n        return 1\n",
            "unrelated/util.py": "def helper() -> int:\n    return 0\n",
        ],
        commentTargetPath: "services/billing.py",
        leadingComment: "# leading comment added for REQ-003\n",
        addition: .init(path: "services/billing.py", snippet: "\n    def capture(self) -> int:\n        return 2\n", fullContent: nil, expectedName: "capture"),
        newModule: .init(files: [
            "receipts/printer.py": "from services.billing import BillingEngine\n\ndef print_receipt():\n    return BillingEngine().charge(5)\n",
        ], id: "mod:receipts", dependsOn: "mod:services"),
        rename: .init(from: "unrelated/util.py", to: "unrelated/util_renamed.py")
    )

    private static let swiftCarryForward = CarryForwardCase(
        languageName: "swift",
        initialFiles: [
            "Sources/App/Main.swift": "@main\nstruct ShopApp {\n    static func main() {\n        let engine = BillingEngine()\n        _ = engine.charge(amount: 1)\n    }\n}\n",
            "Sources/Billing/BillingEngine.swift": "struct BillingEngine {\n    func charge(amount: Int) -> Int {\n        return amount\n    }\n\n    func audit() -> Int {\n        return 1\n    }\n}\n",
            "Sources/Unrelated/Util.swift": "struct UtilHelper {\n    func help() -> Int { return 0 }\n}\n",
        ],
        commentTargetPath: "Sources/Billing/BillingEngine.swift",
        leadingComment: "// leading comment added for REQ-003\n",
        addition: .init(path: "Sources/Billing/BillingEngine.swift", snippet: nil, fullContent: """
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
        """, expectedName: "capture"),
        newModule: .init(files: [
            "Sources/Receipts/ReceiptPrinter.swift": "struct ReceiptPrinter {\n    func render() -> Int {\n        return BillingEngine().charge(amount: 5)\n    }\n}\n",
        ], id: "mod:Sources/Receipts", dependsOn: "mod:Sources/Billing"),
        rename: .init(from: "Sources/Unrelated/Util.swift", to: "Sources/Unrelated/UtilRenamed.swift")
    )
}
