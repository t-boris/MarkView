import XCTest
@testable import MarkViewCore

/// The rules of the Development view that need no app: which changes are shown, the 60-second activity rule, the
/// scope counts, the marks with their parents and the ghosts of removed elements.
final class DevelopmentSessionTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func change(_ path: String, _ status: DevelopmentStatus = .modified, _ fingerprint: String = "a") -> DevelopmentFileChange {
        DevelopmentFileChange(path: path, status: status, fingerprint: fingerprint)
    }

    private func element(_ id: String, _ parent: String?, _ path: String?, kind: String = "file") -> DevelopmentElement {
        DevelopmentElement(id: id, parent: parent, path: path, name: (path ?? id as String).components(separatedBy: "/").last ?? id, kind: kind)
    }

    private func state(_ status: DevelopmentStatus = .modified, active: Bool = false, behind: Bool = false) -> DevelopmentFileState {
        DevelopmentFileState(status: status, active: active, behind: behind)
    }

    /// A small Structure-like and Logical-like diagram: folders with files, and a component with no file origin.
    private var diagram: [DevelopmentElement] {
        [
            element("m:", nil, "", kind: "root"),
            element("m:src", "m:", "src", kind: "folder"),
            element("m:src/a.swift", "m:src", "src/a.swift"),
            element("m:src/b.swift", "m:src", "src/b.swift"),
            element("m:lib", "m:", "lib", kind: "folder"),
            element("m:lib/c.swift", "m:lib", "lib/c.swift"),
            element("l:c:core", nil, nil, kind: "component"),
            element("l:f:src/a.swift", "l:c:core", "src/a.swift"),
            element("x:network", nil, nil, kind: "external")
        ]
    }

    // MARK: Shown changes and counts

    func testOnlyChangesOfRepresentedFilesAreShown() {
        let changes = [change("src/a.swift"), change("notes.txt"), change("build/out.o")]
        let shown = DevelopmentSessionDiff.shown(changes, represented: ["src/a.swift", "src/b.swift"])
        XCTAssertEqual(shown.map(\.path), ["src/a.swift"])
        XCTAssertEqual(DevelopmentSessionDiff.shown([change("notes.txt")], represented: ["src/a.swift"]), [])
    }

    func testCountsSeparateTheScopeFromTheRestOfTheProject() {
        let shown = [change("src/a.swift"), change("src/deep/b.swift"), change("lib/c.swift")]
        XCTAssertEqual(DevelopmentSessionDiff.counts(shown, scope: .project), DevelopmentCounts(project: 3, inScope: 3))
        let folder = DevelopmentSessionDiff.counts(shown, scope: .folder("src"))
        XCTAssertEqual(folder.inScope, 2)
        XCTAssertEqual(folder.outside, 1)
        let files = DevelopmentSessionDiff.counts(shown, scope: .files(["lib/c.swift"]))
        XCTAssertEqual(files.inScope, 1)
        XCTAssertEqual(files.outside, 2)
        // A folder whose name only starts like another is not inside it.
        XCTAssertFalse(DevelopmentScope.folder("src").contains("src2/a.swift"))
    }

    func testAFolderScopeNamesFilesFromTheFolder() {
        XCTAssertEqual(DevelopmentScope.folder("src").local("src/deep/b.swift"), "deep/b.swift")
        XCTAssertEqual(DevelopmentScope.project.local("src/a.swift"), "src/a.swift")
        XCTAssertFalse(DevelopmentScope.project.isRestricted)
        XCTAssertTrue(DevelopmentScope.folder("src").isRestricted)
        XCTAssertTrue(DevelopmentScope.files([]).isRestricted)
    }

    // MARK: Activity

    func testAFileIsActiveForSixtySecondsAfterItsLastChange() {
        var activity = DevelopmentActivity()
        activity.observe([change("src/a.swift")], at: start)
        XCTAssertTrue(activity.isActive("src/a.swift", at: start.addingTimeInterval(59)))
        XCTAssertFalse(activity.isActive("src/a.swift", at: start.addingTimeInterval(60)))
        XCTAssertEqual(activity.nextQuietMoment(after: start), start.addingTimeInterval(60))
        XCTAssertNil(activity.nextQuietMoment(after: start.addingTimeInterval(61)))
    }

    func testSeeingTheSameContentAgainDoesNotRestartTheAnimation() {
        var activity = DevelopmentActivity()
        activity.observe([change("src/a.swift", .modified, "one")], at: start)
        activity.observe([change("src/a.swift", .modified, "one")], at: start.addingTimeInterval(50))
        XCTAssertFalse(activity.isActive("src/a.swift", at: start.addingTimeInterval(70)))
        XCTAssertEqual(activity.lastChange(of: "src/a.swift"), start)
    }

    func testANewChangeToAQuietFileRestartsTheAnimation() {
        var activity = DevelopmentActivity()
        activity.observe([change("src/a.swift", .modified, "one")], at: start)
        let later = start.addingTimeInterval(300)
        XCTAssertFalse(activity.isActive("src/a.swift", at: later))
        activity.observe([change("src/a.swift", .modified, "two")], at: later)
        XCTAssertTrue(activity.isActive("src/a.swift", at: later.addingTimeInterval(10)))
    }

    func testAFileThatMatchesTheBaselineAgainStopsAtOnce() {
        var activity = DevelopmentActivity()
        activity.observe([change("src/a.swift"), change("src/b.swift")], at: start)
        activity.observe([change("src/b.swift")], at: start.addingTimeInterval(5))
        XCTAssertFalse(activity.isActive("src/a.swift", at: start.addingTimeInterval(6)))
        XCTAssertNil(activity.lastChange(of: "src/a.swift"))
        XCTAssertTrue(activity.isActive("src/b.swift", at: start.addingTimeInterval(6)))
        // Differing again later is a new change.
        activity.observe([change("src/a.swift"), change("src/b.swift")], at: start.addingTimeInterval(200))
        XCTAssertEqual(activity.lastChange(of: "src/a.swift"), start.addingTimeInterval(200))
    }

    // MARK: Marks

    func testAnElementOfADifferingFileAndItsParentsAreMarkedAndTheRestIsNot() {
        let marks = DevelopmentMarks.presentation(
            current: diagram, files: ["src/a.swift": state(active: true)]).marks
        XCTAssertEqual(Set(marks.keys), ["m:", "m:src", "m:src/a.swift", "l:c:core", "l:f:src/a.swift"])
        XCTAssertEqual(marks["m:src/a.swift"]?.status, .modified)
        XCTAssertEqual(marks["m:src"]?.active, true)
        XCTAssertEqual(marks["l:c:core"]?.active, true, "a parent animates while a child changed lately")
        XCTAssertNil(marks["m:src/b.swift"], "an unchanged sibling is dimmed")
        XCTAssertNil(marks["m:lib"])
        XCTAssertNil(marks["x:network"], "an element with no file origin is dimmed")
    }

    func testNothingIsMarkedWhenNothingDiffers() {
        let shown = DevelopmentMarks.presentation(current: diagram, files: [:])
        XCTAssertTrue(shown.marks.isEmpty)
        XCTAssertTrue(shown.ghosts.isEmpty)
    }

    func testAParentCountsItsFilesOnceAndAnimatesOnlyWhileAChildIsActive() {
        let files = ["src/a.swift": state(active: false), "src/b.swift": state(.added, active: false, behind: true)]
        let marks = DevelopmentMarks.presentation(current: diagram, files: files).marks
        XCTAssertEqual(marks["m:src"]?.files, 2)
        XCTAssertEqual(marks["m:"]?.files, 2)
        XCTAssertEqual(marks["m:src"]?.active, false)
        XCTAssertEqual(marks["m:src"]?.behind, true)
        XCTAssertEqual(marks["m:src/b.swift"]?.status, .added)
        XCTAssertEqual(marks["m:src"]?.status, .modified)
    }

    func testAFolderThatAppearedWithOnlyNewFilesIsAdded() {
        var current = diagram
        current.append(element("m:new", "m:", "new", kind: "folder"))
        current.append(element("m:new/d.swift", "m:new", "new/d.swift"))
        let marks = DevelopmentMarks.presentation(
            current: current, files: ["new/d.swift": state(.added)]).marks
        XCTAssertEqual(marks["m:new"]?.status, .added)
        XCTAssertEqual(marks["m:"]?.status, .modified)
    }

    func testADependencyFollowsEitherOfItsEnds() {
        let marks = DevelopmentMarks.presentation(current: diagram, files: ["src/a.swift": state()]).marks
        XCTAssertTrue(DevelopmentMarks.isMarked(linkFrom: "m:lib/c.swift", to: "m:src/a.swift", marks: marks))
        XCTAssertTrue(DevelopmentMarks.isMarked(linkFrom: "m:src/a.swift", to: "m:lib/c.swift", marks: marks))
        XCTAssertFalse(DevelopmentMarks.isMarked(linkFrom: "m:lib/c.swift", to: "m:src/b.swift", marks: marks))
    }

    // MARK: Ghosts

    func testARemovedFileStaysAsAGhostUnderItsFolderAndMarksItsParents() {
        let current = diagram.filter { $0.path != "src/a.swift" }
        let shown = DevelopmentMarks.presentation(current: current, files: ["src/a.swift": state(.removed)])
        XCTAssertEqual(shown.ghosts.map(\.id), ["dev:ghost:file:src/a.swift"])
        XCTAssertEqual(shown.ghosts.first?.parent, "m:src", "under the box of its folder")
        XCTAssertEqual(shown.ghosts.first?.name, "a.swift")
        XCTAssertEqual(shown.marks["dev:ghost:file:src/a.swift"]?.status, .removed)
        XCTAssertNotNil(shown.marks["m:src"], "a parent is marked for an element removed inside it")
        XCTAssertNotNil(shown.marks["m:"])
        XCTAssertNil(shown.marks["m:lib"])
    }

    func testAGhostNeedsNoDiagramFromBeforeTheRemoval() {
        // A diagram first drawn after the file went has never had an element for it.
        let later = [element("l:", nil, "", kind: "root"), element("l:c:core", "l:", nil, kind: "component"),
                     element("l:f:src/b.swift", "l:c:core", "src/b.swift")]
        let shown = DevelopmentMarks.presentation(current: later, files: ["src/a.swift": state(.removed)])
        XCTAssertEqual(shown.ghosts.first?.parent, "l:c:core", "beside the other files of its folder")
        XCTAssertNotNil(shown.marks["l:c:core"])
    }

    func testARemovedFolderIsOneGhostWithItsFilesInside() {
        let current = diagram.filter { !($0.path ?? "").hasPrefix("lib") }
        let shown = DevelopmentMarks.presentation(
            current: current, files: ["lib/c.swift": state(.removed), "lib/deep/d.swift": state(.removed)])
        let folder = shown.ghosts.first { $0.path == "lib" }
        XCTAssertEqual(folder?.kind, "dir")
        XCTAssertEqual(folder?.parent, "m:")
        XCTAssertEqual(shown.ghosts.filter { $0.kind == "dir" }.count, 1, "one ghost for the highest folder that has nothing left")
        XCTAssertEqual(shown.ghosts.first { $0.path == "lib/c.swift" }?.parent, folder?.id)
        XCTAssertEqual(shown.ghosts.first { $0.path == "lib/deep/d.swift" }?.name, "deep/d.swift")
        XCTAssertEqual(shown.marks[folder?.id ?? ""]?.status, .removed)
        XCTAssertEqual(shown.marks[folder?.id ?? ""]?.files, 2)
    }

    func testAFolderThatStillHasFilesIsNoGhost() {
        // After a.swift is removed the diagram no longer draws "src" as a box of its own, but b.swift is still in it.
        let current = diagram.filter { $0.path != "src/a.swift" && $0.id != "m:src" }
            .map { $0.id == "m:src/b.swift" ? element("m:src/b.swift", "m:", "src/b.swift") : $0 }
        let shown = DevelopmentMarks.presentation(current: current, files: ["src/a.swift": state(.removed)])
        XCTAssertNil(shown.ghosts.first { $0.kind == "dir" }, "the folder still has a file: it was not removed")
        XCTAssertEqual(shown.ghosts.first?.parent, "m:", "kept beside the file that is left of its folder")
    }

    func testTheGhostOfARemovedFileHoldsThePartsItHad() {
        let current = diagram.filter { $0.path != "src/a.swift" }
        let shown = DevelopmentMarks.presentation(
            current: current, files: ["src/a.swift": state(.removed)],
            baselineParts: ["src/a.swift": [DevelopmentPart(name: "first()"), DevelopmentPart(name: "second()")]])
        let parts = shown.ghosts.filter { $0.kind == "entity" }
        XCTAssertEqual(parts.map(\.name), ["first()", "second()"])
        XCTAssertEqual(Set(parts.map(\.parent)), ["dev:ghost:file:src/a.swift"])
        XCTAssertEqual(shown.marks[parts[0].id]?.status, .removed)
    }

    func testAFunctionRemovedFromAFileThatStaysIsAGhostInsideThatFile() {
        // The ids of the parts of a file are positions: after "first()" is removed, "second()" has its id.
        let after = diagram + [
            DevelopmentElement(id: "l:e:src/a.swift#0", parent: "m:src/a.swift", path: "src/a.swift", name: "second()", kind: "entity")
        ]
        let shown = DevelopmentMarks.presentation(
            current: after, files: ["src/a.swift": state()],
            baselineParts: ["src/a.swift": [DevelopmentPart(name: "first()"), DevelopmentPart(name: "second()")]])
        XCTAssertEqual(shown.ghosts.map(\.name), ["first()"])
        XCTAssertEqual(shown.ghosts.first?.parent, "m:src/a.swift")
        XCTAssertEqual(shown.marks[shown.ghosts.first?.id ?? ""]?.status, .removed)
        XCTAssertEqual(shown.marks["l:e:src/a.swift#0"]?.status, .modified)
    }

    func testAnElementThatLeftTheDiagramForAnotherReasonIsNoGhost() {
        // The X-Ray was analysed again and no longer draws b.swift, which did not change.
        let current = diagram.filter { $0.path != "src/b.swift" }
        let shown = DevelopmentMarks.presentation(current: current, files: ["src/a.swift": state()])
        XCTAssertTrue(shown.ghosts.isEmpty)
    }

    func testAFileStillDrawnAfterItWasRemovedIsMarkedRemovedInPlace() {
        // The diagram has not been analysed again yet: the removed file is still one of its elements.
        let shown = DevelopmentMarks.presentation(current: diagram, files: ["src/a.swift": state(.removed)])
        XCTAssertTrue(shown.ghosts.isEmpty)
        XCTAssertEqual(shown.marks["m:src/a.swift"]?.status, .removed)
    }
}
