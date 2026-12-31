import Foundation
import AppKit
import MarkViewCore
import XCTest
@testable import MarkView

final class FeatureFlowAssistantSpy: AssistantProviding, AssistantPrompting {
    let session: TerminalSession
    var sends = true
    var assistantIsBusy = false
    private(set) var sent: [(prompt: String, submit: Bool, terminal: TerminalSession)] = []
    var currentAssistant: CLICompletion.Assistant? { nil }
    var sessions: [TerminalSession] { [session] }
    var shownID: UUID? { session.id }
    init(root: URL) { session = TerminalSession(directory: root, profile: .assistant(CLITool(rawValue: "claude")!)) }
    func liveModelReported(_ model: String, terminalID: UUID) {}
    func openAITerminal(_ profile: TerminalProfile, resuming: Bool, model: String?) -> TerminalSession? { nil }
    func showAIConsole() {}
    func sendToAssistant(submit: Bool, to terminal: TerminalSession?, promptFor: (TerminalSession) -> String?) -> TerminalSession? {
        guard sends else { return nil }
        let target = terminal ?? session
        guard let prompt = promptFor(target) else { return nil }
        sent.append((prompt, submit, target))
        return target
    }
}

@MainActor
final class FeatureFlowTabsSpy: FeatureFlowTabs {
    var activeTab: OpenTab?
    private(set) var opened: [URL] = []
    private(set) var pages: [URL] = []
    func openFile(_ url: URL) { opened.append(url) }
    func openFile(_ url: URL, inPlaceOf previous: URL?) { opened.append(url) }
    func openHTML(_ url: URL) { pages.append(url) }
    func showGitHubTab(_ item: GitHubItem, root: URL) {}
    func reloadChangedOpenFiles(all: Bool) async {}
}

actor FeatureIntakeFixture {
    /// `holdAfterIntake`: the intake's own call is answered, and every later call waits until the mode changes.
    enum Mode { case answer, bugAnswer, delayedAnswer, text, fail, wait, holdAfterIntake }
    var mode: Mode = .answer
    var requests: [CLICompletion.Request] = []
    var cancellations = 0
    func setMode(_ mode: Mode) { self.mode = mode }
    func count() -> Int { requests.count }
    func lastRequest() -> CLICompletion.Request? { requests.last }
    /// The first call of a work: an intake's label ends in the key of its own making.
    func firstRequest(labelled work: String) -> CLICompletion.Request? { requests.first { $0.label.hasPrefix(work) } }
    func cancellationCount() -> Int { cancellations }
    private static func answer() throws -> CLICompletion.Result {
        let object: [String: Any] = ["title": "Fixture feature", "idea": "A fixture", "problem": "A problem", "scope": "A scope",
                                     "analysis": "An analysis", "assumptions": [], "acceptance_criteria": ["It works"],
                                     "changes_ui": false]
        return try CLICompletion.Result(text: "", structured: object, inputTokens: 0, outputTokens: 0, costUSD: nil)
    }
    private static func bugAnswer() throws -> CLICompletion.Result {
        try CLICompletion.Result(text: "", structured: ["title": "Fixture bug", "summary": "A fixture", "severity": "medium",
                                                         "questions": []],
                                 inputTokens: 0, outputTokens: 0, costUSD: nil)
    }
    /// A run that answers leaves its call in the usage ledger and names it in its result, as `CLICompletion.run` does.
    func run(_ request: CLICompletion.Request, _ delta: (@Sendable (String) -> Void)?,
             _ activity: (@Sendable (CLICompletion.Activity) -> Void)?) async throws -> CLICompletion.Result {
        let record = AssistantCallRecord(request, tool: request.tool, model: request.model)
        var result = try await answer(request, activity)
        record.ended(.ok)
        result.usageKey = record.key
        return result
    }

    private func answer(_ request: CLICompletion.Request,
                        _ activity: (@Sendable (CLICompletion.Activity) -> Void)?) async throws -> CLICompletion.Result {
        requests.append(request)
        switch mode {
        case .answer:
            return try Self.answer()
        case .bugAnswer:
            return try Self.bugAnswer()
        case .delayedAnswer:
            try await Task.sleep(nanoseconds: 200_000_000)
            return try request.label.hasPrefix("intake:bug") ? Self.bugAnswer() : Self.answer()
        case .text:
            return try CLICompletion.Result(text: "Fixture answer", structured: nil, inputTokens: 0, outputTokens: 0, costUSD: nil)
        case .fail:
            throw NSError(domain: "FeatureIntakeFixture", code: 7, userInfo: [NSLocalizedDescriptionKey: "fixture failure"])
        case .wait:
            activity?(.read("README.md"))
            do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { cancellations += 1; throw error }
            throw CancellationError()
        case .holdAfterIntake:
            if !request.label.hasPrefix("intake:") {
                while mode == .holdAfterIntake { try await Task.sleep(nanoseconds: 10_000_000) }
            }
            return try Self.answer()
        }
    }
}

/// Delivers a prompt to the terminal it is asked for, else to `target`, which a test switches between recipients.
@MainActor
final class FeatureFlowRoutingSpy: AssistantProviding, AssistantPrompting {
    var target: TerminalSession
    var sends = true
    var assistantIsBusy = false
    private(set) var sent: [(prompt: String, submit: Bool, terminal: TerminalSession)] = []
    var currentAssistant: CLICompletion.Assistant? { nil }
    var sessions: [TerminalSession] { [target] }
    var shownID: UUID? { target.id }
    init(target: TerminalSession) { self.target = target }
    func liveModelReported(_ model: String, terminalID: UUID) {}
    func openAITerminal(_ profile: TerminalProfile, resuming: Bool, model: String?) -> TerminalSession? { nil }
    func showAIConsole() {}
    func sendToAssistant(submit: Bool, to terminal: TerminalSession?, promptFor: (TerminalSession) -> String?) -> TerminalSession? {
        guard sends else { return nil }
        let chosen = terminal ?? target
        guard let prompt = promptFor(chosen) else { return nil }
        sent.append((prompt, submit, chosen))
        return chosen
    }
}

/// Runs git in the fixture repository `root` with a fixed identity and no hooks; the trimmed standard output.
@MainActor
func runFixtureGit(_ args: [String], in root: URL) async throws -> String {
    let result = await GitHubClient.execute(["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"] + args,
                                            in: root, git: true)
    guard result.status == 0 else { throw NSError(domain: "LocalGitFixture", code: Int(result.status), userInfo: [NSLocalizedDescriptionKey: result.stderr]) }
    return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Polls until `condition` holds or five seconds pass; the answer is the condition's last value.
@MainActor
func featureFlowWait(_ condition: () -> Bool) async throws -> Bool {
    for _ in 0..<500 {
        if condition() { return true }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    return condition()
}

/// Opens `root` as a person would, then puts the last folder and the recent projects of the settings back.
@MainActor
func openKeepingFolderHistory(_ window: WorkspaceManager, _ root: URL) {
    let settings = Settings.standard
    let previousFolder = settings.stored(Setting.lastFolder)
    let previousProjects = settings.stored(Setting.recentProjects)
    window.project.beginOpening(root)
    if let previousFolder { settings.set(previousFolder, for: Setting.lastFolder) } else { settings.remove(Setting.lastFolder) }
    if let previousProjects { settings.set(previousProjects, for: Setting.recentProjects) } else { settings.remove(Setting.recentProjects) }
}
