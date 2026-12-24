import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The throwaway project folders of the storage checks.
final class TemporaryWorkflowProjects {
    private var projects: [URL] = []

    func make() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("project-workflow-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        projects.append(url)
        return url
    }

    func removeAll() {
        for project in projects { try? FileManager.default.removeItem(at: project) }
    }
}

/// Adoption from the Definition of Done, saving, damaged files and the work that survives an interruption.
struct WorkflowStorageChecks: ProjectWorkflowChecking {
    let projects: TemporaryWorkflowProjects
    let plan = WorkflowImpactScenario().plan
    let fm = FileManager.default

    func run() {
        adoptionFromSettings()

        let root = projects.make()
        let store = ProjectWorkflowStore(projectRoot: root)
        guard let first = firstAdoption(store, root: root) else { return }
        let saved = saving(store, root: root, first: first)
        refusedSaves(store, saved: saved)
        damagedFile(store, root: root)
        unsupportedAndInvalidFiles(store, root: root)
        pendingPlanStore(store, root: root)
        adoptionOfChecklists()
        interruptedWork()
        try? fm.removeItem(at: root)
    }

    private func adoptionFromSettings() {
        let plain = ProjectWorkflowStore.adopted(definition: nil, guide: nil)
        check("a project without settings adopts the standard rules", plain.variants == standard.variants && plain.feature == standard.feature && plain.bug == standard.bug)
        let direct = ProjectWorkflowStore.adopted(definition: dod([("pr", "skip"), ("ci", "skip")]), guide: nil)
        let directBug = direct.variant(StandardWorkflow.bugVariantID)!.deliveryRules
        check("skipped pull request and CI items become a direct bug variant without checks", !directBug.pullRequestRequired && !directBug.checksRequired)
        check("the feature variant stays the standard one whatever the checklist says",
              direct.variant(StandardWorkflow.featureVariantID)!.deliveryRules == standardFeatureRules)
        let released = ProjectWorkflowStore.adopted(definition: dod([("deploy", "require")]), guide: nil)
        check("a required deploy item becomes a GitHub release for bugs", released.variant(StandardWorkflow.bugVariantID)!.deliveryRules.githubReleaseRequired)
        let askDeploy = ProjectWorkflowStore.adopted(definition: dod([("deploy", "ask")]), guide: nil)
        check("an ask-me deploy item is no requirement", !askDeploy.variant(StandardWorkflow.bugVariantID)!.deliveryRules.githubReleaseRequired)
        let guided = ProjectWorkflowStore.adopted(definition: dod([("pr", "skip")]), guide: "Every feature and bug fix goes through a pull request.")
        check("a stated guide rule still wins over a skipped item at adoption", guided.variant(StandardWorkflow.bugVariantID)!.deliveryRules.pullRequestRequired)
        check("an adopted workflow is valid", [plain, direct, released, askDeploy, guided].allSatisfy { $0.validate().isEmpty })
    }

    private func firstAdoption(_ store: ProjectWorkflowStore, root: URL) -> ProjectWorkflow? {
        check("a project without a file has not adopted a workflow", store.load() == .missing)
        check("a missing file runs on the standard rules without a problem", store.load().effective == standard && store.load().problem == nil && store.load().isEditable)

        try! fm.createDirectory(at: root.appendingPathComponent(".dde"), withIntermediateDirectories: true)
        try! dod([("pr", "skip"), ("ci", "skip"), ("deploy", "require")]).write(to: root.appendingPathComponent(".dde/definition-of-done.json"))
        let adopted = store.adoptIfMissing(projectRoot: root)
        guard case .loaded(let first) = adopted else { XCTFail("adoption did not load"); return nil }
        firstAdoptionContents(store, root: root, first: first)
        checklistIsGuidanceAfterwards(store, root: root, first: first)
        return first
    }

    private func firstAdoptionContents(_ store: ProjectWorkflowStore, root: URL, first: ProjectWorkflow) {
        check("adoption writes revision 1", first.revision == 1 && fm.fileExists(atPath: root.appendingPathComponent(".dde/workflow/workflow.json").path))
        check("adoption carries the Definition of Done into the bug variant",
              !first.variant(StandardWorkflow.bugVariantID)!.deliveryRules.pullRequestRequired && first.variant(StandardWorkflow.bugVariantID)!.deliveryRules.githubReleaseRequired)
        check("the stored workflow reads back equal", store.load() == .loaded(first))
        check("a project without features or bugs starts on Kanban (DEC-002)", first.name == "Kanban" && first.feature == WorkflowFlow.kanban.feature && first.bug == WorkflowFlow.kanban.bug)
        check("…with the processes its own Definition of Done gave", first.variants.map(\.id) == [StandardWorkflow.featureVariantID, StandardWorkflow.bugVariantID]
              && first.defaultFeatureVariant == StandardWorkflow.featureVariantID && first.defaultBugVariant == StandardWorkflow.bugVariantID && first.validate().isEmpty)
    }

    private func checklistIsGuidanceAfterwards(_ store: ProjectWorkflowStore, root: URL, first: ProjectWorkflow) {
        // The Definition of Done is guidance after adoption: changing it changes nothing.
        try! dod([("pr", "require"), ("ci", "require")]).write(to: root.appendingPathComponent(".dde/definition-of-done.json"))
        check("a later change of the Definition of Done does not change the workflow", store.load() == .loaded(first))
        check("adoption does not run again over an existing workflow", store.adoptIfMissing(projectRoot: root) == .loaded(first))
    }

    private func saving(_ store: ProjectWorkflowStore, root: URL, first: ProjectWorkflow) -> ProjectWorkflow {
        var edited = first
        edited.name = "Fast lane"
        edited.variants.append(VariantTemplate.pullRequestWithChecks.variant(kind: .feature, id: "pr-checks"))
        let saved = try! store.save(edited, expectedRevision: 1)
        check("saving raises the revision", saved.revision == 2 && saved.name == "Fast lane")
        check("the saved workflow is what is read", store.load() == .loaded(saved))

        var staleError: WorkflowStoreError?
        do { try store.save(edited, expectedRevision: 1) } catch { staleError = error as? WorkflowStoreError }
        check("saving from an older revision is refused", staleError == .stale(current: 2))
        return saved
    }

    private func refusedSaves(_ store: ProjectWorkflowStore, saved: ProjectWorkflow) {
        var invalid = saved
        invalid.name = ""
        var invalidError: WorkflowStoreError?
        do { try store.save(invalid, expectedRevision: 2) } catch { invalidError = error as? WorkflowStoreError }
        if case .invalid(let list)? = invalidError { check("an invalid workflow is refused with its problems", list.contains { $0.contains("needs a name") }) } else { check("an invalid workflow is refused with its problems", false) }
        check("a refused save leaves the stored workflow as it was", store.load() == .loaded(saved))

        let reset = try! store.resetToStandard(expectedRevision: 2)
        check("resetting puts the standard rules back with a higher revision", reset.revision == 3 && reset.feature == standard.feature && reset.variants == standard.variants)
    }

    private func damagedFile(_ store: ProjectWorkflowStore, root: URL) {
        // Damaged and future files are never replaced.
        let file = root.appendingPathComponent(".dde/workflow/workflow.json")
        try! "{ not json".write(to: file, atomically: true, encoding: .utf8)
        if case .damaged(let why) = store.load() { check("a file that is not JSON is damaged", !why.isEmpty) } else { check("a file that is not JSON is damaged", false) }
        check("a damaged file runs on the standard rules and says so", store.load().effective == standard && store.load().problem?.contains("cannot be used") == true && !store.load().isEditable)
        check("adoption does not overwrite a damaged file", { if case .damaged = store.adoptIfMissing(projectRoot: root) { return true } else { return false } }())
        check("the damaged file is untouched", (try? String(contentsOf: file, encoding: .utf8)) == "{ not json")
        var notEditable = false
        do { try store.save(standard, expectedRevision: 0) } catch WorkflowStoreError.notEditable { notEditable = true } catch {}
        check("a damaged file cannot be saved over", notEditable && (try? String(contentsOf: file, encoding: .utf8)) == "{ not json")
    }

    private func unsupportedAndInvalidFiles(_ store: ProjectWorkflowStore, root: URL) {
        let file = root.appendingPathComponent(".dde/workflow/workflow.json")
        try! #"{"schema": 7, "revision": 1, "somethingNew": {"a": 1}}"#.write(to: file, atomically: true, encoding: .utf8)
        check("a newer schema is reported as such, not as damage", store.load() == .unsupported(schema: 7))
        check("a newer schema runs on the standard rules and says so", store.load().effective == standard && store.load().problem?.contains("newer") == true && !store.load().isEditable)

        try! #"{"revision": 1}"#.write(to: file, atomically: true, encoding: .utf8)
        if case .damaged(let why) = store.load() { check("a file without a schema is damaged", why.contains("schema")) } else { check("a file without a schema is damaged", false) }

        var broken = standard
        broken.name = ""
        try! encoder.encode(broken).write(to: file)
        if case .damaged(let why) = store.load() { check("a well-formed but invalid workflow is damaged with the reason", why.contains("needs a name")) } else { check("a well-formed but invalid workflow is damaged with the reason", false) }

        try! fm.removeItem(at: file)
        check("removing the file makes the project adopt again", store.load() == .missing)
    }

    private func pendingPlanStore(_ store: ProjectWorkflowStore, root: URL) {
        // The plan a save owes items is a schema-versioned store (AR-36): the legacy file is the bare plan the previous version wrote.
        let pendingFile = root.appendingPathComponent(".dde/workflow/pending-replacements.json")
        check("no plan is pending when there is no file", store.pending() == nil)
        try! JSONEncoder().encode(plan).write(to: pendingFile)
        check("legacy plan: it loads intact", store.pending() == plan)
        check("legacy plan: reading leaves it as written", StoreFixture.envelope(pendingFile) == nil)
        var nextPlan = plan; nextPlan.revision = 4
        try! store.savePending(nextPlan)
        check("legacy plan: the next save writes the envelope and it reloads", StoreFixture.envelope(pendingFile)?.schema == 1 && store.pending() == nextPlan
              && StoreFixture.backups(of: pendingFile).isEmpty)
        damagedAndNewerPlans(store, pendingFile: pendingFile)
    }

    private func damagedAndNewerPlans(_ store: ProjectWorkflowStore, pendingFile: URL) {
        let junkPlan = Data("{ \"revision\": ".utf8)
        try! junkPlan.write(to: pendingFile)
        check("damaged plan: nothing is pending and the file is left as it is", store.pending() == nil && StoreFixture.bytes(pendingFile) == junkPlan)
        try! store.savePending(plan)
        check("damaged plan: the next plan keeps the old bytes in a dated backup",
              StoreFixture.backups(of: pendingFile).count == 1 && StoreFixture.bytes(StoreFixture.backups(of: pendingFile)[0]) == junkPlan && store.pending() == plan)
        let futurePlan = Data(StoreFixture.newerFile(payload: "{}").utf8)
        try! futurePlan.write(to: pendingFile)
        var planRefused = false
        do { try store.savePending(plan) } catch SchemaStoreError.newerSchemaVersion { planRefused = true } catch {}
        check("newer plan: a save is refused and the file is untouched", planRefused && StoreFixture.bytes(pendingFile) == futurePlan)
        store.clearPending()
    }

    private func adoptionOfChecklists() {
        // Adoption reads the Definition of Done through its store: a checklist saved by this version (in the envelope) counts as much as an
        // old one, and one that cannot be read means the standard rules, with the file left alone.
        envelopedChecklist()
        damagedChecklist()
    }

    private func envelopedChecklist() {
        let project = projects.make()
        try! fm.createDirectory(at: project.appendingPathComponent(".dde"), withIntermediateDirectories: true)
        var checklist = DefinitionOfDone.standard
        for i in checklist.items.indices where ["pr", "ci"].contains(checklist.items[i].id) { checklist.items[i].mode = .skip }
        try! checklist.save(root: project)
        guard case .loaded(let fromEnvelope) = ProjectWorkflowStore(projectRoot: project).adoptIfMissing(projectRoot: project) else { XCTFail("adoption did not load"); return }
        check("an enveloped checklist is adopted like an old one", !fromEnvelope.variant(StandardWorkflow.bugVariantID)!.deliveryRules.pullRequestRequired)
    }

    private func damagedChecklist() {
        let damagedProject = projects.make()
        try! fm.createDirectory(at: damagedProject.appendingPathComponent(".dde"), withIntermediateDirectories: true)
        let damagedChecklist = damagedProject.appendingPathComponent(".dde/definition-of-done.json")
        try! Data("{ \"items\": [".utf8).write(to: damagedChecklist)
        guard case .loaded(let fromDamaged) = ProjectWorkflowStore(projectRoot: damagedProject).adoptIfMissing(projectRoot: damagedProject) else { XCTFail("adoption did not load"); return }
        check("a checklist that cannot be read adopts the standard rules and stays as it is",
              fromDamaged.variant(StandardWorkflow.bugVariantID)!.deliveryRules.pullRequestRequired && StoreFixture.bytes(damagedChecklist) == Data("{ \"items\": [".utf8))
    }

    private func interruptedWork() {
        let adoptRoot = projects.make()
        let adoptStore = ProjectWorkflowStore(projectRoot: adoptRoot)
        adoptionMarker(adoptStore, adoptRoot: adoptRoot)
        pendingReplacements(adoptStore, adoptRoot: adoptRoot)
    }

    private func adoptionMarker(_ adoptStore: ProjectWorkflowStore, adoptRoot: URL) {
        check("a project that never adopted has no assignment pending", !adoptStore.assignmentPending)
        adoptStore.adoptIfMissing(projectRoot: adoptRoot)
        check("adopting leaves a marker until the existing items have their variant", adoptStore.assignmentPending)
        check("the marker is still there after the store is opened again", ProjectWorkflowStore(projectRoot: adoptRoot).assignmentPending)
        adoptStore.clearAssignmentPending()
        check("clearing the marker ends the pass for good", !adoptStore.assignmentPending && !ProjectWorkflowStore(projectRoot: adoptRoot).assignmentPending)
        adoptStore.adoptIfMissing(projectRoot: adoptRoot)
        check("adopting again over an existing workflow does not bring the marker back", !adoptStore.assignmentPending)
    }

    private func pendingReplacements(_ adoptStore: ProjectWorkflowStore, adoptRoot: URL) {
        check("there is no pending plan at first", adoptStore.pending() == nil)
        try! adoptStore.savePending(plan)
        check("a saved plan is read back", adoptStore.pending() == plan && ProjectWorkflowStore(projectRoot: adoptRoot).pending() == plan)
        adoptStore.clearPending()
        check("a cleared plan is gone", adoptStore.pending() == nil)
        try! "not json".write(to: adoptRoot.appendingPathComponent(".dde/workflow/pending-replacements.json"), atomically: true, encoding: .utf8)
        check("a plan that cannot be read is ignored and left as it is",
              adoptStore.pending() == nil && fm.fileExists(atPath: adoptRoot.appendingPathComponent(".dde/workflow/pending-replacements.json").path))
        try? fm.removeItem(at: adoptRoot)
    }
}
