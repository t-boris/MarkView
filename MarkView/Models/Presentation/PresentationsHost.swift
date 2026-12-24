import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The Presentations tool of a window (interactive-project-presentation): the project's saved presentations, the one being read
/// and the reader's path in it, and the generations running in the background. A generation is a task of the host's `TaskBag`:
/// cancelling it, closing the folder and closing the window end it, and a generation that did not finish saves nothing (DEC-007).
@MainActor
final class PresentationsHost: ObservableObject {
    /// What the tab shows.
    enum Screen: Equatable {
        case list
        /// The first overview of a new presentation is being generated; there is no deck to read yet.
        case creating
        case reader(String)
    }

    /// What a topic shows on a slide (REQ-003).
    enum TopicState: Equatable {
        case idle, generating, ready
        case failed(String)
    }

    /// The presentation whose first overview is being generated: it is in no list and on no disk until the overview is complete.
    struct Creating: Equatable {
        let id: String
        let name: String
    }

    /// A topic the reader asked for in one presentation.
    struct TopicRequest: Equatable {
        let topic: String
        /// The slide the request came from, for the reader who has moved on.
        let deckTitle: String
        let slide: Int
        /// Tells this request from an earlier one for the same topic that was cancelled.
        var token = UUID()
    }

    /// How the reader came to the slide on screen, said once above it.
    enum Arrival: Equatable {
        /// Returned from the deck of `topic` to the slide it was opened from.
        case returned(slide: Int, from: String)
        /// The saved path and slide positions of a presentation were put back.
        case restored
    }

    /// What a finished regeneration did to the child decks.
    struct RegenerationResult: Equatable {
        let deckTitle: String
        let slides: Int
        let change: PresentationReattachment
    }

    /// How many topic decks of one window generate at the same time; a further request has to wait for one of them.
    static let topicLimit = CLICompletion.sideBySide

    @Published private(set) var presentations: [Presentation] = []
    /// The reader's path of each presentation, by its identifier.
    @Published private(set) var paths: [String: [ReaderStep]] = [:]
    @Published private(set) var screen: Screen = .list
    @Published private(set) var creating: Creating?
    /// The presentation added in this session, marked in the list.
    @Published private(set) var added: String?
    /// The topics being generated, by presentation and topic key.
    @Published private(set) var requests: [String: [String: TopicRequest]] = [:]
    /// The topics whose generation failed, with the reason; nothing is saved for them.
    @Published private(set) var failures: [String: [String: String]] = [:]
    /// The decks being regenerated, by presentation.
    @Published private(set) var regenerating: [String: [String: UUID]] = [:]
    /// The decks whose sources changed since they were generated, by presentation.
    @Published private(set) var stale: [String: Set<String>] = [:]
    @Published private(set) var arrival: Arrival?
    @Published private(set) var regenerated: [String: RegenerationResult] = [:]
    /// What went wrong last (a failed overview, a file that cannot be read, a write that failed).
    @Published var problem: String?

    private(set) var root: URL?
    private let project: any ProjectProviding
    private let generator: PresentationGenerator
    private let tasks = TaskBag()
    private let disk = PresentationDisk()

    init(project: any ProjectProviding, generator: PresentationGenerator = PresentationGenerator()) {
        self.project = project
        self.generator = generator
    }

    // MARK: The project

    /// What opening the tab does: the saved presentations of the folder are read.
    func prepare(_ root: URL) { setRoot(root) }

    /// The folder finished opening.
    func projectOpened(_ root: URL) { setRoot(root) }

    /// The window lets go of its folder: what was being generated for it stops and saves nothing.
    func projectClosed() { setRoot(nil) }

    /// The window closes.
    func close() { tasks.cancelAll() }

    private func setRoot(_ url: URL?) {
        guard url?.standardizedFileURL != root?.standardizedFileURL else { return }
        tasks.cancelAll()
        root = url
        presentations = []
        paths = [:]
        screen = .list
        creating = nil
        added = nil
        requests = [:]
        failures = [:]
        regenerating = [:]
        stale = [:]
        arrival = nil
        regenerated = [:]
        problem = nil
        guard let url else { return }
        tasks.store(Task { [weak self] in
            let loaded = await Self.load(url)
            guard let self, !Task.isCancelled, self.root == url else { return }
            self.presentations = loaded.presentations
            self.paths = loaded.paths
            if !loaded.problems.isEmpty { self.problem = loaded.problems.joined(separator: "\n") }
        }, for: "load")
    }

    private nonisolated static func load(_ root: URL) async -> PresentationFiles.Loaded {
        PresentationFiles(root: root).loadAll()
    }

    /// The saves asked for so far are on disk (the tests and the window's shutdown wait for this).
    func settle() async { await disk.settle() }

    /// The assistant the project's content is sent to, as the notice names it (DEC-010).
    var providerName: String { AIAssistantPreferences.backend(project: project.aiProject ?? root).displayName }

    // MARK: Reading the state

    func presentation(_ id: String) -> Presentation? { presentations.first { $0.id == id } }

    var open: Presentation? {
        guard case .reader(let id) = screen else { return nil }
        return presentation(id)
    }

    /// The reader's path in a presentation, valid for its decks as they are now.
    func path(of presentation: Presentation) -> [ReaderStep] {
        ReaderPath.restored(paths[presentation.id] ?? [], in: presentation)
    }

    /// What `topic` shows on the slides of a presentation: the same on every slide that mentions it.
    func state(of topic: String, in presentation: Presentation) -> TopicState {
        let key = PresentationTopics.key(topic)
        if presentation.deck(forTopic: topic) != nil { return .ready }
        if requests[presentation.id]?[key] != nil { return .generating }
        if let reason = failures[presentation.id]?[key] { return .failed(reason) }
        return .idle
    }

    /// The topics the reader knows of in a presentation beyond the suggested ones: the saved decks and this session's requests.
    func knownTopics(in presentation: Presentation) -> [String] {
        presentation.decks.compactMap(\.topic) + (requests[presentation.id]?.values.map(\.topic) ?? [])
            + Array((failures[presentation.id] ?? [:]).keys)
    }

    /// Whether content of the project is being sent to the provider for this presentation right now.
    func isGenerating(in id: String) -> Bool {
        !(requests[id] ?? [:]).isEmpty || !(regenerating[id] ?? [:]).isEmpty
    }

    // MARK: The list

    func showList() {
        screen = .list
        arrival = nil
    }

    /// Opens a saved presentation where the reader left it. Nothing is generated.
    func open(_ id: String) {
        guard let presentation = presentation(id) else { return }
        let path = path(of: presentation)
        paths[id] = path
        screen = .reader(id)
        arrival = path.count > 1 || path.first?.slide != 0 ? .restored : nil
        checkStaleness(of: id)
    }

    /// Returns to the presentation being created.
    func showCreation() {
        if creating != nil { screen = .creating }
    }

    /// The name a new presentation gets: the day it is made, and a number when the day already has one.
    static func defaultName(existing: [String], now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "d MMM"
        let base = "Project tour · " + formatter.string(from: now)
        var name = base, number = 2
        while existing.contains(name) {
            name = "\(base) (\(number))"
            number += 1
        }
        return name
    }

    /// The longest name a presentation can be given.
    static let nameLimit = 80

    /// Gives a presentation another name. An empty name, and the name another presentation of the project has, are refused:
    /// each presentation keeps a name of its own. Returns whether the name was taken.
    @discardableResult
    func rename(_ id: String, to text: String) -> Bool {
        guard let root, var presentation = presentation(id) else { return false }
        let name = String(text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces).prefix(Self.nameLimit))
        guard !name.isEmpty else { return false }
        guard name != presentation.name else { return true }
        guard !presentations.contains(where: { $0.id != id && $0.name == name }) && creating?.name != name else {
            problem = "Another presentation is named “\(name)”. Choose a different name."
            return false
        }
        presentation.name = name
        let renamed = presentation
        replace(renamed)
        write("the presentation") { try PresentationFiles(root: root).save(renamed) }
        return true
    }

    /// Removes a presentation from the list and its folder from the project. What is being generated for it stops and saves
    /// nothing; the other presentations are not touched.
    func delete(_ id: String) {
        guard let root, presentation(id) != nil else { return }
        for key in (requests[id] ?? [:]).keys { tasks.cancel(key: Self.topicTask(id, key)) }
        for deck in (regenerating[id] ?? [:]).keys { tasks.cancel(key: Self.regenerationTask(id, deck)) }
        tasks.cancel(key: "stale-\(id)")
        presentations.removeAll { $0.id == id }
        paths[id] = nil
        requests[id] = nil
        failures[id] = nil
        regenerating[id] = nil
        stale[id] = nil
        regenerated[id] = nil
        if added == id { added = nil }
        if screen == .reader(id) { showList() }
        write("the list of presentations") { try PresentationFiles(root: root).remove(id) }
    }

    static func topicTask(_ id: String, _ key: String) -> String { "topic-\(id)-\(key)" }
    static func regenerationTask(_ id: String, _ deck: String) -> String { "regenerate-\(id)-\(deck)" }

    // MARK: Moving through a presentation

    func move(by delta: Int) {
        guard let presentation = open else { return }
        setPath(ReaderPath.moved(path(of: presentation), by: delta, in: presentation), of: presentation.id)
        arrival = nil
    }

    /// Returns one level: to the slide the reader opened the current deck from.
    func back() {
        guard let presentation = open else { return }
        let path = path(of: presentation)
        guard path.count > 1, let left = path.last.flatMap({ presentation.deck($0.deckID) }) else { return }
        let returned = ReaderPath.returned(path)
        setPath(returned, of: presentation.id)
        arrival = .returned(slide: (returned.last?.slide ?? 0) + 1, from: left.title)
    }

    /// Returns to a level of the path (0 is its first deck).
    func back(toLevel level: Int) {
        guard let presentation = open else { return }
        let path = path(of: presentation)
        guard level < path.count - 1 else { return }
        setPath(ReaderPath.returned(path, toLevel: level), of: presentation.id)
        arrival = nil
    }

    /// Opens the saved deck of a topic from the slide the reader is on. Nothing is generated.
    func enter(_ topic: String) {
        guard let presentation = open, let deck = presentation.deck(forTopic: topic) else { return }
        setPath(ReaderPath.entering(deck.id, from: path(of: presentation)), of: presentation.id)
        arrival = nil
        checkStaleness(of: presentation.id)
    }

    /// Shows a deck picked from the list of a presentation's decks. Nothing is generated.
    func show(_ deckID: String, in id: String) {
        guard let presentation = presentation(id), presentation.deck(deckID) != nil else { return }
        screen = .reader(id)
        setPath(ReaderPath.route(to: deckID, in: presentation, from: path(of: presentation)), of: id)
        arrival = nil
        checkStaleness(of: id)
    }

    func setPath(_ path: [ReaderStep], of id: String) {
        guard paths[id] != path else { return }
        paths[id] = path
        guard let root else { return }
        write("the reader's place") { try PresentationFiles(root: root).save(path: path, of: id) }
    }

    // MARK: What the generations change

    func replace(_ presentation: Presentation) {
        if let index = presentations.firstIndex(where: { $0.id == presentation.id }) {
            presentations[index] = presentation
        } else {
            presentations.insert(presentation, at: 0)
        }
    }

    /// Writes the pictures of a generated deck, then the presentation that names them.
    func save(_ presentation: Presentation, media: [(file: String, data: Data)], unused: [String] = []) {
        guard let root else { return }
        let files = PresentationFiles(root: root)
        let id = presentation.id
        write("the presentation") {
            for picture in media { try files.saveMedia(picture.data, as: picture.file, of: id) }
            try files.save(presentation)
            files.removeMedia(unused, of: id)
        }
    }

    private func write(_ what: String, _ work: @escaping @Sendable () throws -> Void) {
        disk.write(work) { [weak self] error in
            self?.problem = "Could not save \(what): \(error.localizedDescription)"
        }
    }

    func checkStaleness(of id: String) {
        guard let root, let presentation = presentation(id) else { return }
        tasks.store(Task { [weak self] in
            let changed = await PresentationProjectScan.staleDecks(of: presentation, root: root)
            guard let self, !Task.isCancelled, self.root == root else { return }
            self.stale[id] = changed
        }, for: "stale-\(id)")
    }

    func dismissRegenerationResult(of id: String) { regenerated[id] = nil }

    // MARK: State the generation extensions change

    func begin(_ creating: Creating) {
        self.creating = creating
        screen = .creating
        problem = nil
    }

    func endCreation(showing id: String?) {
        let wasWatching = screen == .creating
        creating = nil
        if wasWatching { screen = id.map(Screen.reader) ?? .list }
    }

    func markAdded(_ id: String) { added = id }
    func setRequest(_ request: TopicRequest?, key: String, in id: String) { requests[id, default: [:]][key] = request }
    func setFailure(_ reason: String?, key: String, in id: String) { failures[id, default: [:]][key] = reason }
    func setRegenerating(_ run: UUID?, deck: String, in id: String) { regenerating[id, default: [:]][deck] = run }
    func setRegenerated(_ result: RegenerationResult, in id: String) { regenerated[id] = result }
    func markFresh(_ deck: String, in id: String) { stale[id]?.remove(deck) }

    var generation: PresentationGenerator { generator }
    var bag: TaskBag { tasks }
    var aiProject: URL? { project.aiProject }
}

/// Writes the host's saves one after another, off the main thread and in the order they were asked for, so the reader's place of a
/// moment ago never lands on top of the newer one. The writer task lives as long as the host and ends when the host is released.
@MainActor
final class PresentationDisk {
    private struct Job: Sendable {
        let work: @Sendable () throws -> Void
        let failed: @MainActor @Sendable (Error) -> Void
    }

    private let jobs: AsyncStream<Job>.Continuation
    private var writer: Task<Void, Never>?

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: Job.self)
        jobs = continuation
        writer = Task.detached(priority: .utility) {
            for await job in stream {
                do {
                    try job.work()
                } catch {
                    await job.failed(error)
                }
            }
        }
    }

    deinit { jobs.finish() }

    /// Queues `work`; `failed` is told on the main actor when it throws.
    func write(_ work: @escaping @Sendable () throws -> Void, failed: @escaping @MainActor @Sendable (Error) -> Void) {
        jobs.yield(Job(work: work, failed: failed))
    }

    /// Returns when everything asked for before this call is written.
    func settle() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            jobs.yield(Job(work: { done.resume() }, failed: { _ in }))
        }
    }
}
