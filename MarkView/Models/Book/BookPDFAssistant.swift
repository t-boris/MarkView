import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Shared by the app and opt-in live checks. Translation and condensation are separate passes:
/// translation covers tables; condensation treats their complete rendered content as immutable.
@MainActor
enum BookPDFAssistant {
    /// What a rewrite turns the text into: another language, a shorter text, or both.
    struct Transformation: Sendable {
        /// "document" keeps the language of the text.
        let language: String
        /// The percentage of the prose to leave out; 0 keeps all of it.
        let reduction: Int
    }

    /// What every assistant call of one book shares.
    struct Session {
        /// Whose assistant answers.
        let project: URL?
        var tool: CLITool?
        /// Each call holds one of these; they are shared by the chapters of one book.
        let slots: SideBySide.Slots
        /// How many passages of a pass run at a time.
        var concurrency = CLICompletion.sideBySide
        var usage: (CLICompletion.Result) -> Void = { _ in }
    }

    /// Translates and shortens one chapter in `renderer`. The passages of a pass, and the paragraphs that are shortened, do not depend
    /// on each other: they run `CLICompletion.sideBySide` at a time and come back in their order. A run that fails stops the chapter.
    static func rewriteChapter(_ chapter: (id: String, text: String), renderer: BookPDFRenderer, to change: Transformation,
                               session: Session, progress: (String, Double) -> Void = { _, _ in }) async throws {
        if change.language != "document" {
            let translated = try await rewrite(chapter.text, to: Transformation(language: change.language, reduction: 0),
                                               session: session) { message, fraction in
                progress(message, change.reduction > 0 ? fraction * 0.5 : fraction)
            }
            try await renderer.setChapter(chapter.id, html: translated)
        }
        if change.reduction > 0 {
            try await shortenParagraphs(of: chapter.id, renderer: renderer, to: change, session: session, progress: progress)
        }
    }

    private static func shortenParagraphs(of id: String, renderer: BookPDFRenderer, to change: Transformation, session: Session,
                                          progress: (String, Double) -> Void) async throws {
        let passages = try await renderer.prosePassages(id)
        var finished = 0
        // A paragraph is short: its own passages run one at a time, so the side-by-side runs are the paragraphs.
        var oneAtATime = session
        oneAtATime.concurrency = 1
        let paragraphSession = oneAtATime
        let shortening = Transformation(language: "document", reduction: change.reduction)
        let shortened = try await SideBySide.map(passages.map(\.html), limit: CLICompletion.sideBySide, work: { @MainActor passage in
            try await rewrite(passage, to: shortening, session: paragraphSession)
        }, done: { _, _ in
            finished += 1
            let part = Double(finished) / Double(max(1, passages.count))
            progress("Shortening paragraph \(finished) of \(passages.count)…", change.language == "document" ? part : 0.5 + part * 0.5)
        })
        for (passage, html) in zip(passages, shortened) {
            try await renderer.setPassage(chapter: id, id: passage.id, html: html)
        }
    }

    /// `html` translated and/or shortened, one pass after the other. The passages of a pass run `session.concurrency` at a time;
    /// a passage that fails its checks after its attempts stops the rewrite.
    static func rewrite(_ html: String, to change: Transformation, session: Session,
                        progress: (String, Double) -> Void = { _, _ in }) async throws -> String {
        var passes: [Transformation] = []
        if change.language != "document" { passes.append(Transformation(language: change.language, reduction: 0)) }
        if change.reduction > 0 { passes.append(Transformation(language: "document", reduction: change.reduction)) }
        var html = html
        for (phase, pass) in passes.enumerated() {
            let input = html
            let preparation = Task.detached { BookPDFTransform.prepare(input, preserveTables: pass.reduction > 0) }
            let protected = await withTaskCancellationHandler { await preparation.value } onCancel: { preparation.cancel() }
            let count = protected.chunks.count
            let verb = pass.reduction > 0 ? "Shortening" : "Translating"
            var finished = 0
            progress("\(verb) \(count) passage\(count == 1 ? "" : "s")…", Double(phase) / Double(passes.count))
            let answers = try await SideBySide.map(Array(protected.chunks.indices), limit: session.concurrency, work: { @MainActor index in
                let writer = PassageWriter(chunk: protected.chunks[index], structure: protected.structure(for: protected.chunks[index]),
                                           change: pass, detail: "\(phase):\(index)", session: session)
                return try await writer.write()
            }, done: { _, _ in
                finished += 1
                let fraction = (Double(phase) + Double(finished) / Double(max(1, count))) / Double(passes.count)
                progress("\(verb) passage \(finished) of \(count)…", fraction)
            })
            let restoring = Task.detached { try protected.restore(answers) }
            html = try await withTaskCancellationHandler { try await restoring.value } onCancel: { restoring.cancel() }
        }
        return html
    }
}

/// One passage of a pass: asked again with what was wrong when the answer breaks its structure or misses its length, up to two
/// runs in all for a translation and three for shortening.
@MainActor
private final class PassageWriter {
    private let chunk: BookPDFTransform.Chunk
    /// The description of the passage's structural tokens.
    private let structure: String
    private let change: BookPDFAssistant.Transformation
    /// The pass and the passage, as its calls are filed, without the attempt number.
    private let detail: String
    private let session: BookPDFAssistant.Session

    private let words: Int
    private let target: Int
    private let minimum: Int
    private let maximum: Int

    /// What was wrong with the previous attempt, what the next one edits and how long it is asked to be.
    private var correction = ""
    private var currentInput: String
    private var writingTarget: Int

    init(chunk: BookPDFTransform.Chunk, structure: String, change: BookPDFAssistant.Transformation, detail: String,
         session: BookPDFAssistant.Session) {
        self.chunk = chunk
        self.structure = structure
        self.change = change
        self.detail = detail
        self.session = session
        words = chunk.wordCount
        let kept = Double(100 - change.reduction) / 100
        target = max(1, Int((Double(words) * Double(100 - change.reduction) / 100).rounded()))
        minimum = max(1, Int(Double(words) * max(0.03, kept - 0.10)))
        maximum = max(target + 4, Int(Double(words) * min(1, kept + 0.10)))
        currentInput = chunk.text
        writingTarget = target
    }

    func write() async throws -> String {
        if words == 0 { return chunk.text }
        // A passage that fails its checks is asked for again with what was wrong, up to `attempts` runs in all.
        let writing = AIOperation<Void, String>(
            .pdfBook,
            maxRepairAttempts: (change.reduction > 0 ? 3 : 2) - 1,
            buildRequest: { _ in self.request(attempt: 0) },
            parse: { _, result, _ in
                guard let answer = (result.structured as? [String: Any])?["text"] as? String else { throw NoPassage() }
                return answer
            },
            onResult: { [session] result in session.usage(result) })
            .validating { _, answer, _ in try self.check(answer) }
            .repairing { context in self.request(attempt: context.attempt.number) }
        do {
            return try await session.slots.run { try await writing.execute(()).output }
        } catch is NoPassage {
            throw BookPDFError.invalid("The assistant did not return the requested passage.")
        }
    }

    private func request(attempt: Int) -> CLICompletion.Request {
        let reduction = change.reduction
        let currentWords = BookPDFTransform.wordCount(currentInput)
        let effectiveReduction = reduction > 0 ? max(1, 100 - writingTarget * 100 / max(1, currentWords)) : 0
        var request = CLICompletion.Request(project: session.project, prompt: currentInput,
            systemPrompt: systemPrompt(reduction: effectiveReduction, currentWords: currentWords),
            jsonSchema: BookPDFTransform.schema)
        request.timeout = 240
        request.toolOverride = session.tool
        request.effort = reduction > 0 ? "medium" : "low"; request.detail = "\(detail):\(attempt)"
        return request
    }

    private func systemPrompt(reduction effectiveReduction: Int, currentWords: Int) -> String {
        let reduction = change.reduction
        var system = BookPDFTransform.system(language: change.language, reduction: effectiveReduction)
        let proseRule = reduction > 0 ? "Shorten body prose decisively." : "Translate body prose completely, without shortening or omissions."
        system += "\nThe token legend describes the original structure. Text inside P, LI and BLOCKQUOTE is body prose. \(proseRule) H1-H6 text is a heading; keep its meaning. Protected islands contain no editable text.\n" + structure
        if reduction > 0 { system += "\nThere are \(currentWords) editable words in this version, excluding structural tokens. Write about \(writingTarget) editable words. HARD MAXIMUM: \(min(maximum, writingTarget + 3)) editable words; minimum \(minimum). Opaque tokens do NOT count as words. Count the editable words before returning your answer. If above the maximum, shorten again before responding. Use concise declarative sentences; preserve topics and critical facts, not every sentence or secondary detail.\n" }
        return system + correction
    }

    /// Throws what is wrong with `answer` and prepares the next attempt.
    private func check(_ answer: String) throws {
        do {
            try BookPDFTransform.validate(answer, for: chunk)
        } catch {
            currentInput = chunk.text
            correction = "\nThe previous attempt changed protected structure. Copy every opaque token exactly once in its original order; do not output HTML or Markdown fences."
            throw error
        }
        let actual = BookPDFTransform.wordCount(answer)
        guard change.reduction > 0, words > 25, !(minimum...maximum).contains(actual) else { return }
        correction = "\nThe previous attempt produced \(actual) editable words. Continue editing to meet \(minimum)-\(maximum) words, targeting \(target). Preserve ALL tokens in order."
        currentInput = actual > maximum ? answer : chunk.text
        if actual > maximum { writingTarget = max(minimum, Int(Double(writingTarget) * Double(target) / Double(actual))) }
        throw BookPDFError.invalid("The assistant returned \(actual) words for a target of about \(target) (source: \(words)). Try again or choose a smaller reduction. No PDF was saved.")
    }
}

/// The assistant's answer had no passage in it; asking again does not change that.
private struct NoPassage: Error, AIUnrepairable {}
