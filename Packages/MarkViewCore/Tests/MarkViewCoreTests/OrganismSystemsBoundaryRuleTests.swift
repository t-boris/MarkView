import CryptoKit
import XCTest
@testable import MarkViewCore

/// A person's boundary rules and the content search.
extension OrganismSystemsTests {
    private func withRules(_ rules: OrganismBoundaryRules? = nil) throws -> OrganismSnapshotArtifact {
        let built = try build()
        var model = built.model
        model.anatomy = built.anatomy
        let snapshot = OrganismSnapshotArtifact(model: model, layout: built.layout, capturedSourcesRelativePath: nil)
        return try OrganismBoundaries.resolving(rules ?? .init(snapshotId: model.snapshotId), on: snapshot)
    }

    private func preview(
        _ edit: OrganismBoundaryRules.Edit, on snapshot: OrganismSnapshotArtifact
    ) throws -> OrganismSnapshotArtifact {
        let base = try XCTUnwrap(snapshot.model.boundaries?.document)
        let updated = try base.editing(edit, in: snapshot.model)
        let saved = try JSONDecoder().decode(OrganismBoundaryRules.self, from: JSONEncoder().encode(updated))
        let next = try OrganismBoundaries.resolving(saved, on: snapshot)
        let groups = try XCTUnwrap(next.model.anatomy?.organGroups)
        XCTAssertEqual(groups.flatMap(\.moduleIds).sorted(), snapshot.model.modules.map(\.id).sorted())
        XCTAssertEqual(groups.flatMap { $0.evidence?.fileIds ?? [] }.sorted(), snapshot.model.files.map(\.id).sorted())
        XCTAssertEqual(next.model.functions, snapshot.model.functions)
        XCTAssertEqual(next.model.moduleVessels, snapshot.model.moduleVessels)
        for group in groups {
            XCTAssertFalse(group.moduleIds.isEmpty)
            let modules = next.model.modules.filter { group.moduleIds.contains($0.id) }
            XCTAssertEqual(group.loc, modules.reduce(0) { $0 + $1.loc })
            for mod in modules {
                XCTAssertEqual(next.model.anatomy?.organs[mod.id]?.groupId, group.id)
                let placement = try XCTUnwrap(next.layout.modulePositions[mod.id])
                XCTAssertGreaterThanOrEqual(group.radius + 0.0001, placement.position.distance(to: group.center) + placement.radius)
            }
        }
        return next
    }

    func testBoundaryRulesRebuildMembershipAndRetainExactSourceIdentity() throws {
        let risk = "organ:services/risk", orders = "organ:services/orders", ledger = "mod:services/risk/ledger"
        let initial = try withRules()
        let renamed = try preview(.init(kind: .rename, source: risk, name: "Exposure"), on: initial)
        XCTAssertEqual(renamed.model.anatomy?.organGroups?.first { $0.id == risk }?.name, "Exposure")
        XCTAssertEqual(renamed.layout, initial.layout)
        XCTAssertThrowsError(try preview(.init(kind: .split, source: risk, name: "All",
                                               members: [ledger, "mod:services/risk", "mod:packages/natsutil"]), on: initial))
        XCTAssertThrowsError(try preview(.init(kind: .move, source: risk, target: orders, members: ["mod:fake"]), on: initial))
        XCTAssertThrowsError(try withRules(.init(snapshotId: "commit:other")))
        let split = try preview(.init(kind: .split, source: risk, name: "Book", members: [ledger]), on: renamed)
        let book = try XCTUnwrap(split.model.anatomy?.organGroups?.first { $0.name == "Book" })
        XCTAssertEqual(book.moduleIds, [ledger])
        XCTAssertEqual(book.projectDefined, true)
        XCTAssertEqual(book.shared, false)
        let merged = try preview(.init(kind: .merge, source: book.id, target: orders), on: split)
        XCTAssertEqual(merged.model.anatomy?.organs[ledger]?.groupId, orders)
        XCTAssertFalse(try XCTUnwrap(merged.model.anatomy?.organGroups).contains { $0.id == book.id })
        let shared = try preview(.init(kind: .share, source: orders, name: "Shared book", members: [ledger]), on: merged)
        XCTAssertEqual(shared.model.anatomy?.organGroups?.first { $0.shared == true }?.moduleIds, [ledger])
        let saved = try XCTUnwrap(shared.model.boundaries?.document)
        XCTAssertEqual(saved.rules.count, 2, "New assignments supersede just the moved members")
        let reopened = try withRules(saved)
        XCTAssertEqual(reopened.model.anatomy?.organGroups, shared.model.anatomy?.organGroups)
        let removed = try preview(.init(kind: .remove, ruleId: saved.rules[1].id), on: reopened)
        XCTAssertEqual(removed.model.anatomy?.organGroups, renamed.model.anatomy?.organGroups)
        let restored = try preview(.init(kind: .remove, ruleId: saved.rules[0].id), on: removed)
        XCTAssertEqual(restored.model.anatomy?.organGroups, initial.model.anatomy?.organGroups)
    }

    func testMoveOneCellWithoutMovingItsModuleOrSibling() throws {
        let orders = "organ:services/orders", risk = "organ:services/risk"
        let original = try withRules()
        let submit = try XCTUnwrap(original.model.functions.first { $0.name == "submit" })
        let sibling = try XCTUnwrap(original.model.functions.first { $0.name == "main" && $0.fileId == submit.fileId })
        let edit = OrganismBoundaryRules.Edit(kind: .move, source: orders, target: risk, members: [submit.id])
        let moved = try preview(edit, on: original)
        let document = try XCTUnwrap(moved.model.boundaries?.document)
        let reopened = try withRules(document)
        let groups = try XCTUnwrap(reopened.model.anatomy?.organGroups)
        XCTAssertEqual(groups.first { $0.id == risk }?.functionIds, [submit.id])
        XCTAssertEqual(groups.flatMap { $0.functionIds ?? [] }, [submit.id])
        XCTAssertEqual(reopened.model.anatomy?.organs[sibling.moduleId]?.groupId, orders)
        XCTAssertThrowsError(try document.editing(edit, in: reopened.model))
        let restored = try preview(.init(kind: .remove, ruleId: document.rules[0].id), on: reopened)
        XCTAssertEqual(restored.model.anatomy?.organGroups, original.model.anatomy?.organGroups)
        files[submit.filePath] = files[submit.filePath]?.replacingOccurrences(of: "func submit(", with: "func submitNew(")
        let missing = try withRules(document)
        XCTAssertEqual(missing.model.boundaries?.reviews.first?.reference, submit.id)
        XCTAssertEqual(missing.model.anatomy?.organGroups?.flatMap { $0.functionIds ?? [] }, [])
    }

    func testMovedCellTakesItsEntryPointWhileModuleEntriesAndTheRecordedSnapshotStay() throws {
        let orders = "organ:services/orders", risk = "organ:services/risk"
        files["services/orders/main.go"]? += "\nfunc HandleOrder(nc Publisher) {\n    submit(nc, types.Order{ID: \"2\"})\n}\n"
        files["tasks/tool.py"] = "if __name__ == \"__main__\":\n    pass\n"
        let recorded = try withRules()
        let handler = try XCTUnwrap(recorded.model.functions.first { $0.name == "HandleOrder" })
        let sibling = try XCTUnwrap(recorded.model.functions.first { $0.name == "submit" && $0.fileId == handler.fileId })
        let points = try XCTUnwrap(recorded.model.modules.first { $0.id == handler.moduleId }).entryPoints
        let moving = try XCTUnwrap(points.first { $0.functionId == handler.id })
        let scriptModule = try XCTUnwrap(recorded.model.modules.first { $0.modulePath == "tasks" })
        let script = try XCTUnwrap(scriptModule.entryPoints.first { $0.functionId == nil })
        let scriptGroup = try XCTUnwrap(recorded.model.anatomy?.organs[scriptModule.id]?.groupId)
        func card(_ id: String, in snapshot: OrganismSnapshotArtifact) throws -> OrganismBoundaryEvidence {
            try XCTUnwrap(snapshot.model.anatomy?.organGroups?.first { $0.id == id }?.evidence)
        }
        func owner(_ fn: OrganismFunction, in snapshot: OrganismSnapshotArtifact) -> String? {
            let groups = snapshot.model.anatomy?.organGroups ?? []
            return groups.first { $0.functionIds?.contains(fn.id) == true }?.id ?? snapshot.model.anatomy?.organs[fn.moduleId]?.groupId
        }

        let applied = try preview(.init(kind: .move, source: orders, target: risk, members: [handler.id]), on: recorded)
        let reopened = try withRules(try XCTUnwrap(applied.model.boundaries?.document))
        XCTAssertEqual(reopened.model.anatomy?.organGroups, applied.model.anatomy?.organGroups)
        for snapshot in [applied, reopened] {
            let to = try card(risk, in: snapshot), from = try card(orders, in: snapshot)
            XCTAssertTrue(to.entryPointIds.contains(moving.id))
            XCTAssertTrue(to.responsibility.contains("HandleOrder"))
            XCTAssertFalse(from.entryPointIds.contains(moving.id))
            XCTAssertFalse(from.responsibility.contains("HandleOrder"))
            let scriptCard = try card(scriptGroup, in: snapshot)
            XCTAssertTrue(scriptCard.entryPointIds.contains(script.id), "A module-precision entry point stays with its module")
            XCTAssertEqual(owner(handler, in: snapshot), risk)
            XCTAssertEqual(owner(sibling, in: snapshot), orders)
            let all = try XCTUnwrap(snapshot.model.anatomy?.organGroups).flatMap { $0.evidence?.entryPointIds ?? [] }
            XCTAssertEqual(all.sorted(), snapshot.model.modules.flatMap(\.entryPoints).map(\.id).sorted())
            let scoped = OrganismAnatomyLayout.applyFolderScope(model: snapshot.model, layout: snapshot.layout, folderPath: "services")
            let shown = try XCTUnwrap(scoped.model.anatomy?.organGroups)
            XCTAssertEqual(shown.first { $0.id == risk }?.evidence?.entryPointIds, to.entryPointIds)
            XCTAssertEqual(shown.first { $0.id == orders }?.evidence?.entryPointIds, from.entryPointIds)
        }

        // DEC-005: the snapshot bound to an earlier recording has no move rule, so both cells are in Orders.
        let before = try card(orders, in: recorded)
        XCTAssertTrue(before.entryPointIds.contains(moving.id))
        XCTAssertTrue(before.responsibility.contains("HandleOrder"))
        XCTAssertFalse(try card(risk, in: recorded).entryPointIds.contains(moving.id))
        XCTAssertEqual(owner(handler, in: recorded), orders)
        XCTAssertEqual(owner(sibling, in: recorded), orders)
    }

    func testMissingAndAmbiguousMemberRequireExplicitReplacement() throws {
        let risk = "organ:services/risk", orders = "organ:services/orders", ledger = "mod:services/risk/ledger"
        let moved = try preview(.init(kind: .move, source: risk, target: orders, members: [ledger]), on: withRules())
        let rules = try XCTUnwrap(moved.model.boundaries?.document)
        let text = files.removeValue(forKey: "services/risk/ledger/book.go")
        let missing = try withRules(rules)
        XCTAssertEqual(missing.model.boundaries?.reviews.first?.candidates, [])
        files["services/alpha/ledger/book.go"] = text
        files["services/beta/ledger/book.go"] = text
        files["services/risk/audit/report.go"] = "package audit\nfunc Report() {}"
        let ambiguous = try withRules(rules)
        let review = try XCTUnwrap(ambiguous.model.boundaries?.reviews.first)
        XCTAssertEqual(review.reference, ledger)
        XCTAssertEqual(review.candidates, ["mod:services/alpha/ledger", "mod:services/beta/ledger"])
        XCTAssertEqual(ambiguous.model.boundaries?.inferredHomes["mod:services/risk/audit"], "Unassigned code")
        for candidate in review.candidates {
            XCTAssertNotEqual(ambiguous.model.anatomy?.organs[candidate]?.groupId, orders)
        }
        let repaired = try preview(.init(kind: .repair, source: ledger, target: review.candidates[1],
                                         ruleId: review.ruleId), on: ambiguous)
        XCTAssertEqual(repaired.model.boundaries?.reviews.count, 0)
        XCTAssertEqual(repaired.model.anatomy?.organs[review.candidates[1]]?.groupId, orders)
        XCTAssertNotEqual(repaired.model.anatomy?.organs[review.candidates[0]]?.groupId, orders)
        let removed = try preview(.init(kind: .remove, ruleId: review.ruleId), on: repaired)
        XCTAssertEqual(removed.model.anatomy?.organGroups, try withRules().model.anatomy?.organGroups)
    }

    func testModulesKeepClearSpaceBetweenThem() throws {
        let built = try build()
        let placed = built.model.modules.compactMap { module in built.layout.modulePositions[module.id].map { (module.id, $0) } }
        XCTAssertEqual(placed.count, built.model.modules.count)
        for i in placed.indices {
            for j in placed.indices where j > i {
                let a = placed[i].1, b = placed[j].1
                let dx = a.position.x - b.position.x, dy = a.position.y - b.position.y, dz = a.position.z - b.position.z
                let gap = (dx * dx + dy * dy + dz * dz).squareRoot() - a.radius - b.radius
                XCTAssertGreaterThanOrEqual(gap, 4.0, "\(placed[i].0) and \(placed[j].0) are \(gap) apart")
            }
        }
        // A bus hub stands clear of every module.
        for bus in built.anatomy.messageBuses ?? [] {
            for (id, place) in placed {
                let dx = place.position.x - bus.position.x, dy = place.position.y - bus.position.y, dz = place.position.z - bus.position.z
                let gap = (dx * dx + dy * dy + dz * dz).squareRoot() - place.radius
                    - OrganismAnatomyLayout.busRadius(subjectCount: bus.subjects.count)
                XCTAssertGreaterThan(gap, 0, "The \(bus.displayName) hub overlaps \(id)")
            }
        }
    }

    func testContentSearchFindsFilesByTheirTextWhateverTheLetterCase() {
        let paths = Array(files.keys)
        let result = OrganismContentSearch.search(query: "  EXPOSURE ", files: files, paths: paths)
        XCTAssertEqual(result.query, "EXPOSURE")
        XCTAssertEqual(result.hits.map(\.filePath), ["services/risk/ledger/book.go"])
        XCTAssertEqual(result.hits.first?.line, 3)
        XCTAssertEqual(result.hits.first?.count, 2)
        XCTAssertEqual(result.hits.first?.snippet, "var exposure = map[string]int64{}")
        XCTAssertFalse(result.truncated)

        // Hits come in path order, and only for the paths asked about.
        let subjects = OrganismContentSearch.search(query: "subjects.Subject", files: files, paths: paths)
        XCTAssertEqual(subjects.hits.map(\.filePath), ["services/orders/main.go", "services/orders/reject.go", "services/risk/main.go"])
        let scoped = OrganismContentSearch.search(query: "subjects.Subject", files: files, paths: ["services/risk/main.go"])
        XCTAssertEqual(scoped.hits.map(\.filePath), ["services/risk/main.go"])
        XCTAssertEqual(scoped.hits.first?.count, 2)

        let capped = OrganismContentSearch.search(query: "package", files: files, paths: paths, maxFiles: 2)
        XCTAssertEqual(capped.hits.count, 2)
        XCTAssertTrue(capped.truncated)

        XCTAssertTrue(OrganismContentSearch.search(query: "x", files: files, paths: paths).hits.isEmpty, "One letter is not a search")
        XCTAssertTrue(OrganismContentSearch.search(query: "no such text anywhere", files: files, paths: paths).hits.isEmpty)
    }

    func testTextScanComparesBytes() {
        let text = "import \"github.com/nats-io/nats.go\"\r\nnc.Publish(subject, data)\n"
        XCTAssertTrue(OrganismTextScan.contains(text, "nats.go"))
        XCTAssertTrue(OrganismTextScan.contains(text, "nc.Publish("))
        XCTAssertFalse(OrganismTextScan.contains(text, "nc.Subscribe("))
        XCTAssertFalse(OrganismTextScan.contains("ab", "abc"))
        XCTAssertTrue(OrganismTextScan.containsAny(text, ["kafka", "nats."]))
        XCTAssertFalse(OrganismTextScan.containsAny(text, []))
        XCTAssertEqual(OrganismTextScan.count(in: text, of: ["nats.", "Publish", "kafka"]), 2)
        XCTAssertTrue(OrganismMessagingAnalyzer.namesSubjectHint("const SUBJECT_Orders = 1"))
        XCTAssertTrue(OrganismMessagingAnalyzer.namesSubjectHint("x.RoutingKey"))
        XCTAssertFalse(OrganismMessagingAnalyzer.namesSubjectHint("nothing to see"))
    }
}
