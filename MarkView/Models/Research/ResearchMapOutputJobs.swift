import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The two jobs that turn a research map into another document (feature mind-map): the narrative report (REQ-013, DEC-014)
/// and the translation of the map into another language (REQ-014, DEC-015). Both are cancellable jobs of the jobs bar, run
/// the assistant without tools, and let code check the answer before anything is written; the pure parts live in
/// `ResearchMapReport` and `ResearchMapTranslation`.
extension ResearchJobs {
    // MARK: - Report

    /// What the person chose in the export sheet.
    private struct ReportExport {
        let file: URL
        let root: URL
        /// "" = the map's own language.
        let language: String
        let isPDF: Bool

        var languageCode: String { language.isEmpty ? "" : ResearchMapTranslation.languageCode(for: language) }
    }

    /// What the assistant calls of an export or a translation run with.
    private struct OutputRun: Sendable {
        let root: URL
        let job: JobHandle
        let project: any ProjectProviding
    }

    /// Export (REQ-013): the assistant writes a narrative report of the map in `language` ("" = the map's own language); `kind`
    /// "markdown" saves it next to the map and opens it, "pdf" renders the same text to a PDF the person saves. The map is not
    /// changed. Returns a one-line reason when it cannot start.
    func reportMap(file: URL, kind: String, language: String) -> String? {
        guard let host, let maps, let root = project.root else { return "No project is open." }
        if isRunning(on: file) { return "An AI job is already working on this map; export when it has finished." }
        guard case .success(let map)? = maps.text(of: file).map({ ResearchMap.parse($0) }), !map.nodes.isEmpty else {
            return "This file is not a readable research map."
        }
        let export = ReportExport(file: file, root: root, language: Self.cleanLanguage(language), isPDF: kind == "pdf")
        launch(kind: .mapReport, file: file, title: (export.isPDF ? "PDF report: " : "Report: ") + Self.title(map.title)) { [weak host, weak maps, weak project] job in
            guard let host, let maps, let project else { return nil }
            let run = OutputRun(root: root, job: job, project: project)
            return await Self.exportReport(export, host: host, maps: maps, run: run)
        }
        return nil
    }

    private static func exportReport(_ export: ReportExport, host: ResearchHost, maps: ResearchMapController,
                                     run: OutputRun) async -> String? {
        // The map as it is now, not as it was when the export was chosen.
        guard case .success(let current)? = maps.text(of: export.file).map({ ResearchMap.parse($0) }) else {
            return "This file is not a readable research map."
        }
        do {
            let assembled = try await assembledReport(of: current, export, run: run)
            try deliver(assembled, export, host: host, maps: maps)
            return nil
        } catch is CancellationError {
            return "Export stopped. Nothing was written."
        } catch {
            return "The report could not be written: \(error.localizedDescription)"
        }
    }

    private static func assembledReport(of map: ResearchMap, _ export: ReportExport,
                                        run: OutputRun) async throws -> ResearchMapReport.Assembled {
        let mapName = export.file.lastPathComponent
        let draft = try await writeReport(map: map, mapName: mapName, language: export.language, run: run)
        let diagrams = try await drawReportDiagrams(draft: draft, map: map, run: run)
        run.job.update("Putting the report together")
        return ResearchMapReport.assemble(draft: draft, map: map, diagrams: diagrams, mapName: mapName, date: FeatureStore.today)
    }

    /// What the person is told was left out of the report.
    private static func omissionNotes(_ assembled: ResearchMapReport.Assembled) -> [String] {
        var notes: [String] = []
        if !assembled.droppedDiagrams.isEmpty {
            notes.append("\(assembled.droppedDiagrams.count) requested diagram\(assembled.droppedDiagrams.count == 1 ? "" : "s") could not be drawn and \(assembled.droppedDiagrams.count == 1 ? "was" : "were") left out.")
        }
        if !assembled.emptyVisuals.isEmpty {
            notes.append("\(assembled.emptyVisuals.count) diagram or image node\(assembled.emptyVisuals.count == 1 ? "" : "s") had nothing to show and \(assembled.emptyVisuals.count == 1 ? "was" : "were") left out.")
        }
        return notes
    }

    /// Hands the report to the PDF export, or saves it next to the map and opens it.
    private static func deliver(_ assembled: ResearchMapReport.Assembled, _ export: ReportExport,
                                host: ResearchHost, maps: ResearchMapController) throws {
        let file = export.file, root = export.root, code = export.languageCode
        let notes = omissionNotes(assembled)
        let key = file.standardizedFileURL.path
        if export.isPDF {
            let name = file.deletingPathExtension().lastPathComponent + (code.isEmpty ? "" : "-" + code) + ".pdf"
            host.exportResearchPDF(assembled.markdown, fileName: name, near: file)
            maps.jobNotice[key] = (["Choose where to save the PDF."] + notes).joined(separator: " ")
            return
        }
        let reportFile = ResearchMap.reportURL(forMap: file, languageCode: code)
        try AtomicFile.write(Data(assembled.markdown.utf8), to: reportFile)
        if let assumed = AssumptionCollector.current { AssistantAssumptions.shared.keep(assumed, for: reportFile, in: root, outdated: .all) }
        host.refreshFileTree()
        host.openFile(reportFile)
        let shown = reportFile.path.hasPrefix(root.path + "/") ? String(reportFile.path.dropFirst(root.path.count + 1)) : reportFile.lastPathComponent
        maps.jobNotice[key] = (["Report saved to \(shown)."] + notes).joined(separator: " ")
    }

    /// A report diagram is printed on one page beside the text: at most this many nodes, short labels.
    nonisolated static let pageNodes = 10
    private static let pageNote = " This diagram is printed on one page next to the text: at most \(pageNodes) nodes, labels of 1 to 3 words."

    private enum OutputFailure: LocalizedError {
        case unusable(String, [String])
        var errorDescription: String? {
            switch self {
            case .unusable(let what, let problems):
                return "the assistant's \(what) was not usable: " + problems.prefix(3).joined(separator: "; ")
            }
        }
    }

    /// An answer the assistant must write again: what is wrong with it, and the request that says so.
    private struct ReportRejected: LocalizedError {
        let problems: [String]
        let prompt: String
        var errorDescription: String? { problems.joined(separator: "; ") }
    }

    /// Asks for the report and checks it in code; a draft with problems goes back to the assistant with the problems listed
    /// (twice at most).
    private static func writeReport(map: ResearchMap, mapName: String, language: String,
                                    run: OutputRun) async throws -> ResearchMapReport.Draft {
        let job = run.job
        let (system, user) = ResearchMapReport.prompt(map: map, mapName: mapName, language: language.isEmpty ? nil : language)
        func request(_ prompt: String, label: String) -> CLICompletion.Request {
            mapRequest(system: system, prompt: prompt, schema: ResearchMapReport.answerSchema, root: run.root, label: label)
        }
        let writing = AIOperation<Void, (draft: ResearchMapReport.Draft, answer: String)>(
            name: "map-report",
            maxRepairAttempts: 2,
            buildRequest: { _ in request(user, label: "map-report") },
            parse: { _, result, _ in
                let answer = AIJSONSalvage.answerText(result)
                switch ResearchMapReport.parse(answer) {
                case .failure(let failure):
                    throw ReportRejected(problems: [failure.message],
                                         prompt: user + "\n\nYour previous answer could not be read: \(failure.message). Answer with the JSON object only.")
                case .success(let draft):
                    return (draft, answer)
                }
            },
            onResult: { result in result.record(in: run.project.database) })
            .validating { _, read, _ in
                let problems = ResearchMapReport.check(draft: read.draft, map: map)
                if !problems.isEmpty {
                    throw ReportRejected(problems: problems.map(\.message),
                                         prompt: user + "\n\n" + ResearchMapReport.repairPrompt(problems: problems, previousAnswer: read.answer))
                }
            }
            .repairing { context in
                job.update("Rewriting the report (attempt \(context.attempt.number + 1))")
                return request((context.error as? ReportRejected)?.prompt ?? user, label: "map-report:repair\(context.attempt.number)")
            }
        job.update("Writing the report")
        do {
            return try await writing.execute((), onActivity: thinking(job)).output.draft
        } catch let rejected as ReportRejected {
            throw OutputFailure.unusable("report", rejected.problems)
        }
    }

    /// Bounded concurrency for independent report diagram calls (REQ-007).
    private static let maxConcurrentReportDiagrams = 3

    private struct DiagramWork: Sendable {
        let id: String
        let kind: DiagramKind
        let prompt: String
        let language: String?
    }

    /// Draws the diagrams the report asked for with the Graph Creator's generator using bounded concurrency.
    /// A diagram that cannot be drawn is left out of the report (the assembly says which).
    private static func drawReportDiagrams(draft: ResearchMapReport.Draft, map: ResearchMap,
                                           run: OutputRun) async throws -> [String: String] {
        let items = diagramWork(draft: draft, map: map, root: run.root)
        guard !items.isEmpty else { return [:] }
        let total = items.count
        var drawn: [String: String] = [:]
        var completed = 0
        run.job.update("Drawing \(total) diagram\(total == 1 ? "" : "s")")
        let root = run.root, project = run.project
        try await forEachBounded(items, limit: maxConcurrentReportDiagrams) { item in
            try await drawDiagram(item, root: root, project: project)
        } finished: { id, mermaid in
            completed += 1
            if let mermaid { drawn[id] = mermaid }
            run.job.update("Drew diagram \(completed) of \(total)")
        }
        return drawn
    }

    private static func diagramWork(draft: ResearchMapReport.Draft, map: ResearchMap, root: URL) -> [DiagramWork] {
        draft.diagrams.compactMap { request in
            guard let kind = DiagramKind(rawValue: request.kind) else { return nil }
            let context = draft.sections.first { $0.markdown.contains("{{diagram:\(request.id)}}") }?.markdown ?? ""
            let drawn = DiagramAI.MapNode(question: map.question, path: [map.title], title: String(request.what.prefix(120)),
                                          text: context, evidence: [])
            let prompt = DiagramAI.mapPrompt(kind: kind, instruction: request.what + pageNote, node: drawn, root: root)
            // A report diagram follows the language of the report section it sits in.
            let language = DiagramAI.mapLanguage(title: request.what, nodeText: context, evidence: [])?.code
            return DiagramWork(id: request.id, kind: kind, prompt: prompt, language: language)
        }
    }

    /// One diagram as its request id and Mermaid block; no block when it could not be drawn. Only cancellation throws.
    private nonisolated static func drawDiagram(_ item: DiagramWork, root: URL,
                                                project: any ProjectProviding) async throws -> (String, String?) {
        do {
            let order = DiagramAI.Order(prompt: item.prompt, root: root, label: "map-report-diagram:\(item.kind.rawValue)",
                                        system: DiagramAI.mapSystem, expectedLanguage: item.language, maxNodes: pageNodes)
            let spec = try await DiagramAI.generate(order, observers: DiagramAI.Observers(
                onStage: { _ in },
                record: { result in Task { @MainActor in result.record(in: project.database) } }))
            // A wide left-to-right diagram is shrunk to the page width until its text cannot be read; a page is tall, so it runs downwards.
            var onPage = spec
            if onPage.nodes.count > 5 { onPage.direction = "TB" }
            return (item.id, DiagramAI.plainMermaid(onPage, kind: item.kind))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            AppLog.workspace.notice("report diagram left out: \(error.localizedDescription)")
            return (item.id, nil)
        }
    }

    // MARK: - Translate

    /// Bounded concurrency for the batches of one translation.
    private static let maxConcurrentBatches = 3

    /// What the person chose in the Translate sheet, and the map the translation starts from.
    private struct TranslationOrder {
        let file: URL
        let root: URL
        let language: String
        /// "copy" or "replace".
        let mode: String
        let source: ResearchMap
        let startText: String
    }

    /// Translate (REQ-014, DEC-015): the assistant translates the texts of the map into `language`; code applies them onto a copy
    /// of the parsed map, so the structure cannot change. `mode` "copy" writes a new map next to this one and opens it;
    /// "replace" first saves a copy of this map, then rewrites it. Returns a one-line reason when it cannot start.
    func translateMap(file: URL, language: String, mode: String) -> String? {
        guard let host, let maps, let root = project.root else { return "No project is open." }
        let wanted = Self.cleanLanguage(language)
        guard !wanted.isEmpty else { return "Choose a language." }
        guard mode == "copy" || mode == "replace" else { return "Choose what the translation does with this map." }
        if isRunning(on: file) { return "An AI job is already working on this map; translate when it has finished." }
        guard let startText = maps.text(of: file), case .success(let source) = ResearchMap.parse(startText), !source.nodes.isEmpty else {
            return "This file is not a readable research map."
        }
        let order = TranslationOrder(file: file, root: root, language: wanted, mode: mode, source: source, startText: startText)
        launch(kind: .mapTranslate, file: file, title: "Translate to \(wanted): " + Self.title(source.title)) { [weak host, weak maps, weak project] job in
            guard let host, let maps, let project else { return nil }
            let run = OutputRun(root: root, job: job, project: project)
            return await Self.translate(order, host: host, maps: maps, run: run)
        }
        return nil
    }

    private static func translate(_ order: TranslationOrder, host: ResearchHost, maps: ResearchMapController,
                                  run: OutputRun) async -> String? {
        do {
            let (translated, notes) = try await translatedMap(order, run: run)
            try Task.checkCancellation()
            run.job.update(order.mode == "copy" ? "Saving the translated map" : "Saving a copy and replacing the map")
            if order.mode == "copy" {
                try saveCopy(translated, order, notes: notes, host: host, maps: maps)
                return nil
            }
            return try replace(order, with: translated, notes: notes, host: host, maps: maps)
        } catch is CancellationError {
            return "Translation stopped. The map is unchanged."
        } catch {
            return "The map could not be translated: \(error.localizedDescription)"
        }
    }

    /// Translates the batches and applies them to a copy of the map; the notes say what kept its original text.
    private static func translatedMap(_ order: TranslationOrder, run: OutputRun) async throws -> (ResearchMap, [String]) {
        let source = order.source, language = order.language
        let batches = ResearchMapTranslation.batches(of: source)
        var answers: [Int: ResearchMapTranslation.Answer] = [:]
        var completed = 0
        run.job.update("Translating \(source.nodes.count) nodes (\(batches.count) batch\(batches.count == 1 ? "" : "es"))")
        try await forEachBounded(Array(batches.indices), limit: maxConcurrentBatches) { index -> (Int, ResearchMapTranslation.Answer) in
            let answer = try await translateBatch(map: source, ids: batches[index], language: language, run: run)
            return (index, answer)
        } finished: { index, answer in
            answers[index] = answer
            completed += 1
            run.job.update("Translated batch \(completed) of \(batches.count)")
        }
        var working = source
        var translated = 0, kept = 0, diagramKept = 0
        for (index, batch) in batches.enumerated() {
            guard let answer = answers[index] else { continue }
            let applied = ResearchMapTranslation.apply(answer: answer, to: &working, ids: batch)
            translated += applied.translatedCount
            kept += applied.keptOriginal.count
            diagramKept += applied.diagramKept.count
        }
        var notes: [String] = ["Translated \(translated) of \(source.nodes.count) nodes into \(language)."]
        if kept > 0 { notes.append("\(kept) kept their text because the translation failed the checks.") }
        if diagramKept > 0 { notes.append("\(diagramKept) diagram\(diagramKept == 1 ? "" : "s") kept the original labels.") }
        return (working, notes)
    }

    /// Writes the translation as a new map next to the original and opens it.
    private static func saveCopy(_ translated: ResearchMap, _ order: TranslationOrder, notes: [String],
                                 host: ResearchHost, maps: ResearchMapController) throws {
        let code = ResearchMapTranslation.languageCode(for: order.language)
        let wantedName = ResearchMapTranslation.translatedFileName(for: order.file.lastPathComponent, code: code)
        let target = freeFile(order.file.deletingLastPathComponent().appendingPathComponent(wantedName), root: order.root)
        var copy = translated
        copy.id = ResearchDocument.id(forPath: target.path)
        try AtomicFile.create(copy.markdown(), to: target)
        host.refreshFileTree()
        maps.jobNotice[target.standardizedFileURL.path] = notes.joined(separator: " ")
        host.openFile(target)
    }

    /// Saves the map as it was and rewrites it with the translation; returns the reason when it was not replaced.
    private static func replace(_ order: TranslationOrder, with translated: ResearchMap, notes: [String],
                                host: ResearchHost, maps: ResearchMapController) throws -> String? {
        let file = order.file
        // Replace: the map must be what the translation started from, or edits made meanwhile would be lost.
        guard let nowText = maps.text(of: file), nowText == order.startText else {
            return "The map changed while it was being translated, so nothing was replaced. Translate it again."
        }
        let backupName = ResearchMapTranslation.backupFileName(for: file.lastPathComponent)
        let backup = freeFile(file.deletingLastPathComponent().appendingPathComponent(backupName), root: order.root)
        try AtomicFile.create(nowText, to: backup)
        let result = maps.update(file) { $0 = translated }
        switch result {
        case .rejected(let problem), .unreadable(let problem):
            return "The translated map could not be saved: \(problem). The copy \(backup.lastPathComponent) holds the map as it was."
        case .done:
            host.refreshFileTree()
            let saved = notes + ["The map as it was is saved as \(backup.lastPathComponent)."]
            maps.jobNotice[file.standardizedFileURL.path] = saved.joined(separator: " ")
            return nil
        }
    }

    /// One batch of nodes: asks, checks, and sends the nodes that failed back twice at most. What still fails is left to
    /// `ResearchMapTranslation.apply`, which keeps the original text of such a node.
    private static func translateBatch(map: ResearchMap, ids: [String], language: String,
                                       run: OutputRun) async throws -> ResearchMapTranslation.Answer {
        let root = run.root, job = run.job, project = run.project
        var answer = ResearchMapTranslation.Answer(title: nil, question: nil, nodes: [])
        let (system, user) = ResearchMapTranslation.prompt(map: map, ids: ids, language: language)
        func request(_ prompt: String, label: String) -> CLICompletion.Request {
            mapRequest(system: system, prompt: prompt, schema: ResearchMapTranslation.schema, root: root, label: label)
        }
        let record: (CLICompletion.Result) async -> Void = { result in result.record(in: project.database) }
        // The first answer; a reply that cannot be read is asked for once more, and one that still cannot be read leaves the
        // repair rounds below to ask for every node.
        let first = AIOperation<Void, ResearchMapTranslation.Answer>(
            name: "map-translate",
            maxRepairAttempts: 1,
            buildRequest: { _ in request(user, label: "map-translate") },
            parse: { _, result, _ in try ResearchMapTranslation.parse(answer: AIJSONSalvage.answerText(result)).get() },
            onResult: record)
            .repairing { _ in request(user + "\n\nYour previous answer could not be read. Answer with the JSON object only.", label: "map-translate") }
        do {
            answer = try await first.execute((), onActivity: thinking(job)).output
        } catch is ResearchMapTranslation.Failure {
            // The answer stays empty, so the check below finds every node missing and asks for all of them again.
            AppLog.workspace.notice("map translation: no readable answer, every node of the batch is asked again")
        }
        // The nodes that failed the check go back with the problems named, twice at most. A reply that cannot be read leaves the
        // answer as it was; what is still wrong after the second round is not checked again.
        let problems = ResearchMapTranslation.check(answer: answer, map: map, ids: ids)
        guard !ResearchMapTranslation.repairIds(problems).isEmpty else { return answer }
        struct Remaining: Error { let problems: [ResearchMapTranslation.Problem] }
        func repairRequest(_ problems: [ResearchMapTranslation.Problem], round: Int) -> CLICompletion.Request {
            let (repairSystem, repairUser) = ResearchMapTranslation.prompt(map: map, ids: ResearchMapTranslation.repairIds(problems), language: language)
            return mapRequest(system: repairSystem, prompt: repairUser + "\n\n" + ResearchMapTranslation.repairPrompt(problems: problems),
                              schema: ResearchMapTranslation.schema, root: root, label: "map-translate:repair\(round)")
        }
        let repairing = AIOperation<[ResearchMapTranslation.Problem], Void>(
            name: "map-translate",
            maxRepairAttempts: 1,
            buildRequest: { repairRequest($0, round: 1) },
            parse: { _, result, _ in
                if case .success(let fixed) = ResearchMapTranslation.parse(answer: AIJSONSalvage.answerText(result)) {
                    answer = ResearchMapTranslation.merged(answer, with: fixed)
                }
            },
            onResult: record)
            .validating { _, _, attempt in
                guard !attempt.isLast else { return }
                let remaining = ResearchMapTranslation.check(answer: answer, map: map, ids: ids)
                if !ResearchMapTranslation.repairIds(remaining).isEmpty { throw Remaining(problems: remaining) }
            }
            .repairing { context in
                repairRequest((context.error as? Remaining)?.problems ?? context.input, round: context.attempt.number + 1)
            }
        _ = try await repairing.execute(problems, onActivity: thinking(job))
        return answer
    }

    // MARK: - Shared

    /// One assistant call without tools that answers with a JSON object.
    private static func mapRequest(system: String, prompt: String, schema: [String: Any], root: URL, label: String) -> CLICompletion.Request {
        var request = CLICompletion.Request(project: root, prompt: prompt, systemPrompt: system, jsonSchema: schema)
        request.timeout = TimeInterval(ResearchSettings.timeoutMinutes * 60)
        request.label = label
        return request
    }

    /// The jobs bar says "Thinking" whenever the assistant does.
    private static func thinking(_ job: JobHandle) -> @Sendable (CLICompletion.Activity) -> Void {
        { activity in
            if case .thinking = activity { Task { @MainActor in job.update("Thinking") } }
        }
    }

    /// The language the person chose, on one line and not longer than a language name.
    private static func cleanLanguage(_ text: String) -> String {
        String(text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
    }

    /// Runs `work` over `items`, at most `limit` at once; `finished` is given each result as it arrives. An error or a
    /// cancellation ends the whole group.
    private static func forEachBounded<Item: Sendable, Output: Sendable>(
        _ items: [Item], limit: Int, work: @escaping @Sendable (Item) async throws -> Output, finished: (Output) -> Void
    ) async throws {
        try await withThrowingTaskGroup(of: Output.self) { group in
            var nextIndex = 0
            func enqueue() {
                let item = items[nextIndex]
                nextIndex += 1
                group.addTask {
                    try Task.checkCancellation()
                    return try await work(item)
                }
            }
            while nextIndex < min(limit, items.count) { enqueue() }
            while let output = try await group.next() {
                finished(output)
                if nextIndex < items.count {
                    try Task.checkCancellation()
                    enqueue()
                }
            }
        }
    }
}
