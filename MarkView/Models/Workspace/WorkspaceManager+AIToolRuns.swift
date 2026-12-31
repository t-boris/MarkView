import Foundation
import MarkViewCore

// The AI tool runs a window starts (`AIToolJobs` shows them): diagrams, code maps, reviews and audits, each a headless assistant run
// whose result file opens in the window. They work on the window's project and tabs, so they belong to `WorkspaceManager`, not to the AI layer.

extension WorkspaceManager {
    private var jobRecorder: @Sendable (CLICompletion.Result) -> Void {
        { [weak self] result in Task { @MainActor in result.record(in: self?.project.database) } }
    }

    private func languageNote() -> String {
        ActionOutputLanguage.current == ActionOutputLanguage.documentLanguage
            ? "" : "\n\nWrite labels, notes and text in \(ActionOutputLanguage.current)."
    }

    /// Graph Creator: a diagram of `kind` from the chosen documents, written next to them and opened.
    func generateDiagram(kind: DiagramKind, instruction: String, sourcePaths: [String], folder: URL?) {
        guard let root = project.root else { return }
        let title = "\(kind.title) diagram"
        guard !aiJobs.isRunning(title: title) else { return }
        let target = folder ?? root
        let sources = sourcePaths.sorted().compactMap { path -> (path: String, text: String)? in
            (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)).map { (path, $0) }
        }
        let prompt = DiagramAI.prompt(kind: kind, instruction: instruction, sources: sources, root: root)
            + languageNote()
        aiJobs.start(title: title, project: root, work: { [jobRecorder] handle in
            let spec = try await DiagramAI.generate(
                DiagramAI.Order(prompt: prompt, root: root, operation: .diagram, detail: kind.rawValue),
                observers: DiagramAI.Observers(onStage: { handle.stage($0) }, record: jobRecorder))
            let url = DiagramAI.freeURL(in: target, base: kind.defaultName)
            try AtomicFile.write(DiagramAI.markdown(spec), to: url)
            return url
        }, onDone: { [weak self] url in
            self?.refreshFileTree()
            if let url { self?.openFile(url) }
        })
    }

    /// Change an existing diagram on instruction. The file is rewritten by the app; a file this tool
    /// wrote is regenerated whole (its legend stays true), any other file only has the block replaced.
    func editDiagram(instruction: String, currentMermaid: String) {
        guard let root = project.root, let tab = activeTab else { return }
        let url = tab.url
        let title = "Edit diagram"
        guard !aiJobs.isRunning(title: title) else { return }
        let prompt = DiagramAI.editPrompt(instruction: instruction, currentMermaid: currentMermaid) + languageNote()
        aiJobs.start(title: title, project: root, work: { [jobRecorder] handle in
            let spec = try await DiagramAI.generate(
                DiagramAI.Order(prompt: prompt, root: root, operation: .diagram, detail: "edit"),
                observers: DiagramAI.Observers(onStage: { handle.stage($0) }, record: jobRecorder))
            let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            let updated: String
            if old.contains("**Takeaway:**") && old.contains("## Components") {
                updated = DiagramAI.markdown(spec)
            } else if let range = old.range(of: currentMermaid.trimmingCharacters(in: .whitespacesAndNewlines)) {
                updated = old.replacingCharacters(in: range, with: DiagramAI.mermaid(spec))
            } else {
                throw DiagramAI.Failure.unusable(["the diagram block was not found in \(url.lastPathComponent); it changed while the assistant worked"])
            }
            try AtomicFile.write(updated, to: url)
            return url
        }, onDone: { [weak self] url in
            // The open tab picks the changed file up on its own (file watching), keep the tab on it.
            if let url { self?.openFile(url) }
        })
    }

    // MARK: Text tools

    /// Code structure map: a diagram of the layers (checked against the code) plus the written sections.
    func runCodemap() {
        guard let root = project.root else { return }
        let title = "Code structure map"
        guard !aiJobs.isRunning(title: title) else { return }
        let diagramPrompt = DiagramAI.prompt(kind: .codemap, instruction: "", sources: [], root: root) + languageNote()
        let textPrompt = """
        Describe the code base in the current folder in Markdown with exactly these sections:
        ## Directory Tree: the tree to two or three levels, one line of purpose per folder and key file.
        ## Configuration Map: a table (Config file | Purpose | Key settings | Environment variables) for every config, manifest, Docker and CI file.
        ## Entry Points: every entry point (app start, routes, CLI commands, workers, schedulers, handlers) with file path and how it is triggered.
        ## File Statistics: a table of totals (files, source, tests, config, languages) and the ten largest files.
        Use real paths and numbers from the project.
        """ + languageNote()
        aiJobs.start(title: title, project: root, work: { [jobRecorder] handle in
            handle.stage("Generating diagram and sections")
            async let diagramSpec = DiagramAI.generate(
                DiagramAI.Order(prompt: diagramPrompt, root: root, operation: .codeMap, detail: "diagram"),
                observers: DiagramAI.Observers(onStage: { handle.stage("Diagram: \($0)") }, record: jobRecorder))
            async let writtenSections = MarkdownCall(root: root, prompt: textPrompt, operation: .codeMap, detail: "text")
                .answer(onStage: { handle.stage($0) }, record: jobRecorder)
            let (spec, sections) = try await (diagramSpec, writtenSections)
            var doc = "# Code Structure Map\n\n## Architecture Layers\n\n**Question:** \(spec.question)\n\n"
            doc += "**Takeaway:** \(spec.takeaway)\n\n```mermaid\n\(DiagramAI.mermaid(spec))\n```\n\n"
            doc += spec.nodes.map { n in "- **\(n.label)** (\(n.kind))" + (n.note.map { " — \($0)" } ?? "") + (n.source.map { " — `\($0)`" } ?? "") }
                .joined(separator: "\n")
            if let omitted = spec.omitted { doc += "\n\nLeft out: \(omitted)" }
            doc += "\n\n" + sections + "\n"
            let url = DiagramAI.freeURL(in: root, base: "code-structure-map")
            try AtomicFile.write(doc, to: url)
            return url
        }, onDone: { [weak self] url in
            self?.refreshFileTree()
            if let url { self?.openFile(url) }
        })
    }

    /// Constructive review of the open document (or of the project's documentation) with a task list.
    func runCritic(contentOverride: String?) {
        guard let root = project.root else { return }
        let tab = activeTab
        let name = tab?.url.lastPathComponent ?? "project"
        let stem = (name as NSString).deletingPathExtension
        let content = contentOverride ?? tab?.content ?? ""
        let title = "Review \(name)"
        guard !aiJobs.isRunning(title: title) else { return }
        let prompt = """
        You are a constructive critic of documentation. \(content.isEmpty ? "Review the Markdown documentation in the project folder." : "Review the document below; check its claims against the code where it describes code.")
        Write the review in Markdown with: # Constructive Review: \(name); ## Summary; ## Strengths (specific); \
        ## Issues Found (each: ### Issue N: title, with Severity Critical/Major/Minor/Suggestion, Location, Problem, Recommendation); \
        ## Missing Content; ## Consistency Issues; ## Action Items (numbered, each P1/P2/P3 with effort); ## Overall Score (1-10 with a reason).
        Then, after a line containing only `=====TASKS=====`, the action items alone as a checklist: `- [ ] P1: description`.
        \(content.isEmpty ? "" : "\nDocument:\n\(content)")
        """ + languageNote()
        aiJobs.start(title: title, project: root, work: { [jobRecorder] handle in
            let answer = try await MarkdownCall(root: root, prompt: prompt, operation: .critic)
                .answer(onStage: { handle.stage($0) }, record: jobRecorder)
            let parts = answer.components(separatedBy: "=====TASKS=====")
            let review = DiagramAI.freeURL(in: root, base: "review-\(stem)")
            try AtomicFile.write(parts[0].trimmingCharacters(in: .whitespacesAndNewlines), to: review)
            if parts.count > 1 {
                let tasksDir = root.appendingPathComponent("tasks", isDirectory: true)
                try FileManager.default.createDirectory(at: tasksDir, withIntermediateDirectories: true)
                let tasks = DiagramAI.freeURL(in: tasksDir, base: "review-tasks-\(stem)")
                try AtomicFile.write(parts[1].trimmingCharacters(in: .whitespacesAndNewlines), to: tasks)
            }
            return review
        }, onDone: { [weak self] url in
            self?.refreshFileTree()
            if let url { self?.openFile(url) }
        })
    }

    /// Codebase audit (`CodebaseAuditRun`); the result goes to docs/generated-architecture/.
    func runAudit() {
        guard let root = project.root else { return }
        let title = "Codebase audit"
        guard !aiJobs.isRunning(title: title) else { return }
        aiJobs.start(title: title, project: root, work: { [jobRecorder] handle in
            handle.stage("Planning the documents")
            let audit = CodebaseAuditRun(root: root, record: jobRecorder)
            let plan = try await audit.plan()
            return try await audit.write(plan, language: self.languageNote(), handle: handle)
        }, onDone: { [weak self] url in
            self?.refreshFileTree()
            if let url { self?.openFile(url) }
        })
    }
}

/// One headless, read-only call that writes project documentation and answers in Markdown.
private struct MarkdownCall: Sendable {
    static let writerSystem = """
    You write project documentation from the real code. Read the files with your tools before you write; \
    state only what the code or documents show, and mark anything inferred as inferred. Answer with the \
    Markdown document only: no preface, no closing remarks, no code fence around it. Do not put Mermaid \
    diagrams in it; diagrams are drawn separately.
    """

    let root: URL
    let prompt: String
    let operation: AssistantOperation
    var detail = ""

    func answer(onStage: @escaping @Sendable (String) -> Void,
                record: @escaping @Sendable (CLICompletion.Result) -> Void) async throws -> String {
        var request = CLICompletion.Request(project: root, prompt: prompt, systemPrompt: Self.writerSystem, readableFolder: root)
        request.effort = "medium"
        request.timeout = 900
        request.detail = detail
        let writing = AIOperation<CLICompletion.Request, String>(
            operation,
            parse: { result in
                let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw DiagramAI.Failure.unusable(["the assistant returned no text"]) }
                return text
            },
            onResult: { record($0) })
        return try await writing.execute(request, onDelta: { _ in onStage("Writing") }, onActivity: { activity in
            switch activity {
            case .read: onStage("Reading project files")
            case .search: onStage("Searching the code")
            case .thinking: onStage("Thinking")
            default: break
            }
        }).output
    }
}

/// Codebase audit as a pipeline of focused calls: one call plans the document set, then one call
/// writes each document, with diagrams drawn (and checked) by `DiagramAI`.
private struct CodebaseAuditRun: Sendable {
    struct Plan: Decodable, Sendable {
        struct Doc: Decodable, Sendable { var file: String; var title: String; var brief: String; var diagram: String }
        var documents: [Doc]
    }

    /// One planned document: its place in the reading order and its file name inside the output folder.
    private struct Assignment: Sendable {
        let order: Int
        let name: String
        let doc: Plan.Doc
    }

    private struct Written: Sendable {
        let order: Int
        let name: String
        let url: URL
    }

    /// Bounded concurrency for independent audit document generation after the plan prerequisite finishes (REQ-007).
    private static let maxConcurrentDocuments = 3

    private static let planPrompt = """
    Plan a documentation set that lets a new senior engineer work safely in this project. \
    List 8 to 16 documents in reading order: 00-index.md, an executive summary, a repository map, \
    a system overview, the high-level architecture, runtime flows, one document per main component \
    (in 06-components/), external interfaces, data model and configuration, operations \
    (build, CI/CD, deployment), risks and technical debt, and recommendations. Only plan what the \
    code supports. For each give the file name, title, a brief of what it must cover and which files \
    to read, and a diagram kind if the document needs one (architecture overview, data flow, \
    deployment, data model), else an empty string.
    """

    private static var planSchema: [String: Any] {
        let diagramKinds = ["", "architecture", "dataflow", "deployment", "er"]
        return [
            "type": "object", "additionalProperties": false, "required": ["documents"],
            "properties": ["documents": ["type": "array", "items": [
                "type": "object", "additionalProperties": false, "required": ["file", "title", "brief", "diagram"],
                "properties": [
                    "file": ["type": "string", "description": "File name like 04-high-level-architecture.md, no folders except 06-components/"],
                    "title": ["type": "string"],
                    "brief": ["type": "string", "description": "What this document must cover, which files to read, 2-4 sentences."],
                    "diagram": ["type": "string", "enum": diagramKinds, "description": "A diagram kind this document needs, or empty."],
                ]]]],
        ]
    }

    let root: URL
    let record: @Sendable (CLICompletion.Result) -> Void

    private var outputFolder: URL { root.appendingPathComponent("docs/generated-architecture", isDirectory: true) }

    func plan() async throws -> Plan {
        var request = CLICompletion.Request(project: root, prompt: Self.planPrompt, systemPrompt: MarkdownCall.writerSystem,
                                            jsonSchema: Self.planSchema, readableFolder: root)
        request.effort = "medium"
        request.timeout = 600
        request.detail = "plan"
        // The plan is the structured answer only: prose with a JSON object in it is not a plan.
        let planning = AIOperation<CLICompletion.Request, Plan>(
            .auditPlan,
            parse: { result in
                guard let plan = try? AIJSONSalvage.decode(Plan.self, from: result.text, structured: result.structured, allowTextSalvage: false),
                      !plan.documents.isEmpty else {
                    throw DiagramAI.Failure.unusable(["the assistant did not return a document plan"])
                }
                return plan
            },
            onResult: { record($0) })
        return try await planning.execute(request).output
    }

    /// Writes the planned documents and returns the index, or else the first document; nil when the plan names no usable file.
    func write(_ plan: Plan, language: String, handle: AIToolJobs.Handle) async throws -> URL? {
        try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        let outline = plan.documents.map { "- \($0.file): \($0.title)" }.joined(separator: "\n")
        let assignments = Self.assignments(for: plan)
        let total = assignments.count
        guard total > 0 else { return nil }
        handle.stage("Writing 0/\(total) documents")
        let written = try await withThrowingTaskGroup(of: Written.self) { group -> [Written] in
            func enqueue(_ assignment: Assignment) {
                group.addTask {
                    try Task.checkCancellation()
                    return try await writeDocument(assignment, outline: outline, language: language)
                }
            }
            for first in assignments.prefix(Self.maxConcurrentDocuments) { enqueue(first) }
            var waiting = assignments.dropFirst(Self.maxConcurrentDocuments)
            var finished: [Written] = []
            while let document = try await group.next() {
                finished.append(document)
                handle.stage("Wrote \(finished.count)/\(total) documents")
                if let next = waiting.popFirst() {
                    try Task.checkCancellation()
                    enqueue(next)
                }
            }
            return finished
        }
        let ordered = written.sorted { $0.order < $1.order }
        return ordered.first(where: { $0.name.hasPrefix("00") })?.url ?? ordered.first?.url
    }

    /// The model names the files; keep each inside the output folder and prevent concurrent races on duplicate names.
    private static func assignments(for plan: Plan) -> [Assignment] {
        var seenNames = Set<String>()
        return plan.documents.enumerated().compactMap { order, doc in
            let name = doc.file.split(separator: "/").suffix(2).joined(separator: "/")
                .replacingOccurrences(of: "..", with: "")
            guard !name.isEmpty, seenNames.insert(name).inserted else { return nil }
            return Assignment(order: order, name: name, doc: doc)
        }
    }

    private func writeDocument(_ assignment: Assignment, outline: String, language: String) async throws -> Written {
        // The diagram is drawn from the document's brief, not from its text, so both calls run at once.
        async let drawing = diagram(for: assignment, language: language)
        let prompt = """
        Write the document "\(assignment.doc.title)" (\(assignment.name)) of this documentation set:
        \(outline)

        What it must cover: \(assignment.doc.brief)

        For every statement say whether it is confirmed from code, from config, from documents, \
        inferred from patterns, or unknown. Link to the other documents of the set where useful. \
        Start with a level-1 heading.
        """ + language
        var text = try await MarkdownCall(root: root, prompt: prompt, operation: .auditPlan, detail: assignment.name)
            .answer(onStage: { _ in }, record: record)
        if let spec = await drawing {
            text += "\n\n## Diagram\n\n**Question:** \(spec.question)\n\n```mermaid\n\(DiagramAI.mermaid(spec))\n```\n"
        }
        let url = outputFolder.appendingPathComponent(assignment.name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try AtomicFile.write(text, to: url)
        return Written(order: assignment.order, name: assignment.name, url: url)
    }

    /// The diagram of one audit document, drawn from its brief; nil when the plan asks for none or the call fails (the document
    /// is written without it).
    private func diagram(for assignment: Assignment, language: String) async -> DiagramSpec? {
        guard let kind = DiagramKind(rawValue: assignment.doc.diagram) else { return nil }
        let prompt = DiagramAI.prompt(kind: kind, instruction: "The diagram illustrates this document: \(assignment.doc.brief)",
                                      sources: [], root: root) + language
        do {
            return try await DiagramAI.generate(
                DiagramAI.Order(prompt: prompt, root: root, operation: .auditPlan, detail: "diagram:\(assignment.name)"),
                observers: DiagramAI.Observers(onStage: { _ in }, record: record))
        } catch {
            AppLog.workspace.error("Audit diagram failed, the document is written without it: \(error.localizedDescription)")
            return nil
        }
    }
}
