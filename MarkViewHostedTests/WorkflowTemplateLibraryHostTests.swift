import CoreGraphics
import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor func testWorkflowTemplateLibraryLifecycle() async {
        let library = WorkflowTemplateLibraryChecks()
        await library.changes()
        await library.replacing()
        await library.closing()
    }
}

/// The library the app's views use, over temporary template folders.
@MainActor private struct WorkflowTemplateLibraryChecks {
    private func check(_ condition: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(condition, message, file: file, line: line)
    }

    func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return condition()
    }

    func makeLibrary() -> (WorkflowTemplateLibrary, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mv-template-library-\(UUID().uuidString)", isDirectory: true)
        return (WorkflowTemplateLibrary(store: WorkflowTemplateStore(folder: folder)), folder)
    }

    func changes() async {
        print("-- save, choose, delete")
        let (library, folder) = makeLibrary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let workflow = WorkflowFlow.kanban.applied(to: .standard)

        var saved: [String] = []
        library.startSave(name: "Kanban", note: "n", workflow: workflow, replacing: nil) { result in
            if case .success(let template) = result { saved.append(template.id) }
        }
        check(library.templates.isEmpty, "a save returns at once, before the folder is written")
        check(await waitUntil { saved == ["kanban"] }, "the answer comes with the template")
        check(library.templates.map(\.id) == ["kanban"] && library.loaded, "and the list was read again before it came")

        var chosen: [String?] = []
        library.startSetDefault("kanban") { chosen.append($0) }
        check(await waitUntil { chosen.count == 1 } && chosen == [nil] && library.listing.defaultID == "kanban", "the template for new projects is chosen and the list shows it")
        library.startSetDefault("nothing-here") { chosen.append($0) }
        check(await waitUntil { chosen.count == 2 } && chosen[1] != nil && library.listing.defaultID == "kanban", "a template that is not there is refused with a reason that a person reads")
        await deleting(from: library)
    }

    private func deleting(from library: WorkflowTemplateLibrary) async {
        var deleted: [String?] = []
        library.startDelete("kanban") { deleted.append($0) }
        check(await waitUntil { deleted.count == 1 } && deleted == [nil] && library.templates.isEmpty && library.listing.defaultID == nil,
              "a deleted template leaves the list, and the choice for new projects goes with it")
        library.startDelete("kanban") { deleted.append($0) }
        check(await waitUntil { deleted.count == 2 } && deleted[1] != nil, "deleting what is gone says why")
    }

    func replacing() async {
        print("-- a change asked for while one is under way")
        let (library, folder) = makeLibrary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let workflow = WorkflowFlow.kanban.applied(to: .standard)
        var answers: [String] = []
        library.startSave(name: "First", note: "", workflow: workflow, replacing: nil) { result in
            if case .success(let template) = result { answers.append(template.name) }
        }
        library.startSave(name: "Second", note: "", workflow: workflow, replacing: nil) { result in
            if case .success(let template) = result { answers.append(template.name) }
        }
        check(await waitUntil { !answers.isEmpty }, "the later save is answered")
        try? await Task.sleep(nanoseconds: 300_000_000)
        check(answers == ["Second"], "the answer of the replaced save is dropped: it is not shown after the newer one")
        check(await waitUntil { Set(library.templates.map(\.name)) == ["First", "Second"] }, "the file the replaced save had started still lands whole, and the list shows both")
    }

    func closing() async {
        print("-- the library goes away")
        var answers = 0
        do {
            let (library, folder) = makeLibrary()
            defer { try? FileManager.default.removeItem(at: folder) }
            library.startSave(name: "Late", note: "", workflow: WorkflowFlow.kanban.applied(to: .standard), replacing: nil) { _ in answers += 1 }
        }
        try? await Task.sleep(nanoseconds: 400_000_000)
        check(answers == 0, "a library that was released answers nobody")
    }
}
