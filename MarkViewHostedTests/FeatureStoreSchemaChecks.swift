import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private func check(_ condition: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(condition, message, file: file, line: line)
}

private func write(_ text: String, to url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? text.write(to: url, atomically: true, encoding: .utf8)
}

private func read(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "<missing>" }

private func schemaLines(_ text: String) -> Int { text.components(separatedBy: "\nschema:").count - 1 }

/// One project with files written before the schema existed and files of a newer schema.
private struct SchemaProject {
    static let legacyOverview = "---\ntitle: Legacy\nstatus: draft\n---\n\n# Legacy\n\nOld overview.\n"
    static let legacyRequirement = "---\ntype: requirement\nid: REQ-001\nfeature: legacy\ntitle: Old requirement\nstatus: draft\n---\n\nThe old text.\n"
    static let legacyBug = "---\ntype: bug\nid: BUG-001\ntitle: Old bug\nstatus: open\nseverity: high\n---\n\n# Old bug\n\nIt crashes.\n"
    // Files of a newer schema.
    static let futureOverview = "---\ntitle: Future\nstatus: draft\nschema: 99\nnew_field: kept\n---\n\n# Future\n\nNewer overview.\n"
    static let futureRequirement = "---\ntype: requirement\nid: REQ-002\nfeature: legacy\ntitle: New requirement\nstatus: draft\nschema: 99\n---\n\nNewer text.\n"
    static let futureBug = "---\ntype: bug\nid: BUG-002\ntitle: New bug\nstatus: open\nschema: 99\nextra: kept\n---\n\n# New bug\n\nText.\n"
    static let futurePlan = "---\ntype: plan\nfeature: future\ntitle: Plan\nschema: 99\n---\n\n# Plan\n"

    let root: URL
    var features: URL { root.appendingPathComponent("docs/features") }
    var bugs: URL { root.appendingPathComponent("docs/bugs") }
    var legacyOverviewURL: URL { features.appendingPathComponent("legacy/overview.md") }
    var legacyRequirementURL: URL { features.appendingPathComponent("legacy/requirements/REQ-001.md") }
    var futureRequirementURL: URL { features.appendingPathComponent("legacy/requirements/REQ-002.md") }
    var futureOverviewURL: URL { features.appendingPathComponent("future/overview.md") }
    var futurePlanURL: URL { features.appendingPathComponent("future/implementation/plan.md") }
    var legacyBugURL: URL { bugs.appendingPathComponent("BUG-001-old-bug.md") }
    var futureBugURL: URL { bugs.appendingPathComponent("BUG-002-new-bug.md") }

    func writeFiles() {
        write(Self.legacyOverview, to: legacyOverviewURL)
        write(Self.legacyRequirement, to: legacyRequirementURL)
        write(Self.futureRequirement, to: futureRequirementURL)
        write(Self.futureOverview, to: futureOverviewURL)
        write(Self.futurePlan, to: futurePlanURL)
        write(Self.legacyBug, to: legacyBugURL)
        write(Self.futureBug, to: futureBugURL)
    }
}

/// Files written before the schema get it on their next write; files of a newer schema are never rewritten.
@MainActor
enum FeatureStoreSchemaChecks {
    static func run(settings isolatedSettings: Settings) async {
        let project = SchemaProject(root: FileManager.default.temporaryDirectory.appendingPathComponent("feature-schema-" + UUID().uuidString, isDirectory: true))
        defer { try? FileManager.default.removeItem(at: project.root) }
        project.writeFiles()

        let store = FeatureStore(settings: isolatedSettings)
        store.setup(root: project.root)
        store.reloadSync()
        defer { store.reset() }

        reading(store, project: project)
        writingAFileFromBeforeTheSchema(store, project: project)
        creatingFiles(store, project: project)
        refusingAFileOfANewerSchema(store, project: project)
    }

    private static func reading(_ store: FeatureStore, project: SchemaProject) {
        print("-- reading")
        check(store.feature("legacy")?.status == "draft" && store.feature("future")?.status == "draft", "both features load, whatever their schema")
        check(store.feature("legacy")?.object("REQ-001") != nil && store.bugs.count == 2, "objects and bugs load, whatever their schema")
        check(read(project.legacyOverviewURL) == SchemaProject.legacyOverview && read(project.legacyRequirementURL) == SchemaProject.legacyRequirement && read(project.legacyBugURL) == SchemaProject.legacyBug,
              "loading leaves a file written before the schema as it is")
    }

    private static func writingAFileFromBeforeTheSchema(_ store: FeatureStore, project: SchemaProject) {
        print("-- a file written before the schema")
        store.updateFeature("legacy") { front, _ in front.set("status", "review") }
        check(read(project.legacyOverviewURL) == "---\ntitle: Legacy\nstatus: review\nschema: 1\n---\n\n# Legacy\n\nOld overview.\n",
              "an overview gets the schema on its next write and nothing else changes")
        store.updateFeature("legacy") { front, _ in front.set("status", "ready") }
        check(schemaLines(read(project.legacyOverviewURL)) == 1, "a second write keeps one schema line")
        store.update("REQ-001", in: "legacy") { front, _ in front.set("status", "approved") }
        check(read(project.legacyRequirementURL).contains("status: approved\n") && read(project.legacyRequirementURL).contains("\nschema: 1\n")
              && schemaLines(read(project.legacyRequirementURL)) == 1 && read(project.legacyRequirementURL).hasSuffix("---\n\nThe old text.\n"),
              "an object gets the schema on its next write")
        let wrote = store.updateBug(project.legacyBugURL) { front, _ in front.set("status", "fixing") }
        check(wrote && read(project.legacyBugURL) == "---\ntype: bug\nid: BUG-001\ntitle: Old bug\nstatus: fixing\nseverity: high\nschema: 1\n---\n\n# Old bug\n\nIt crashes.\n",
              "a bug report gets the schema on its next write and nothing else changes")
        check(store.lastError == nil, "none of these writes is an error")
    }

    private static func creatingFiles(_ store: FeatureStore, project: SchemaProject) {
        print("-- new files")
        let created = store.create(.requirement, in: "legacy", FeatureObjectDraft(title: "Brand new", body: "Text.\n", provenance: "test"))
        check(created.map { read($0.url).contains("\nschema: 1\n") } == true, "a new object carries the schema")
        let slug = store.createFeature(title: "Fresh idea", idea: "An idea.")
        check(slug.map { read(project.features.appendingPathComponent($0 + "/overview.md")).contains("\nschema: 1\n") } == true, "a new feature carries the schema")
    }

    private static func refusingAFileOfANewerSchema(_ store: FeatureStore, project: SchemaProject) {
        print("-- a file of a newer schema")
        store.lastError = nil
        store.updateFeature("future") { front, _ in front.set("status", "review") }
        check(read(project.futureOverviewURL) == SchemaProject.futureOverview, "an overview of a newer schema is not rewritten")
        check(store.lastError?.contains("newer MarkView") == true, "and the store says why: \(store.lastError ?? "no error")")
        store.lastError = nil
        store.update("REQ-002", in: "legacy") { front, _ in front.set("status", "approved") }
        check(read(project.futureRequirementURL) == SchemaProject.futureRequirement && store.lastError?.contains("newer MarkView") == true, "an object of a newer schema is not rewritten")
        store.lastError = nil
        let refused = store.updateBug(project.futureBugURL) { front, _ in front.set("status", "fixing") }
        check(!refused && read(project.futureBugURL) == SchemaProject.futureBug && store.lastError?.contains("newer MarkView") == true, "a bug report of a newer schema is not rewritten")
        store.lastError = nil
        store.updateMany(["REQ-001", "REQ-002"], in: "legacy") { _, front, _ in front.set("owner", "Boris") }
        check(read(project.futureRequirementURL) == SchemaProject.futureRequirement && read(project.legacyRequirementURL).contains("owner: Boris\n"),
              "many at once: the object of the older schema is written, the newer one is left")
        check(store.lastError?.contains("newer MarkView") == true, "and the one that was left is reported")
        store.lastError = nil
        store.savePlan("future", title: "Plan", issues: [], epic: nil)
        check(read(project.futurePlanURL) == SchemaProject.futurePlan && store.lastError?.contains("newer MarkView") == true, "a plan of a newer schema is not rewritten")
    }
}
