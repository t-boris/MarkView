// Model checks of UI Studio that need no page; they run in the same hosted XCTest class as the lifetime suite.
import AppKit
import MarkViewCore
import CryptoKit
import os
import Darwin
import WebKit
import XCTest
@testable import MarkView

// Model checks use the same app-hosted XCTest class as the session lifetime suite.
extension UIStudioLifetimeHostTests {
    @MainActor func testGraphQLModel() {
        let run = StudioGraphQLModelChecks()
        run.checkGraphQLDocuments()
        run.checkGraphQLRequestDetection()
        run.prepareGraphQLState()
        run.checkGraphQLReads()
        run.checkGraphQLWrites()
    }

    @MainActor func testRealtimeProposalModel() {
        let run = StudioRealtimeModelChecks()
        run.checkEnvironmentFileCompatibility()
        run.checkProposalValidation()
        run.checkPreparationPrompts()
        run.checkBridgeChannelMessages()
        run.checkWebSocketFrames()
        run.checkRefusedFramesAndStreams()
    }

    @MainActor func testDataFixModel() {
        let run = StudioDataFixModelChecks()
        run.prepareDataFix()
        run.checkOfferedErrors()
        run.checkErrorKeys()
        run.checkOfferedAgain()
        run.checkAnswerSchema()
        run.checkParsedAnswers()
        run.checkRefusedAnswers()
        run.checkAppliedCorrections()
        run.checkScenarioCorrections()
        run.checkRefusedCorrections()
        run.checkEarlierProblems()
        run.checkPromptContents()
        run.checkPromptSources()
        run.checkPromptBudget()
    }


    @MainActor func testScenarioStorageAndCompatibility() throws {
        let run = StudioScenarioStorageChecks()
        try run.checkSavedScenarios()
        defer { try? run.fm.removeItem(at: run.tmp) }
        run.checkContractChanges()
        run.checkDamagedFiles()
        try run.checkNewerEnvironment()
        try run.checkNewerScreenBook()
    }

    @MainActor func testContextPlanningModel() {
        let run = StudioContextPlanningModelChecks()
        run.prepareContextFixtures()
        run.checkEditPlanKinds()
        run.checkStrictSchema()
        run.checkContextPlanRead()
        run.checkPlanStepsAndOverrides()
        run.checkPlanClock()
        run.checkUnreadablePlan()
        run.checkPlanProblems()
        run.checkOverrideAndStepProblems()
        run.checkDestinations()
        run.checkDerivedScenario()
        run.checkDerivedContents()
        run.checkScenarioChange()
        run.checkScenarioChangeSteps()
        run.checkAddedRecords()
        run.checkKeptOverrides()
        run.checkDroppedOverrides()
        run.checkUnservedRecords()
        run.prepareChainData()
        run.checkLongAnswers()
        run.checkScenarioAnswerShown()
        run.checkNewBodies()
        run.checkGivingUp()
        run.checkStoredHistory()
        run.checkShownPrompt()
        run.checkPromptOverrides()
        run.checkSelectionPrompt()
    }
}

@MainActor
final class StudioScenarioStorageChecks {
    var fm: FileManager!
    var tmp: URL!
    var spec: StudioEnvironmentSpec!
    var base: StudioScenario!
    var root: URL!
    var scenario: StudioScenario!
    var refused: Bool = false
}

extension StudioScenarioStorageChecks {
    func checkSavedScenarios() throws {
            fm = FileManager.default
            tmp = fm.temporaryDirectory.appendingPathComponent("mv-studio-model-" + UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        func project(_ id: Int, _ name: String, _ status: String = "active") -> StudioJSON {
            .object(["id": .number(Double(id)), "name": .string(name), "status": .string(status)])
        }
        spec = StudioEnvironmentSpec()
        spec.entities = [
            StudioEntity(name: "projects", fields: [StudioField(name: "name", type: "string", required: true),
                                                     StudioField(name: "status", type: "string", required: true, enumValues: ["active", "archived"])]),
            StudioEntity(name: "tasks", fields: [StudioField(name: "title", type: "string", required: true),
                                                  StudioField(name: "projectId", type: "integer", required: true, references: "projects")]),
        ]
        spec.seed = [
            "projects": [project(1, "Apollo"), project(2, "Gemini"), project(3, "Mercury", "archived")],
            "tasks": [.object(["id": .number(10), "title": .string("Design"), "projectId": .number(1)]),
                      .object(["id": .number(11), "title": .string("Build"), "projectId": .number(1)])],
        ]
        spec.rules = [
            StudioRule(id: "list-projects", method: "GET", path: "/api/projects", operation: .list, entity: "projects", filters: ["status"]),
            StudioRule(id: "get-project", method: "GET", path: "/api/projects/:id", operation: .get, entity: "projects",
                       include: [StudioInclude(field: "tasks", entity: "tasks", foreignKey: "projectId")]),
            StudioRule(id: "create-project", method: "POST", path: "/api/projects", operation: .create, entity: "projects"),
            StudioRule(id: "rename-project", method: "PATCH", path: "/api/projects/:id", operation: .update, entity: "projects"),
            StudioRule(id: "delete-project", method: "DELETE", path: "/api/projects/:id", operation: .delete, entity: "projects"),
            StudioRule(id: "me", method: "GET", path: "/api/me", operation: .session),
        ]
            base = StudioScenario(id: "populated", name: "Populated", kind: .populated)
            root = tmp.appendingPathComponent("store")
            scenario = StudioScenario(id: "Long names!", name: "Long names", kind: .custom, route: "/projects")
            scenario.data = ["projects": [project(1, String(repeating: "Very long project name ", count: 4))]]
            scenario.steps = [StudioStep(action: .click, selector: "li.project:nth-of-type(1) > a")]
            scenario.contractFingerprint = StudioScenarioCompatibility.fingerprint(scenario, spec: spec)
            scenario.updated = Date(timeIntervalSince1970: 1_780_000_000) // ISO 8601 in the file keeps whole seconds
            try! StudioStore.saveScenario(scenario, root: root)
            let loaded = StudioStore.loadScenarios(root)
            studioCheck("scenarios are saved as reusable configuration", loaded.count == 1 && loaded[0] == scenario
                  && fm.fileExists(atPath: root.appendingPathComponent(".markview/studio/scenarios/long-names.json").path))
            studioCheck("a saved scenario is compatible with its contracts", StudioScenarioCompatibility.problems(scenario, spec: spec).isEmpty)
    }

    func checkContractChanges() {
        var changed: StudioEnvironmentSpec = spec
        changed.entities[0].fields.append(StudioField(name: "owner", type: "string", required: true))
        let problems = StudioScenarioCompatibility.problems(scenario, spec: changed)
        studioCheck("SCN-04 a changed contract marks the scenario incompatible", problems.contains { $0.contains("contracts") } && problems.contains { $0.contains("owner is required") }, problems.joined(separator: "; "))
        let (updated, notes) = StudioScenarioCompatibility.updated(scenario, spec: changed)
        studioCheck("SCN-04 an explicit update fills the new field and bumps the revision", updated.revision == 2 && notes.contains { $0.contains("owner") }
              && StudioScenarioCompatibility.problems(updated, spec: changed).isEmpty)
        studioCheck("the baseline is not changed by the check itself", scenario.revision == 1 && scenario.data?["projects"]?.first?["owner"] == nil)
        let presets = StudioScenarioCompatibility.presets(spec: spec, base: base)
        studioCheck("built-in populated, empty, loading and error states", presets.map(\.kind) == [.populated, .empty, .loading, .error])
        StudioStore.prepareLocalFolder(root)
        studioCheck("session data folder ignores itself in Git", (try? String(contentsOf: root.appendingPathComponent(".dde/studio/.gitignore"), encoding: .utf8))?.contains("*") == true)
        try! StudioStore.saveEnvironment(spec, root: root)
        studioCheck("environment round trip", StudioStore.loadEnvironment(root)?.rules == spec.rules && StudioStore.loadEnvironment(root)?.seed == spec.seed)
    }

    func checkDamagedFiles() {
        // Team-owned files that cannot be read, or that a newer MarkView wrote, are never replaced unseen (AR-36).
        let scenarioFile = root.appendingPathComponent(".markview/studio/scenarios/long-names.json")
        let cut = Data("{ \"id\": \"Long names!\", ".utf8)
        try! cut.write(to: scenarioFile)
        studioCheck("damaged scenario: it is left out of the list and left as it is",
              StudioStore.loadScenarios(root).isEmpty && StoreFixture.bytes(scenarioFile) == cut)
        try! StudioStore.saveScenario(scenario, root: root)
        studioCheck("damaged scenario: a save keeps the old bytes in a dated backup",
              StoreFixture.backups(of: scenarioFile).count == 1 && StoreFixture.bytes(StoreFixture.backups(of: scenarioFile)[0]) == cut
              && StudioStore.loadScenarios(root) == [scenario])
        try! StudioStore.saveScenario(scenario, root: root)
        studioCheck("a scenario that reads makes no further backup", StoreFixture.backups(of: scenarioFile).count == 1)
    }

    func checkNewerEnvironment() throws {
        let environmentFile = StudioStore.environmentURL(root)
        var future: StudioEnvironmentSpec = spec
        future.schemaVersion = StudioEnvironmentSpec.currentSchemaVersion + 1
        try! StudioStore.save(future, to: environmentFile)
        let futureBytes = StoreFixture.bytes(environmentFile)
        refused = false
        do { try StudioStore.saveEnvironment(spec, root: root) } catch is PlainJSONFile.NewerVersion { refused = true } catch {}
        studioCheck("newer environment: it is not read as the current one", StudioStore.loadEnvironment(root) == nil)
        studioCheck("newer environment: a save is refused and the file stays as it is",
              refused && StoreFixture.bytes(environmentFile) == futureBytes && StoreFixture.backups(of: environmentFile).isEmpty)
        let halfEnvironment = Data(#"{"schemaVersion":1,"entities":["#.utf8)
        try! halfEnvironment.write(to: environmentFile)
        studioCheck("damaged environment: it reads as none and is left as it is",
              StudioStore.loadEnvironment(root) == nil && StoreFixture.bytes(environmentFile) == halfEnvironment)
        try! StudioStore.saveEnvironment(spec, root: root)
        studioCheck("damaged environment: a save keeps the old bytes in a dated backup and replaces it",
              StoreFixture.backups(of: environmentFile).count == 1 && StoreFixture.bytes(StoreFixture.backups(of: environmentFile)[0]) == halfEnvironment
              && StudioStore.loadEnvironment(root)?.rules == spec.rules)
    }

    func checkNewerScreenBook() throws {
        var book = StudioScreenBook()
        book.version = StudioScreenBook.currentVersion + 1
        let bookFile = StudioStore.screensURL(root, appFolder: "")
        try! StudioStore.save(book, to: bookFile, version: nil)
        let bookBytes = StoreFixture.bytes(bookFile)
        refused = false
        do { try StudioStore.saveScreenBook(StudioScreenBook(), root: root) } catch is PlainJSONFile.NewerVersion { refused = true } catch {}
        studioCheck("newer screen book: it is not read, a save is refused and the file stays as it is",
              StudioStore.loadScreenBook(root, appFolder: "") == nil && refused && StoreFixture.bytes(bookFile) == bookBytes)
    }
}
