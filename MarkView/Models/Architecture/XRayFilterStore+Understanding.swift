import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// "I need to understand": finds the evidence, asks for the explanation and shows it on the map.
extension XRayFilterStore {
    /// One run of "I need to understand": what was asked and what it may read. `token` tells whether it is still the newest.
    private struct UnderstandingRun {
        let filter: ImportanceRater.Filter
        let token: UUID
        let root: URL
        let db: SemanticDatabase?
        /// Attachments to copy into `attachmentFolder`; nil on a retry that keeps the copies.
        let attachments: [URL]?
        let attachmentFolder: URL?
        /// The open project, when this X-Ray shows one folder of it.
        let wholeProject: [URL]
        let sections: [ArchitectureStore.BookSection]
        /// The files and documents on the map.
        let files: [String]

        var id: String { filter.id }
        var wholeProjectNote: String? {
            wholeProject.first.map {
                "\n\nThe working directory is one folder of the project \($0.path); the whole project is readable too (an additional directory). Read any file the question names, by its absolute path if given; paths in the answer may be absolute or relative to the working directory."
            }
        }
    }

    /// What was found out before the answer is written.
    private struct Evidence {
        let attachmentPaths: [String]
        let files: [XRaySearch.HistoryFile]
        let context: XRaySearch.ProvenanceContext
    }

    /// The assistant's answer, with the components and deployment nodes it could name.
    private struct Reply {
        let result: CLICompletion.Result
        let components: [LogicalComponent]
        let deployment: [ArchNode]
        let commits: Set<String>
        let pullRequests: Set<String>
    }

    /// Both intake entry points use this job. It can answer before X-Ray's first scan,
    /// and retains provisional/streamed evidence when generation or validation fails.
    func understand(filter: ImportanceRater.Filter, root: URL, db: SemanticDatabase?, attachments: [URL]? = nil) {
        let run = beginUnderstanding(filter: filter, root: root, db: db, attachments: attachments)
        tasks.store(Task {
            defer { endUnderstanding(run) }
            do {
                try await answer(run)
            } catch {
                guard understandingTokens[run.id] == run.token else { return }
                understandingAnswers[run.id]?.state = "failed"
                understandingAnswers[run.id]?.message = error is CancellationError ? "Answer generation was cancelled." : error.localizedDescription
                host.bump()
            }
        }, for: "understand:" + run.id)
    }

    /// Replaces what the filter showed before with an empty, loading answer.
    private func beginUnderstanding(filter: ImportanceRater.Filter, root: URL, db: SemanticDatabase?,
                                    attachments: [URL]?) -> UnderstandingRun {
        let id = filter.id
        tasks.cancel(key: "understand:" + id)
        let previousAttachments = understandingAnswers[id]?.attachments ?? []
        if let attachments {
            clearUnderstandingAttachments(filterId: id)
            understandingInputAttachments[id] = attachments
        }
        let token = UUID()
        // A folder X-Ray answers from its folder, but the question may name any file of the open
        // project (Boris asked about docs/raw/… from a feature folder's X-Ray): the whole project is
        // readable too, and the agent is told so.
        let wholeProject: [URL] = (host.projectRoot?.standardizedFileURL).map { $0.path == root.standardizedFileURL.path ? [] : [$0] } ?? []
        let attachmentFolder = attachments?.isEmpty == false ? ProjectPaths.understandingFolder(root).appendingPathComponent(token.uuidString) : nil
        if let attachmentFolder { understandingAttachmentFolders[id] = attachmentFolder }
        understandingTokens[id] = token
        understandingAnswers[id] = .init(question: filter.criterion)
        if attachments == nil { understandingAnswers[id]?.attachments = previousAttachments }
        liveSearch[id] = nil
        host.bump()
        let current = host.snapshot
        let files = Array(Set((current?.view("modules")?.nodes.compactMap(\.path) ?? [])
                             + (current?.view("docs")?.nodes.compactMap(\.path) ?? [])))
        return UnderstandingRun(filter: filter, token: token, root: root, db: db, attachments: attachments,
                                attachmentFolder: attachmentFolder, wholeProject: wholeProject,
                                sections: ArchitectureStore.bookSections(in: current), files: files)
    }

    private func endUnderstanding(_ run: UnderstandingRun) {
        if understandingTokens[run.id] != run.token, let attachmentFolder = run.attachmentFolder {
            // task: deletes the folder of a run that was replaced or reset; it ends on its own and must finish when the window closes
            Task.detached { try? FileManager.default.removeItem(at: attachmentFolder) }
        }
        if understandingTokens[run.id] == run.token { liveSearch[run.id] = nil }
    }

    /// Stops a run that was replaced or reset; `understand` ignores what it throws.
    private func ensureCurrent(_ run: UnderstandingRun) throws {
        guard understandingTokens[run.id] == run.token else { throw CancellationError() }
    }

    private func answer(_ run: UnderstandingRun) async throws {
        let attachmentPaths = try await copyAttachments(run)
        let candidates = try await showKeywordCandidates(run)
        let files = try await evidenceFiles(run, attachmentPaths: attachmentPaths, candidates: candidates)
        let context = try await readHistory(run, files: files)
        let reply = try await askForAnswer(run, evidence: Evidence(attachmentPaths: attachmentPaths, files: files, context: context))
        let places = try await showPlaces(of: reply, run: run)
        try await publish(reply, places: places, run: run)
    }

    private func copyAttachments(_ run: UnderstandingRun) async throws -> [String] {
        if let folder = run.attachmentFolder, let attachments = run.attachments {
            let root = run.root
            let paths = try await Task.detached {
                try UnderstandingAttachments.copy(attachments, to: folder, root: root)
            }.value
            try ensureCurrent(run)
            understandingAnswers[run.id]?.attachments = paths
        }
        return understandingAnswers[run.id]?.attachments ?? []
    }

    /// Local candidates are useful even when the CLI is unavailable. Answer
    /// generation does not depend on a second AI call to extract keywords.
    private func showKeywordCandidates(_ run: UnderstandingRun) async throws -> [String] {
        let id = run.id, files = run.files, root = run.root
        let terms = run.filter.criterion.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .filter { $0.count >= 3 }.map(String.init)
        let found = await Task.detached(priority: .userInitiated) {
            FilterSearch.scoreFiles(files, root: root, terms: terms)
        }.value
        try ensureCurrent(run)
        let paths = found.filter { $0.value.score > 0 }.sorted { $0.value.score > $1.value.score }.prefix(30).map(\.key)
        var candidates = understandingRatings[id] ?? [:]
        for path in paths { candidates["p:" + path] = .init(level: "strong", reason: "Question keyword candidate", provisional: true) }
        understandingRatings[id] = candidates
        if var next = host.snapshot {
            next.ratings[id] = candidates
            host.show(next)
            host.bump()
        }
        understandingAnswers[id]?.message = "Finding evidence in code and documents…"
        host.bump()
        return paths
    }

    /// The files whose history explains the question: the assistant's choice, else the keyword candidates.
    private func evidenceFiles(_ run: UnderstandingRun, attachmentPaths: [String],
                               candidates: [String]) async throws -> [XRaySearch.HistoryFile] {
        let root = run.root
        var files = try await discoverEvidence(run, attachmentPaths: attachmentPaths)
        try ensureCurrent(run)
        if files.isEmpty {
            files = await Task.detached {
                XRaySearch.historyFiles(["files": candidates.prefix(8).map { ["path": $0, "start": 1, "end": 120] }], root: root)
            }.value
        }
        for file in files { understandingRatings[run.id, default: [:]]["p:" + file.path] = .init(level: "strong", reason: "Answer evidence candidate", provisional: true) }
        return files
    }

    private func discoverEvidence(_ run: UnderstandingRun, attachmentPaths: [String]) async throws -> [XRaySearch.HistoryFile] {
        let root = run.root
        do {
            var request = XRaySearch.understandingScopeRequest(query: run.filter.criterion, root: root, attachments: attachmentPaths, project: host.project)
            request.extraReadableFolders = run.wholeProject
            if let note = run.wholeProjectNote { request.prompt += note }
            let scope = try await AIOperation<CLICompletion.Request, CLICompletion.Result>.ask(request, name: "understand-scope")
            try ensureCurrent(run)
            scope.record(in: run.db)
            return await Task.detached { XRaySearch.historyFiles(scope.structured, root: root) }.value
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Discovery is a hint, never a gate. The answer agent can still read
            // all files; unavailable history is explicitly noted in its context.
            AppLog.index.notice("X-Ray evidence discovery failed, answering without it: \(error.localizedDescription)")
            return []
        }
    }

    private func readHistory(_ run: UnderstandingRun, files: [XRaySearch.HistoryFile]) async throws -> XRaySearch.ProvenanceContext {
        // Pull requests need `gh`: only the opt-in GitHub integration may run it. Read the
        // switch once so the progress line and the history agree.
        let includePullRequests = GitHubSettings.enabled
        understandingAnswers[run.id]?.message = includePullRequests ? "Reading git history and pull requests…" : "Reading git history…"
        host.bump()
        let context = await XRaySearch.provenance(root: run.root, files: files, includePullRequests: includePullRequests)
        try Task.checkCancellation()
        try ensureCurrent(run)
        return context
    }

    private func askForAnswer(_ run: UnderstandingRun, evidence: Evidence) async throws -> Reply {
        let id = run.id, token = run.token, root = run.root, sections = run.sections
        let components = host.snapshot?.components ?? []
        let nodes = Self.deploymentNodes(in: host.snapshot)
        let bookHints = host.snapshot.map { ArchitectureStore.bookHints(for: run.filter.criterion, in: $0) } ?? []
        let inquiry = XRaySearch.Inquiry(query: run.filter.criterion,
                                         hints: evidence.files.map { "- \($0.path):\($0.start)-\($0.end)" } + bookHints, root: root,
                                         components: Self.componentLines(in: host.snapshot),
                                         deployment: Self.deploymentLines(nodes), project: host.project)
        var request = XRaySearch.understandingRequest(inquiry, context: evidence.context, attachments: evidence.attachmentPaths)
        request.extraReadableFolders = run.wholeProject
        if let note = run.wholeProjectNote { request.prompt += note }
        let result = try await AIOperation<CLICompletion.Request, CLICompletion.Result>.ask(request, name: "understand", onActivity: { activity in
            Task { @MainActor in
                guard self.understandingTokens[id] == token, self.understandingAnswers[id]?.state == "loading" else { return }
                if case .read(let path) = activity {
                    self.understandingAnswers[id]?.message = "Reading " + (path as NSString).lastPathComponent + "…"
                    self.host.bump()
                }
                if case .answerDelta = activity {
                    self.receiveSearch(activity, filterId: id, root: root, sections: sections)
                }
            }
        })
        try Task.checkCancellation()
        try ensureCurrent(run)
        result.record(in: run.db)
        return Reply(result: result, components: components, deployment: nodes,
                     commits: evidence.context.commits, pullRequests: evidence.context.pullRequests)
    }

    /// Marks the places of the answer on the map.
    private func showPlaces(of reply: Reply, run: UnderstandingRun) async throws -> [XRaySearch.Place] {
        let id = run.id, root = run.root, result = reply.result
        let places = await Task.detached {
            XRaySearch.places(from: (result.structured as? [String: Any])?["steps"], root: root)
        }.value
        try ensureCurrent(run)
        let marks = Self.searchTable(places, sections: run.sections, confirmed: true)
        understandingRatings[id, default: [:]].merge(marks) { _, confirmed in confirmed }
        // Keep these even if the explanatory part is empty or invalid.
        if var next = host.snapshot {
            var table = next.ratings[id] ?? [:]
            table.merge(marks) { _, confirmed in confirmed }
            next.ratings[id] = table
            host.show(next)
            host.bump()
        }
        return places
    }

    /// Reads the explanation and shows it with everything it cites.
    private func publish(_ reply: Reply, places: [XRaySearch.Place], run: UnderstandingRun) async throws {
        let id = run.id, root = run.root, result = reply.result
        let components = reply.components, nodes = reply.deployment
        let commits = reply.commits, pullRequests = reply.pullRequests
        let projectURL = host.projectRoot
        let parsed = try await Task.detached {
            try UnderstandingAnswer.parse((result.structured as? [String: Any])?["explanation"], evidence: .init(
                root: root, project: projectURL, components: Set(components.map(\.id)),
                deployment: Set(nodes.map { String($0.id.dropFirst(2)) }),
                commits: commits, pullRequests: pullRequests))
        }.value
        try ensureCurrent(run)
        // Typed citations are authoritative, even if the AI forgot a highlight/step.
        let citedPlaces = parsed.sources.filter { $0.kind == .code || $0.kind == .document }.map {
            XRaySearch.Place(path: $0.path, start: $0.start, end: $0.end, title: $0.label, why: "Cited in the answer", step: "Evidence")
        }
        let allPlaces = Array(Set(places + citedPlaces)).sorted { ($0.path, $0.start) < ($1.path, $1.start) }
        let table = Self.citedRatings(parsed.sources, places: allPlaces, sections: run.sections)
        understandingRatings[id] = table
        if var next = host.snapshot {
            next.ratings[id] = table
            host.show(next)
        }
        searchAnswers[id] = .init(question: run.filter.criterion, answer: parsed.markdown(question: run.filter.criterion),
            steps: [.init(title: "Evidence", places: allPlaces.map { .init(path: $0.path, start: $0.start, end: $0.end, title: $0.title, why: $0.why) })])
        understandingAnswers[id]?.answer = parsed
        understandingAnswers[id]?.state = "ready"
        understandingAnswers[id]?.message = ""
        host.bump()
    }

    private static func citedRatings(_ sources: [UnderstandingAnswer.Source], places: [XRaySearch.Place],
                                     sections: [ArchitectureStore.BookSection]) -> [String: ImportanceRater.Rating] {
        var table = searchTable(places, sections: sections, confirmed: true)
        for source in sources {
            if source.kind == .component { table["c:" + source.target] = .init(level: "strong", reason: source.label, provisional: false) }
            if source.kind == .deployment { table["dep:" + source.target] = .init(level: "strong", reason: source.label, provisional: false) }
        }
        return table
    }
}
