import AppKit
import MarkViewCore
import SwiftUI
import XCTest
@testable import MarkView

/// Layout and mouse interaction use the shipping editor, lifecycle coordinator and a temporary project.
final class WorkflowEditorLayoutHostTests: XCTestCase {
    var temporaryFolders: [URL] = []
    var stores: [FeatureStore] = []

    @MainActor func makeStore() -> FeatureStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mv-workflow-host-" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        temporaryFolders.append(folder)
        let workflowURL = ProjectPaths.workflowFile(folder)
        try! FileManager.default.createDirectory(at: workflowURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! ProjectWorkflowStore.text(of: .standard).write(to: workflowURL, atomically: true, encoding: .utf8)
        let store = FeatureStore()
        store.setup(root: folder)
        stores.append(store)
        return store
    }

    @MainActor func check(_ ok: Bool, _ message: String, _ detail: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(ok, message + (detail.isEmpty ? "" : " — " + detail), file: file, line: line)
    }

    @MainActor func testRemovingDefaultProcessKeepsWorkflowSavable() {
        let store = makeStore()
        let editor = WorkflowEditorModel()
        editor.attach(to: store)
        let removed = editor.draft.defaultBugVariant
        let remaining = VariantTemplate.directToMain.variant(kind: .bug, id: "local-bug")
        editor.draft.variants.append(remaining)
        editor.expanded.insert(removed)

        XCTAssertFalse(editor.removeProcess(removed, replacementDefault: editor.draft.defaultFeatureVariant))
        XCTAssertTrue(editor.removeProcess(removed))
        XCTAssertEqual(editor.draft.defaultBugVariant, remaining.id)
        XCTAssertTrue(editor.draft.validate().isEmpty)
        XCTAssertFalse(editor.expanded.contains(removed))
        XCTAssertFalse(editor.removeProcess(remaining.id))

        editor.save(in: store)
        XCTAssertFalse(editor.isDirty, editor.message ?? "")
        XCTAssertEqual(store.lifecycle.workflow.defaultBugVariant, remaining.id)
        XCTAssertNil(store.lifecycle.workflow.variant(removed))
    }

    @MainActor func testRemovingDefaultProcessWithSeveralAlternativesRequiresAChoice() {
        let editor = WorkflowEditorModel()
        let removed = editor.draft.defaultFeatureVariant
        let first = VariantTemplate.directToMain.variant(kind: .feature, id: "local-feature")
        let second = VariantTemplate.directToMain.variant(kind: .feature, id: "other-feature")
        editor.draft.variants += [first, second]
        let before = editor.draft

        XCTAssertFalse(editor.removeProcess(removed))
        XCTAssertFalse(editor.removeProcess(removed, replacementDefault: editor.draft.defaultBugVariant))
        XCTAssertEqual(editor.draft, before)

        XCTAssertTrue(editor.removeProcess(removed, replacementDefault: second.id))
        XCTAssertTrue(editor.removeProcess(first.id))
        XCTAssertEqual(editor.draft.defaultFeatureVariant, second.id)
        XCTAssertEqual(editor.draft.defaultBugVariant, before.defaultBugVariant)
        XCTAssertTrue(editor.draft.validate().isEmpty)
    }

    @MainActor func testWorkflowInteraction() {
        defer {
            for store in stores { store.reset() }
            for folder in temporaryFolders { try? FileManager.default.removeItem(at: folder) }
        }
        interaction()
    }

    @MainActor func testWorkflowLayout() {
        defer {
            for store in stores { store.reset() }
            for folder in temporaryFolders { try? FileManager.default.removeItem(at: folder) }
        }
        flows()
        picker()
        templateSettings()
    }

    @MainActor func testWorkflowLayoutWidths() {
        defer {
            for store in stores { store.reset() }
            for folder in temporaryFolders { try? FileManager.default.removeItem(at: folder) }
        }
        for width in [400, 760, 1100] as [CGFloat] {
            measureTab("standard workflow", workflow: .standard, width: width)
            measureTab("with processes", workflow: withProcesses(.standard), width: width)
            measureTab("widest workflow", workflow: widest(), width: width)
            var proposed = withProcesses(.standard)
            let existing = Set(proposed.bug.rules.map(\.id))
            let statuses = proposed.bug.statuses.map(\.id)
            var added = 0
            for from in statuses {
                for to in statuses where from != to && !existing.contains(from + ">" + to) && added < 10 {
                    proposed.bug.rules.append(LifecycleRule(from: [from], to: to, kind: .spec, needs: [.human: [], .ai: [], .system: []],
                                                            event: added.isMultiple(of: 2) ? .workStarted : .investigationFinished))
                    added += 1
                }
            }
            let proposal = WorkflowProposal(id: UUID(), workflow: proposed,
                                            summary: "Let an AI confirm the installation of a bug and move a bug to review when its investigation finishes, with a long enough sentence to wrap on a narrow tab",
                                            proposedBy: "Claude Code", at: Date(), differences: WorkflowDescription.differences(from: .standard, to: proposed))
            check(proposal.differences.count > 8, "the sample proposal has more changes than the banner shows at first (\(proposal.differences.count))")
            measureTab("with a proposal", workflow: .standard, width: width, proposal: proposal)
        }
    }

}
