import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension ResearchMapTranslationHostTests {
    @MainActor func testDeepResearchClaimVerificationAndAllFourScenarios() async {
        let suite = DeepResearchSuite()
        defer { suite.removeSandbox() }
        await suite.run()
    }
}

/// Claim verification of a research and the four ways a research runs, against a scripted assistant.
@MainActor
final class DeepResearchSuite {
    let fm = FileManager.default
    let sandbox: URL
    let claude = CLITool(rawValue: "claude")!
    let copilot = CLITool(rawValue: "copilot")!
    let prompts = ScriptedPrompts()
    let assistant = ScriptedResearchAssistant()
    var findings: [String] = []
    var documentChecks: [ResearchClaimVerifier.ClaimCheck] = []

    init() {
        sandbox = fm.temporaryDirectory.appendingPathComponent("deep-research-tests-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: sandbox, withIntermediateDirectories: true)
    }

    func removeSandbox() {
        try? fm.removeItem(at: sandbox)
    }

    func check(_ condition: Bool, _ label: String, line: UInt = #line) {
        XCTAssertTrue(condition, label, line: line)
    }

    func write(_ text: String, to url: URL) {
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    func exists(_ rel: String) -> Bool {
        fm.fileExists(atPath: sandbox.appendingPathComponent(rel).path)
    }

    func run() async {
        writeLaunchSource()

        // 1. Deterministic & verdict-based claim-content verification (REQ-008)
        checkDocumentClaimPreparation()
        checkDocumentClaimVerdicts()

        // 2. Incomplete context extraction for Retry incomplete part
        checkIncompleteContext()

        // 3. Map claim-content verification (REQ-008)
        checkMapClaims()

        // 4. DEC-013 explicit substitution confirmation in ResearchJobs.resolveProfile
        let host = ResearchMapFixtureWindow()
        let project = StubProject(root: sandbox, aiProjectTracksRoot: true)
        let tasks = TaskBag()
        let controller = ResearchMapController(host: host, project: project, tasks: tasks, prompts: prompts)
        let jobs = controller.jobs
        let savedProjectAI = Settings.standard.value(Setting.projectAI)
        let webDisabledKey = ResearchSettings.webDisabledKey(sandbox)
        let savedWebDisabled = Settings.standard.value(webDisabledKey)
        defer {
            Settings.standard.set(savedProjectAI, for: Setting.projectAI)
            Settings.standard.set(savedWebDisabled, for: webDisabledKey)
            AIAssistantRunner.setTestRunner(nil)
            tasks.cancelAll()
        }
        checkRepositoryWebOptOut(jobs, webDisabledKey: webDisabledKey)
        checkProviderSubstitution(jobs, webDisabledKey: webDisabledKey)

        // 5. End-to-end execution of ALL FOUR Research scenarios (S1, S2, S3, S4)
        ProjectAIChoice.update(sandbox) { $0.backend = claude.rawValue }
        Settings.standard.set(true, for: webDisabledKey)
        installScriptedAssistant()

        await checkNewResearch(jobs)
        await checkDeepenedResearch(jobs)
        await checkRetriedResearch(jobs)
        await checkCommentedResearch(jobs)
        checkExecutedStages()
    }
}
