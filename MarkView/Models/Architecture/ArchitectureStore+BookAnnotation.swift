import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Annotating the book

extension ArchitectureStore {
    /// Chapters annotated in one Analyze; the rest wait for "Describe remaining chapters".
    private static let maxBookCalls = 150
    private static let bookConcurrency = 4

    /// What every chapter call of one annotation shares.
    private struct BookRun: Sendable {
        let book: BookAnnotator.Book
        let root: URL
        let db: SemanticDatabase?
        let slots: SideBySide.Slots?
    }

    /// The docs view as annotated so far, and the levels the answers gave, by rating key.
    private struct BookDraft {
        var view: ArchView
        var levels: [String: String] = [:]

        mutating func apply(_ answer: [String: Any], job: BookAnnotator.Job, lines: [String]) {
            let result = BookAnnotator.apply(answer, job: job, to: view, lines: lines)
            view = result.view
            levels.merge(result.importance) { first, _ in first }
        }
    }

    private func annotateBookJob(_ job: BookAnnotator.Job, index: Int,
                                 run: BookRun) async throws -> (Int, AIRawJSONObject?, [String]) {
        let root = run.root
        let lines = await Task.detached(priority: .userInitiated) { () -> [String] in
            ((try? String(contentsOf: root.appendingPathComponent(job.chapter.path), encoding: .utf8)) ?? "")
                .editorLines.map(String.init)
        }.value
        guard !lines.isEmpty else { return (index, nil, []) }
        let built = BookAnnotator.request(job: job, book: run.book, lines: lines)
        var request = CLICompletion.Request(project: project, prompt: built.prompt, systemPrompt: built.system, jsonSchema: built.schema)
        request.timeout = job.chapter.isLarge ? 240 : 120
        request.detail = job.chapter.path
        do {
            // Call ids of their own (the deployment map is 100, the parts 900 on), so each call's answer is counted once.
            let options = XRayCallOptions(slots: run.slots, accept: { BookAnnotator.isUsable($0, job: job) })
            let answer = try await xrayCall(request, as: .xrayBook, root: root, db: run.db, call: 1000 + index, options: options)
            return (index, try BookAnnotator.isUsable(answer, job: job) ? AIRawJSONObject(answer) : nil, lines)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // The first problem stays: in Analyze the other stages run meanwhile.
            self.error = self.error ?? "Could not annotate \((job.chapter.path as NSString).lastPathComponent): \(error.localizedDescription)"
            return (index, nil, lines)
        }
    }

    /// `bookProgress` into `progress`, when the step on screen is the Book's.
    func showBookProgress() {
        guard let book = bookProgress, progress?.step == 4 || progress?.steps == 1 else { return }
        progress?.done = book.done
        progress?.total = book.total
        progress?.unit = "chapters"
        progress?.scope = book.scope
        if let current = book.current { progress?.current = current }
    }

    /// The calls of one annotation: the chapters to annotate, the most important first, split into windows.
    private static func bookJobs(for book: BookAnnotator.Book, edges: [ArchEdge], only: String?) -> [BookAnnotator.Job] {
        var pending = book.chapters.filter { chapter in
            only.map { chapter.path == $0 } ?? !chapter.isCurrent
        }
        // Front matter first, then the most linked-to, then the largest.
        var inDegree: [String: Int] = [:]
        for edge in edges where edge.kind == "links" { inDegree[String(edge.target.prefix { $0 != "#" }), default: 0] += edge.weight }
        pending.sort { a, b in
            if a.isFrontMatter != b.isFrontMatter { return a.isFrontMatter }
            let ia = inDegree[a.id] ?? 0, ib = inDegree[b.id] ?? 0
            if ia != ib { return ia > ib }
            return a.lines > b.lines
        }
        var jobs: [BookAnnotator.Job] = []
        for chapter in pending {
            for window in BookAnnotator.windows(for: chapter) {
                guard jobs.count < maxBookCalls else { break }
                jobs.append(BookAnnotator.Job(chapter: chapter, window: window))
            }
        }
        return jobs
    }

    /// Step 4 of Analyze, run from step 2 on beside the naming (and "Describe this chapter"): the AI writes what every chapter
    /// and section says, finds related sections and, for large chapters, lists the items they are made of. One call per chapter
    /// (windows for very long ones), answers applied as they land. `only` limits the work to one chapter path; nil annotates
    /// every chapter whose text or language changed since it was last annotated. `slots` is the limit shared with the rest of
    /// an Analyze.
    func annotateBook(root: URL, db: SemanticDatabase?, only: String?, slots: SideBySide.Slots?) async throws {
        bookProgress = nil
        guard let view = snapshot?.view("docs") else { return }
        let language = ActionOutputLanguage.current
        let book = BookAnnotator.Book(view: view, language: language)
        let jobs = Self.bookJobs(for: book, edges: view.edges, only: only)
        guard !jobs.isEmpty else { return }
        let chapterIds = Set(jobs.map(\.chapter.id))
        bookProgress = (done: 0, total: chapterIds.count, scope: only == nil ? "\(book.chapters.count) chapters" : nil, current: nil)
        showBookProgress()
        describing.formUnion(chapterIds)
        revision += 1
        defer { describing.subtract(chapterIds) }

        let run = BookRun(book: book, root: root, db: db, slots: slots)
        var draft = try await annotateChapters(jobs, of: view, run: run)

        // The parts and the book itself, from the chapter summaries.
        bookProgress?.current = "Describing the parts"
        showBookProgress()
        draft.view = try await describingParts(of: draft.view, language: language, run: run)
        publish(draft, save: true, db: db)
    }

    private func annotateChapters(_ jobs: [BookAnnotator.Job], of view: ArchView, run: BookRun) async throws -> BookDraft {
        var remaining = Dictionary(grouping: jobs, by: { $0.chapter.id }).mapValues(\.count)
        let total = remaining.count
        var landed = 0
        var draft = BookDraft(view: view)
        try await withThrowingTaskGroup(of: (Int, AIRawJSONObject?, [String]).self) { group in
            var nextJob = 0
            func startNext() {
                let index = nextJob
                nextJob += 1
                let job = jobs[index]
                group.addTask {
                    try await self.annotateBookJob(job, index: index, run: run)
                }
            }
            // Leave one slot for the interpretation while it prepares source evidence.
            let limit = run.slots == nil ? Self.bookConcurrency : max(1, Self.analysisSideBySide - 1)
            while nextJob < min(limit, jobs.count) { startNext() }
            for try await (i, answered, lines) in group {
                let answer = answered?.dictionary
                try Task.checkCancellation()
                if nextJob < jobs.count { startNext() }
                let job = jobs[i]
                if let answer {
                    draft.apply(answer, job: job, lines: lines)
                } else if job.window.index == 0 {
                    self.error = self.error ?? "Could not annotate \((job.chapter.path as NSString).lastPathComponent): the assistant gave no usable answer."
                }
                remaining[job.chapter.id, default: 1] -= 1
                if remaining[job.chapter.id] == 0 {
                    landed += 1
                    chapterLanded(job.chapter.id, done: landed, of: total)
                }
                publish(draft, save: landed % 5 == 0, db: run.db)
            }
        }
        return draft
    }

    private func chapterLanded(_ id: String, done: Int, of total: Int) {
        describing.remove(id)
        bookProgress?.done = done
        bookProgress?.current = "Annotated \(done) of \(total) chapters"
        showBookProgress()
    }

    /// The answers' levels join the ratings on screen, which the naming adds to meanwhile: a key
    /// that has a level keeps it, unless that level is provisional.
    private func publish(_ draft: BookDraft, save: Bool, db: SemanticDatabase?) {
        update(save: save, db: db) { next in
            if let index = next.views.firstIndex(where: { $0.id == "docs" }) { next.views[index] = draft.view }
            var ratings = next.ratings[ImportanceRater.importance.id] ?? [:]
            for (key, level) in draft.levels where ratings[key] == nil || ratings[key]?.provisional == true {
                ratings[key] = .init(level: level, reason: "", signature: nil, provisional: nil)
            }
            next.ratings[ImportanceRater.importance.id] = ratings
        }
    }

    private func describingParts(of view: ArchView, language: String, run: BookRun) async throws -> ArchView {
        // Every call is built from the chapter summaries alone and names parts of its own, so the calls run side by side;
        // their answers are applied in the order of the calls.
        let requests = BookAnnotator.partsRequests(view: view, language: language).map { built -> CLICompletion.Request in
            var request = CLICompletion.Request(project: project, prompt: built.prompt, systemPrompt: built.system, jsonSchema: built.schema)
            request.timeout = 180
            request.detail = "parts"
            return request
        }
        let answers = try await SideBySide.map(Array(requests.indices), limit: CLICompletion.sideBySide, work: { @MainActor [weak self] index -> AIRawJSONObject? in
            guard let self else { throw CancellationError() }
            guard let answer = try? await self.xrayCall(requests[index], as: .xrayBook, root: run.root, db: run.db, call: 900 + index,
                                                        options: XRayCallOptions(slots: run.slots)) else { return nil }
            return try? AIRawJSONObject(answer)
        })
        var next = view
        for answer in answers.compactMap({ $0 }) {
            next = BookAnnotator.applyParts(answer.dictionary, to: next)
        }
        return next
    }

    /// "Describe this chapter" / "Describe remaining chapters" from the Book view's panel.
    func describeBook(path: String?, root: URL, db: SemanticDatabase?) {
        guard !busy, snapshot?.view("docs") != nil else { return }
        let token = beginRun()
        let started = Date()
        tasks.store(Task {
            defer { endRun(token) }
            beginStep(1, "Annotating the book", started: started, steps: 1)
            do {
                try await annotateBook(root: root, db: db, only: path, slots: nil)
            } catch is CancellationError {
            } catch {
                self.error = "Annotating the book failed: \(error.localizedDescription)"
            }
            setStatus(nil)
        }, for: "analysis")
    }
}
