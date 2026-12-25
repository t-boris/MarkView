import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Resolved launch profile and web-search policy for one research job (REQ-006, DEC-013).
struct ResolvedResearchProfile: Equatable, Sendable {
    var tool: CLITool
    var webAllowed: Bool
    var webUnavailable: String?
    var webNote: String?

    var webTuple: (allowed: Bool, unavailable: String?, note: String?) {
        (webAllowed, webUnavailable, webNote)
    }
}

/// Research jobs of one window: new research, follow-ups, retries and comments, each a
/// cancellable headless agent run (DEC-012) over the repository. Owned by `ResearchMapController`; every job's task is
/// also in the window's `TaskBag`, so closing the folder or the window stops them.
@MainActor
final class ResearchJobs: ObservableObject {
    struct Job: Identifiable {
        enum Kind { case research, followUp, comment, map, mapDevelop, mapContinue, mapDescribe, mapCorrect, mapInvestigate, mapDraw, mapTranslate, mapReport }
        let id = UUID()
        let kind: Kind
        /// The research document the job writes.
        let file: URL
        /// What the bar shows ("Research: <question>").
        let title: String
        let started = Date()
        var step = "Starting"
        fileprivate var task: Task<Void, Never>?
    }

    /// The "Continue / deepen" sheet to show (ContentView presents it).
    struct FollowUpRequest: Identifiable {
        let id = UUID()
        let file: URL
    }

    @Published private(set) var jobs: [Job] = []
    /// The last problem to show in the bar (cleared by the user or the next job).
    @Published var message: String?
    @Published var followUp: FollowUpRequest?

    /// The window the jobs read the open documents of, the open project (its folder and database) and the map files they write.
    private(set) weak var host: ResearchHost?
    let project: any ProjectProviding
    private(set) weak var maps: ResearchMapController?
    private let tasks: TaskBag
    let prompts: any UserPrompts

    init(host: ResearchHost?, project: any ProjectProviding, maps: ResearchMapController, tasks: TaskBag,
         prompts: any UserPrompts = NoPrompts()) {
        self.host = host
        self.project = project
        self.maps = maps
        self.tasks = tasks
        self.prompts = prompts
    }

    /// Resolves the actual assistant tool and web capability for a research run under repository settings
    /// and DEC-013 explicit substitution confirmation. Returns `nil` when cancelled or blocked.
    func resolveProfile(root: URL, taskName: String,
                        isAvailable: (CLITool) -> Bool = { CLIToolLocator.resolve($0) != nil }) -> ResolvedResearchProfile? {
        let selected = AIAssistantPreferences.backend(project: root)
        if ResearchSettings.isWebDisabled(root) {
            return ResolvedResearchProfile(
                tool: selected,
                webAllowed: false,
                webUnavailable: nil,
                webNote: "Web search: disabled for this repository, so the research is repository-only."
            )
        }
        let need = AgentCapabilityResolver.Need(
            selected: selected,
            capability: .backgroundWebSearch,
            taskName: taskName,
            canProceedWithoutCapability: true,
            fallbackDescription: "the research will stay repository-only with web gaps noted")
        switch AgentCapabilityResolver.resolve(need, prompts: prompts, isAvailable: isAvailable) {
        case .proceed(let tool, let available, let limitation):
            let unavailable = available ? nil : "web search unavailable (\(limitation ?? "\(tool.displayName) has no web access")), so the findings are repository-only"
            return ResolvedResearchProfile(tool: tool, webAllowed: available, webUnavailable: unavailable, webNote: nil)
        case .blocked(let reason):
            message = reason
            return nil
        case .cancelled:
            return nil
        }
    }

    func isRunning(on file: URL) -> Bool {
        jobs.contains { $0.file.standardizedFileURL == file.standardizedFileURL }
    }

    func cancel(_ id: UUID) {
        jobs.first { $0.id == id }?.task?.cancel()
    }

    // MARK: - New research

    // A new research is a mind map (feature mind-map, DEC-001): `start` is in ResearchMapJobs.swift. The
    // report format below stays for the follow-ups and comments of existing research documents.

    /// A job rewrote `file` on disk: the tab that shows it takes the new text. A tab with unsaved edits that conflict is left as it was and
    /// the person is told to reload it.
    func documentRewritten(_ file: URL, content: String, applyToEdited: (String) -> String?) {
        guard host?.researchDocumentChanged(file, content: content, applyToEdited: applyToEdited) == false else { return }
        message = "\(file.lastPathComponent) was updated on disk, but its tab has unsaved edits that conflict; reload it to see the AI's change."
    }

    // MARK: - Running

    /// Adds a job to the bar and runs `body`; its return value is the message to show (nil = none).
    func launch(kind: Job.Kind, file: URL, title: String, body: @escaping (JobHandle) async -> String?) {
        message = nil
        var job = Job(kind: kind, file: file, title: title)
        let handle = JobHandle(id: job.id, owner: self)
        let task = Task { [weak self] in
            let assumed = AssumptionCollector()
            let result = await AssumptionCollector.$current.withValue(assumed) { await body(handle) }
            if let root = self?.project.root { AssistantAssumptions.shared.keep(assumed, for: file, in: root, outdated: .none) }
            self?.jobs.removeAll { $0.id == handle.id }
            if let result { self?.message = result }
        }
        job.task = task
        tasks.store(task, for: "research.job.\(job.id)")
        jobs.append(job)
    }

    func setStep(_ step: String, for id: UUID) {
        // Every token of the answer reports the same step: publish only a change, or the views redraw per token.
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].step != step else { return }
        jobs[index].step = step
    }

    /// Web search for this run: allowed unless the repository opted out or the actual launch profile has none (REQ-006).
    static func web(_ root: URL, tool: CLITool? = nil) -> (allowed: Bool, unavailable: String?, note: String?) {
        if ResearchSettings.isWebDisabled(root) {
            return (false, nil, "Web search: disabled for this repository, so the research is repository-only.")
        }
        let resolved = tool ?? AIAssistantPreferences.backend(project: root)
        if !resolved.launchCapabilities.backgroundWebSearch {
            return (false, "web search unavailable (\(resolved.displayName)'s background launch profile has no web search), so the findings are repository-only", nil)
        }
        return (true, nil, nil)
    }

    static func incompleteReason(_ outcome: JobOutcome, web: (allowed: Bool, unavailable: String?, note: String?)) -> String? {
        let reasons = [outcome.failure, outcome.webRefused, web.unavailable].compactMap { $0 }
        return reasons.isEmpty ? nil : reasons.joined(separator: "; ")
    }

    /// The first line, cut at a word boundary after at most 90 characters.
    static func title(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count > 90 else { return trimmed }
        let head = trimmed.prefix(90)
        let cut = head.lastIndex(of: " ").map { head[..<$0] } ?? head
        return cut.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "…"
    }

    nonisolated static func relative(_ url: URL, to root: URL) -> String? {
        let base = root.standardizedFileURL.path + "/"
        let path = url.standardizedFileURL.path
        return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : nil
    }

    static func existsIn(_ root: URL) -> (String) -> Bool {
        { path in
            guard !path.hasPrefix("/"), !path.contains("..") else { return false }
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path, isDirectory: &isDir) && !isDir.boolValue
        }
    }

    /// `file`, or the next `-2`, `-3`, … name when it exists by now.
    static func freeFile(_ file: URL, root: URL) -> URL {
        guard FileManager.default.fileExists(atPath: file.path) else { return file }
        let base = file.deletingPathExtension().path
        var n = 2
        while FileManager.default.fileExists(atPath: "\(base)-\(n).md") { n += 1 }
        return URL(fileURLWithPath: "\(base)-\(n).md")
    }

    /// Attachments go to docs/research/assets/<doc-id>/ (DEC-009); returns their workspace paths.
    static func copyAttachments(_ urls: [URL], root: URL, id: String) -> [String] {
        guard !urls.isEmpty else { return [] }
        let folder = root.appendingPathComponent("\(ResearchDocument.folder)/assets/\(id)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            // Every copy below then fails and is left out of the returned paths.
            AppLog.workspace.error("could not create the research attachments folder (code \((error as NSError).code))")
        }
        return urls.compactMap { url in
            var target = folder.appendingPathComponent(url.lastPathComponent)
            var n = 2
            while FileManager.default.fileExists(atPath: target.path) {
                target = folder.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent)-\(n).\(url.pathExtension)")
                n += 1
            }
            guard (try? FileManager.default.copyItem(at: url, to: target)) != nil else { return nil }
            return relative(target, to: root)
        }
    }
}
