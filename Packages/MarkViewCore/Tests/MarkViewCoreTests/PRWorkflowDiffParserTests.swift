import XCTest
@testable import MarkViewCore

extension PRWorkflowDirectAnalyzerTests {
    // MARK: - 1. UnifiedDiffParser Tests

    func testUnifiedDiffParserHandlesReplacementsInsertionsDeletionsAndMultipleHunks() {
        let diff = PRDiffFixtures.unifiedDiffParserHandlesReplacementsInsertionsDeletionsAndMultipleHunks

        let files = UnifiedDiffParser.parse(diff)
        XCTAssertEqual(files.count, 1)
        let file = files[0]
        XCTAssertEqual(file.oldPath, "Sources/Pricing.swift")
        XCTAssertEqual(file.newPath, "Sources/Pricing.swift")
        XCTAssertEqual(file.path, "Sources/Pricing.swift")
        XCTAssertFalse(file.isAdded)
        XCTAssertFalse(file.isDeleted)
        XCTAssertFalse(file.isRenamed)
        XCTAssertEqual(file.hunks.count, 3)

        // Hunk 1: replacement of base line 3 with head lines 3...4
        let hunk1 = file.hunks[0]
        XCTAssertEqual(hunk1.oldStart, 2)
        XCTAssertEqual(hunk1.oldCount, 5)
        XCTAssertEqual(hunk1.newStart, 2)
        XCTAssertEqual(hunk1.newCount, 6)
        XCTAssertEqual(hunk1.changeBlocks.count, 1)
        let repBlock = hunk1.changeBlocks[0]
        XCTAssertEqual(repBlock.deletedBaseLines, 3...3)
        XCTAssertEqual(repBlock.addedHeadLines, 3...4)
        XCTAssertEqual(repBlock.prevOldLine, 2)
        XCTAssertEqual(repBlock.nextOldLine, 4)
        XCTAssertEqual(repBlock.prevNewLine, 2)
        XCTAssertEqual(repBlock.nextNewLine, 5)

        // Hunk 2: pure insertion between base line 14 and base line 15
        let hunk2 = file.hunks[1]
        XCTAssertEqual(hunk2.changeBlocks.count, 1)
        let insBlock = hunk2.changeBlocks[0]
        XCTAssertNil(insBlock.deletedBaseLines)
        XCTAssertEqual(insBlock.addedHeadLines, 16...17)
        XCTAssertEqual(insBlock.prevOldLine, 14)
        XCTAssertEqual(insBlock.nextOldLine, 15)
        XCTAssertTrue(insBlock.overlapsBaseRange(10...20))
        XCTAssertFalse(insBlock.overlapsBaseRange(10...14))
        XCTAssertFalse(insBlock.overlapsBaseRange(15...20))

        // Hunk 3: pure deletion of base lines 26...27 leaving head 28 followed by head 29
        let hunk3 = file.hunks[2]
        XCTAssertEqual(hunk3.changeBlocks.count, 1)
        let delBlock = hunk3.changeBlocks[0]
        XCTAssertEqual(delBlock.deletedBaseLines, 26...27)
        XCTAssertNil(delBlock.addedHeadLines)
        XCTAssertEqual(delBlock.prevOldLine, 25)
        XCTAssertEqual(delBlock.nextOldLine, 28)
        XCTAssertEqual(delBlock.prevNewLine, 28)
        XCTAssertEqual(delBlock.nextNewLine, 29)
        XCTAssertTrue(delBlock.overlapsHeadRange(25...32))
        XCTAssertFalse(delBlock.overlapsHeadRange(29...35))
        XCTAssertFalse(delBlock.overlapsHeadRange(20...28))
    }

    func testUnifiedDiffParserHandlesAddedDeletedRenamedQuotedAndNoNewlineFiles() {
        let diff = PRDiffFixtures.unifiedDiffParserHandlesAddedDeletedRenamedQuotedAndNoNewlineFiles

        let files = UnifiedDiffParser.parse(diff)
        XCTAssertEqual(files.count, 4)

        // Added file
        XCTAssertTrue(files[0].isAdded)
        XCTAssertFalse(files[0].isDeleted)
        XCTAssertNil(files[0].oldPath)
        XCTAssertEqual(files[0].newPath, "Sources/Added.swift")
        XCTAssertEqual(files[0].hunks[0].changeBlocks.count, 1)
        let addedBlock = files[0].hunks[0].changeBlocks[0]
        XCTAssertNil(addedBlock.deletedBaseLines)
        XCTAssertEqual(addedBlock.addedHeadLines, 1...3)
        XCTAssertEqual(addedBlock.prevOldLine, 0)
        XCTAssertEqual(addedBlock.nextOldLine, 1)

        // Deleted file
        XCTAssertTrue(files[1].isDeleted)
        XCTAssertFalse(files[1].isAdded)
        XCTAssertEqual(files[1].oldPath, "Sources/Deleted.swift")
        XCTAssertNil(files[1].newPath)
        XCTAssertEqual(files[1].path, "Sources/Deleted.swift")
        let deletedBlock = files[1].hunks[0].changeBlocks[0]
        XCTAssertEqual(deletedBlock.deletedBaseLines, 1...2)
        XCTAssertNil(deletedBlock.addedHeadLines)
        XCTAssertEqual(deletedBlock.prevNewLine, 0)
        XCTAssertEqual(deletedBlock.nextNewLine, 1)

        // Renamed file with "\ No newline at end of file" keeping replacement as one block
        XCTAssertTrue(files[2].isRenamed)
        XCTAssertEqual(files[2].oldPath, "Sources/OldName.swift")
        XCTAssertEqual(files[2].newPath, "Sources/NewName.swift")
        XCTAssertEqual(files[2].hunks[0].changeBlocks.count, 1)
        let renameBlock = files[2].hunks[0].changeBlocks[0]
        XCTAssertEqual(renameBlock.deletedBaseLines, 2...2)
        XCTAssertEqual(renameBlock.addedHeadLines, 2...2)

        // Quoted UTF-8 path and omitted counts (@@ -1 +1 @@)
        XCTAssertEqual(files[3].oldPath, "Sources/café file.swift")
        XCTAssertEqual(files[3].newPath, "Sources/café file.swift")
        XCTAssertEqual(files[3].hunks[0].oldCount, 1)
        XCTAssertEqual(files[3].hunks[0].newCount, 1)
    }

    func testUnifiedDiffParserHandlesZeroContextHunksAndDashPrefixLines() {
        let diff = PRDiffFixtures.unifiedDiffParserHandlesZeroContextHunksAndDashPrefixLines

        let files = UnifiedDiffParser.parse(diff)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(files[0].hunks.count, 2)

        let zeroOldBlock = files[0].hunks[0].changeBlocks[0]
        XCTAssertEqual(zeroOldBlock.prevOldLine, 14)
        XCTAssertEqual(zeroOldBlock.nextOldLine, 15)
        XCTAssertEqual(zeroOldBlock.addedHeadLines, 15...16)
        XCTAssertTrue(zeroOldBlock.overlapsBaseRange(10...20))
        XCTAssertFalse(zeroOldBlock.overlapsBaseRange(10...14))
        XCTAssertFalse(zeroOldBlock.overlapsBaseRange(15...20))

        let zeroNewBlock = files[0].hunks[1].changeBlocks[0]
        XCTAssertEqual(zeroNewBlock.deletedBaseLines, 20...21)
        XCTAssertEqual(zeroNewBlock.prevNewLine, 22)
        XCTAssertEqual(zeroNewBlock.nextNewLine, 23)
        XCTAssertTrue(zeroNewBlock.overlapsHeadRange(18...25))
        XCTAssertFalse(zeroNewBlock.overlapsHeadRange(18...22))
    }
}
