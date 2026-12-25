import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// The snapshots saved with their own assignments, which the recorded runs refer to.
struct OrganismBoundaryHistory {
    let commit: String
    let savedCommit: String
    let captured: String
    let localText: String
}

/// The path and module of the cell file added for the history and replay checks.
let organismFormatModule = "mod:services/orders/format"
let organismFormatPath = "services/orders/format/format.go"

/// Every kind of boundary edit, the saved assignments, and the repair of a lost source path.
extension OrganismBoundaryChecks {
    func checkEveryEditKind() async throws {
        let original = try XCTUnwrap(store.state.model?.anatomy?.organGroups)
        for kind in ["rename", "split", "merge", "share", "move", "remove"] {
            try await checkEdit(kind, original: original)
        }
        XCTAssertEqual(try originals(), before)
    }

    private func checkEdit(_ kind: String, original: [OrganismOrganGroup]) async throws {
        let initial = store.state.model
        let start = bridge.messages.count
        let preview = try await previewEdit(kind, initial: initial, start: start)
        let summary = try await page(store.state, """
            const panel = body.querySelector('.organism-boundary-result');
            must(panel.textContent.includes('Before') && panel.textContent.includes('After'), 'No preview');
            must(panel.textContent.includes('services/risk/ledger'), 'No ledger');
            must(panel.querySelectorAll('details')[1].querySelector('.organism-boundary-rule'), 'No connections');
            if (kind === 'move' || kind === 'remove') {
                must(panel.textContent.includes('Internal · risk') && panel.textContent.includes('risk → orders'), 'No reclassification');
                control('apply').click();
            } else control('cancel').click();
            return 'ok';
            """, kind: kind)
        XCTAssertEqual(summary, "ok")
        guard kind == "move" || kind == "remove" else {
            XCTAssertFalse(FileManager.default.fileExists(atPath: ProjectPaths.organismBoundariesFolder(repo).path))
            return
        }
        try await checkAppliedEdit(kind, preview: preview, original: original, start: start)
    }

    private func previewEdit(_ kind: String, initial: OrganismProgramModel?, start: Int) async throws -> CodeOrganismStore.BoundaryPreview {
        let sent = try await page(store.state, """
            document.documentElement.dataset.theme = ['split','move','rename'].includes(kind) ? 'light' : 'dark';
            open();
            control('edit').click();
            if (kind === 'remove') control('remove').click();
            else {
                const select = control('kind');
                select.value = kind;
                select.dispatchEvent(new Event('change'));
                if (control('name')) control('name').value = 'Exposure';
                if (control('target')) control('target').value = orders;
                if (['split','share','move'].includes(kind)) {
                    body.querySelector('input[value="' + ledger + '"]').click();
                }
                control('preview').click();
            }
            return 'sent';
            """, kind: kind)
        XCTAssertEqual(sent, "sent")
        try await receive("organismBoundaryPreview", since: start)
        XCTAssertEqual(store.state.model, initial)
        let preview = try XCTUnwrap(store.state.boundaryPreview)
        XCTAssertEqual(preview.groups.flatMap(\.moduleIds).sorted(), initial?.modules.map(\.id).sorted())
        return preview
    }

    private func checkAppliedEdit(_ kind: String, preview: CodeOrganismStore.BoundaryPreview, original: [OrganismOrganGroup], start: Int) async throws {
        try await receive("organismBoundaryApply", since: start)
        XCTAssertEqual(store.state.model?.anatomy?.organGroups, preview.groups)
        let reopened = CodeOrganismStore(host: host)
        await reopened.build(root: repo)?.value
        XCTAssertNil(reopened.state.error)
        let model = try XCTUnwrap(reopened.state.model)
        let groups = try XCTUnwrap(model.anatomy?.organGroups)
        XCTAssertEqual(groups.flatMap(\.moduleIds).sorted(), model.modules.map(\.id).sorted())
        XCTAssertEqual(model.anatomy?.organs[ledger]?.groupId, kind == "move" ? orders : risk)
        if kind == "remove" { XCTAssertEqual(groups, original) }
        let rendered = try await page(reopened.state, """
            open();
            const moved = kind === 'move';
            const hero = body.querySelector('.organism-hero-card');
            must(hero.textContent.includes(moved ? 'Project-defined' : 'Inferred'), 'Wrong origin');
            const count = name => Number(body.querySelector('[data-metric="' + name + '"] .organism-kpi-val').textContent);
            must(count('Modules') === (moved ? 1 : 2) && count('Files') === (moved ? 1 : 2), 'Stale counts');
            const outputs = Array.from(body.querySelectorAll('details')).find(el => el.querySelector('summary').textContent.includes('Outputs'));
            must(outputs.textContent.includes('orders') === moved, 'Wrong crossing port');
            const group = st.model.anatomy.organGroups.find(g => g.id === risk);
            must(group.moduleIds.includes(ledger) !== moved, 'Wrong membership');
            return 'ok';
            """, kind: kind)
        XCTAssertEqual(rendered, "ok")
    }

    func saveCommitAndLocalAssignments() async throws -> OrganismBoundaryHistory {
        let commit = try await commitFormatCell()
        await store.build(mode: "commit", gitRevision: commit, root: repo)?.value
        let inferred = try XCTUnwrap(store.state.model?.anatomy?.organGroups)
        XCTAssertTrue(inferred.allSatisfy { $0.projectDefined == false })
        try await apply(.init(kind: .move, source: risk, target: orders, members: [ledger]))
        let savedCommit = try XCTUnwrap(store.state.currentSnapshotId)
        await store.build(root: repo)?.value
        XCTAssertEqual(store.state.model?.anatomy?.organs[ledger]?.groupId, risk)
        try await apply(.init(kind: .rename, source: orders, name: "Orders"))
        let formatPath = organismFormatPath
        let localText = "package format\n\n// Captured edit\nfunc Encode() {}\nfunc Inspect() {}\n"
        try AtomicFile.write(localText, to: repo.appendingPathComponent(formatPath))
        await store.captureLocalSnapshot(root: repo)?.value
        let captured = try XCTUnwrap(store.state.currentSnapshotId)
        XCTAssertTrue(captured.hasPrefix("local:"))
        XCTAssertEqual(store.state.model?.boundaries?.document.snapshotId, captured)
        return OrganismBoundaryHistory(commit: commit, savedCommit: savedCommit, captured: captured, localText: localText)
    }

    private func commitFormatCell() async throws -> String {
        try await Task.detached {
            let f = repo.appendingPathComponent("services/orders/format/format.go")
            try AtomicFile.write("package format\nfunc Encode() {}\n", to: f)
            let caller = repo.appendingPathComponent("services/orders/use_format.go")
            try AtomicFile.write("package main\nimport \"example.com/desk/services/orders/format\"\nfunc formatOrder() { format.Encode() }\n",
                                 to: caller)
            try OrganismHostFixture.git(["init", "-q"], in: repo)
            try OrganismHostFixture.git(["add", "services", "packages", "go.mod"], in: repo)
            try OrganismHostFixture.git(["-c", "user.name=Test", "-c", "user.email=test@example.com",
                                         "commit", "-q", "-m", "Fixture"], in: repo)
            return try OrganismHostFixture.git(["rev-parse", "HEAD"], in: repo)
        }.value
    }

    func checkLostSourceRepair(second restored: CodeOrganismStore) async throws {
        // Lose the source path and offer two plausible moves. Neither can be
        // assigned until the user chooses a replacement and applies the preview.
        let replacement = "mod:services/alpha/format", other = "mod:services/beta/format"
        try await loseFormatSource()
        await store.build(root: repo)?.value
        XCTAssertEqual(store.state.model?.boundaries?.reviews.first?.candidates, [replacement, other])
        let start = bridge.messages.count
        let review = try await page(store.state, """
            overview();
            control('review').click();
            const list = control('replacement');
            must(control('repair').disabled && !list.value, 'No implicit choice');
            must(Array.from(list.options).filter(o => o.text.startsWith('Candidate')).length === 2, 'No alternatives');
            list.value = 'mod:services/alpha/format';
            list.dispatchEvent(new Event('change'));
            control('repair').click();
            return 'ok';
            """)
        XCTAssertEqual(review, "ok")
        try await receive("organismBoundaryPreview", since: start)
        XCTAssertNotEqual(store.state.model?.anatomy?.organs[replacement]?.groupId, risk)
        let confirmation = try await page(store.state, """
            must(body.textContent.includes('services/alpha/format'), 'Missing replacement');
            control('apply').click();
            return 'ok';
            """)
        XCTAssertEqual(confirmation, "ok")
        try await receive("organismBoundaryApply", since: start)
        try await checkRepairedAssignment(in: restored, replacement: replacement, other: other)
    }

    private func loseFormatSource() async throws {
        try await Task.detached {
            let old = repo.appendingPathComponent("services/orders/format/format.go")
            for service in ["alpha", "beta"] {
                try AtomicFile.write(try Data(contentsOf: old), to: repo.appendingPathComponent("services/\(service)/format/format.go"))
            }
            try FileManager.default.removeItem(at: old)
        }.value
    }

    private func checkRepairedAssignment(in restored: CodeOrganismStore, replacement: String, other: String) async throws {
        await restored.build(root: repo)?.value
        XCTAssertEqual(restored.state.model?.boundaries?.reviews.count, 0)
        XCTAssertEqual(restored.state.model?.anatomy?.organs[replacement]?.groupId, risk)
        XCTAssertNotEqual(restored.state.model?.anatomy?.organs[other]?.groupId, risk)
        XCTAssertEqual(try originals(), before)
    }
}
