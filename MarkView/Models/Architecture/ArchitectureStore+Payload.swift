import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Web view payload

extension ArchitectureStore {
    /// `AutomaticState` as the page reads it: a `kind` plus the case's detail.
    struct AutomaticStatePayload: Encodable {
        /// idle | scanning | analyzing | done | unavailable | off | tooLarge | skipped
        let kind: String
        let step: String?
        let reason: String?
        let date: Date?
        let files: Int?

        init(_ state: AutomaticState) {
            switch state {
            case .idle: self.init(kind: "idle")
            case .scanning: self.init(kind: "scanning")
            case .analyzing(let step): self.init(kind: "analyzing", step: step)
            case .done(let date): self.init(kind: "done", date: date)
            case .unavailable(let reason): self.init(kind: "unavailable", reason: reason)
            case .off: self.init(kind: "off")
            case .tooLarge(let files): self.init(kind: "tooLarge", files: files)
            case .skipped(let reason): self.init(kind: "skipped", reason: reason)
            }
        }

        private init(kind: String, step: String? = nil, reason: String? = nil, date: Date? = nil, files: Int? = nil) {
            self.kind = kind; self.step = step; self.reason = reason; self.date = date; self.files = files
        }
    }

    /// A sequence traced from the person's question, and stale when a cited file changed since the trace.
    struct CodeSequenceInfo: Encodable {
        let title: String
        let scope: String
        let stale: Bool
        let createdAt: Date
    }

    /// Everything the Architecture tab renders, as a JSON object literal.
    func payloadJSON(mode: String? = nil) async -> String {
        let current = payload(mode: mode)
        let index = sourceIndex, outlines = self.outlines, qaRoot = project ?? rootPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let system = systemMap
        return (try? await ProcessGraphSource.offMain {
            var prepared = current
            prepared.prepare(qaRoot: qaRoot, outlines: outlines, index: index, system: system)
            try Task.checkCancellation()
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            return String(decoding: try encoder.encode(prepared), as: UTF8.self)
        }) ?? "{}"
    }

    /// What the store holds now; `ArchitecturePayload.prepare` adds the derived parts off the main thread.
    private func payload(mode: String?) -> ArchitecturePayload {
        ArchitecturePayload(mode: mode, snapshot: snapshot.map(filters.withUnderstandingEvidence), status: status, error: error,
                            prSources: review.prSources, pr: review.prOverlay.map(review.withChangeNotes), history: review.historyPicker, busy: busy, describing: Array(describing),
                            filters: Array(filters.allFilters.dropFirst()),
                            root: rootPath, outlining: Array(outlining), activateFilter: filters.activateFilter,
                            searchSummaries: filters.searchSummaries, searchAnswers: filters.searchAnswers,
                            understandingAnswers: filters.understandingAnswers, edgeNotes: edgeNotes,
                            automaticState: AutomaticStatePayload(automaticState),
                            automaticAnalysis: projectRoot == nil,
                            entryScenarios: entryScenarios,
                            processLanguages: Dictionary(uniqueKeysWithValues: ActionOutputLanguage.options),
                            system: systemRecord.map(SystemPayload.init))
    }
}

/// The system map as the page draws it: what each application reported stays on disk, the links say what it proves.
private struct SystemPayload: Encodable {
    /// A line where an application receives what others send it.
    struct Door: Encodable {
        let medium: String
        let path: String
        let line: Int
    }

    let applications: [SystemMap.Application]
    let services: [SystemMap.Service]
    let links: [SystemMap.Link]
    /// By application: the lines it serves, handles commands or subscribes at. The Deployment scene shows the part of
    /// the application a call from another one arrives in.
    let doors: [String: [Door]]
    let unaccounted: [String]
    let complete: Bool

    init(_ record: SystemMapRecord) {
        (applications, services, links) = (record.map.applications, record.map.services, record.map.links)
        (unaccounted, complete) = (record.map.unaccounted, record.complete)
        doors = record.map.ends.mapValues { ends in
            ends.compactMap { end in
                guard ["serves", "handles_command", "subscribes"].contains(end.action), let cited = end.evidence else { return nil }
                return Door(medium: end.medium, path: cited.path, line: cited.line)
            }
        }.filter { !$0.value.isEmpty }
    }
}

private struct ArchitecturePayload: Encodable {
    let mode: String?
    var snapshot: ArchitectureSnapshot?
    let status: String?
    let error: String?
    let prSources: [PRSource]
    var pr: PROverlay?
    /// The commits of the day chosen in the PR X-Ray's date picker.
    let history: HistoryPicker?
    let busy: Bool
    let describing: [String]
    let filters: [ImportanceRater.Filter]
    let root: String?
    let outlining: [String]
    /// "filterId|token": switch the overlay to this filter once per token.
    let activateFilter: String?
    /// The AI's summary of each ⚡ search, by filter id.
    let searchSummaries: [String: String]
    /// The ⚡ search's full answer and its steps, by filter id.
    let searchAnswers: [String: XRayFilterStore.SearchAnswer]
    let understandingAnswers: [String: XRayFilterStore.UnderstandingState]
    /// The AI's explanations of links (arrows), by "view|source|target".
    let edgeNotes: [String: ArchitectureStore.EdgeNote]
    var codeSequenceDiagrams: [String] = []
    /// The automatic code analysis, for the Code view's status line.
    let automaticState: ArchitectureStore.AutomaticStatePayload
    /// The automatic pipeline applies to this X-Ray (the project's, not a folder's):
    /// Refresh runs it.
    let automaticAnalysis: Bool
    /// The entry points of the code, grouped by kind and ranked, each with its path.
    let entryScenarios: [EntryScenario]?
    /// One entry per `snapshot.codeSequences`, in the same order: what the question
    /// list shows (the snapshot's own sequences carry the diagram and citations).
    var codeSequenceInfo: [ArchitectureStore.CodeSequenceInfo] = []
    let processLanguages: [String: String]
    let system: SystemPayload?
    var qaLinks: [WorkflowQALink] = [], qaScenarios: [QAScenarioSummary] = []

    /// QA links, the sequence list and the Code view, built from the snapshot.
    mutating func prepare(qaRoot: URL?, outlines: [String: XRayContent.Outline], index: SourceIndexSnapshot?,
                          system: SystemMap?) {
        if let qaRoot { (qaLinks, qaScenarios) = PRWorkflowImpactRunner.applyQALinks(root: qaRoot, to: &pr) }
        if let sequences = snapshot?.codeSequences, !sequences.isEmpty {
            let modules = snapshot?.view("modules")
            codeSequenceDiagrams = sequences.map { DiagramAI.sequenceMermaid($0.diagram) }
            codeSequenceInfo = sequences.map { sequence in
                ArchitectureStore.CodeSequenceInfo(title: sequence.diagram.title, scope: sequence.scope,
                                                   stale: modules.map { sequence.isStale(modules: $0) } ?? false,
                                                   createdAt: sequence.createdAt)
            }
        }
        snapshot = snapshot.map { Self.withCodeArchitecture(XRayContent.addingOutlines(to: $0, outlines: outlines), index: index, system: system) }
    }

    private static func withCodeArchitecture(_ snapshot: ArchitectureSnapshot, index: SourceIndexSnapshot?,
                                             system: SystemMap?) -> ArchitectureSnapshot {
        var next = snapshot
        next.views.removeAll { $0.id == "code" || $0.id == "functional" }
        if let system, let index = next.views.firstIndex(where: { $0.id == "deployment" }) {
            next.views[index] = ArchitectureStore.deployment(next.views[index], with: system)
        }
        let code = CodeArchitecture.view(snapshot, index: index)
        next.views.append(code)
        if let index {
            // Keep the exact file projection for PR reviews, overlays and overrides.
            next.views.append(FunctionalArchitecture.view(snapshot, index: index, code: code, system: system))
            next.interpretation = nil
            next.features = nil
        }
        if let coverage = snapshot.codeCoverage, coverage.version < CodeCoverage.currentVersion,
           let modules = snapshot.view("modules") {
            next.codeCoverage = CodeArchitecture.coverage(
                modules: modules, model: CodeArchitecture.currentModel(snapshot.codeModel, modules: modules),
                skipped: coverage.skipped, capabilities: .current, indexedPaths: CodeArchitecture.indexedPaths(snapshot, index: index)
            )
        }
        return next
    }
}
