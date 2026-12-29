import Combine
import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Behaviour of the shipping `TabsController` on real temporary files: opening, editing, saving, closing with the questions answered by a
/// script, Close Documents, the reload of files that changed on disk, the follow of moved files, and what redraws what (`AR-14` step 5,
/// `AR-15`). Nothing here shows a dialog or a window.
enum TabsControllerChecks {
    static func check(_ condition: Bool, _ message: String, line: UInt = #line) {
        XCTAssertTrue(condition, message, line: line)
    }

    /// A folder of its own for one check, removed afterwards.
    static func folder(_ body: (URL) async throws -> Void) async rethrows {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tabs-controller-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer {
            _ = try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            try? FileManager.default.removeItem(at: url)
        }
        try await body(url)
    }

    /// The person, as a script: the questions of the tabs are told apart by their buttons, as the person sees them, and answered from the
    /// lists below (no answer left means Cancel / "no").
    @MainActor
    final class Script: UserPrompts {
        var answers: [UnsavedChangesAnswer] = []
        var asked: [String] = []
        var failedSaves: [String] = []
        var offered: [String] = []
        /// The answers to "Save or Cancel" before an AI job reads the disk (true saves), and what was asked.
        var confirmations: [Bool] = []
        var confirmed: [String] = []

        func ask(_ prompt: UserPrompt) -> Int? {
            switch prompt.buttons {
            case ["Save", "Don't Save", "Cancel"]:
                return answerUnsaved(prompt)
            case ["Save", "Cancel"]:
                confirmed.append(prompt.title)
                return (confirmations.isEmpty ? false : confirmations.removeFirst()) ? 0 : 1
            case []:
                failedSaves.append(String(prompt.title.dropFirst("Couldn't save ".count)))
                return 0
            case ["OK", "Open in Default App"]:
                offered.append(prompt.title)
                return 0
            default:
                preconditionFailure("an unexpected question: \(prompt)")
            }
        }

        private func answerUnsaved(_ prompt: UserPrompt) -> Int {
        asked.append(prompt.title)
        switch answers.isEmpty ? .cancel : answers.removeFirst() {
        case .save: return 0
        case .discard: return 1
        case .cancel: return 2
        }
        }
    }

    static func run() async {
        await openEditSaveReload()
        await closeAsksAboutUnsavedChanges()
        await closeDocuments()
        await closeBrowser()
        await closeFolderQuestionAndFailedSave()
        await followMovedFiles()
        await reloadFilesChangedOnDisk()
        await openFilesAreWatchedWhileTheWindowIsOnScreen()
        await sideTableFollowsTheTabs()
        await whatRedrawsWhat()
        await closeTabsUnderTrashedFolder()
        await closingASessionTabIsTheWindowsToFinish()
        await tabKindsOpenWithoutTextLoad()
        await xrayTabsAndOpenText()
        await githubTabsAndSavingBeforeAJobReadsTheDisk()
        await aStepShowsTheNextFileInTheTabItLeaves()
    }
}

extension EditorHostTests {
    func testTabsControllerLifecycle() async { await TabsControllerChecks.run() }
}
