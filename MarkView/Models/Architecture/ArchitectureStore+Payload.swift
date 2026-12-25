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

    /// A scenario of the Code view's list: automatic or manual, and stale when a cited
    /// file changed since the trace.
    struct CodeSequenceInfo: Encodable {
        let title: String
        let scope: String
        let auto: Bool
        let stale: Bool
        let createdAt: Date
    }

    /// Everything the Architecture tab renders, as a JSON object literal.
    func payloadJSON(mode: String? = nil) async -> String {
        let current = payload(mode: mode)
        let organismModel = currentOrganismModelForBook()
        let index = sourceIndex, outlines = self.outlines, qaRoot = project ?? rootPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
        return (try? await ProcessGraphSource.offMain {
            var prepared = current
            prepared.prepare(qaRoot: qaRoot, outlines: outlines, index: index, organismModel: organismModel)
            try Task.checkCancellation()
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            return String(decoding: try encoder.encode(prepared), as: UTF8.self)
        }) ?? "{}"
    }

    /// The Organism model when it belongs to the same X-Ray snapshot, so Project Book stays consistent with Organism.
    private func currentOrganismModelForBook() -> OrganismProgramModel? {
        guard let model = organism.editorState.model else { return nil }
        if model.sourceKind == .liveWorkspace { return model }
        if !model.gitRevision.isEmpty, let head = snapshot?.gitHead, !head.isEmpty,
           model.gitRevision == head || model.gitRevision.hasPrefix(head) || head.hasPrefix(model.gitRevision) {
            return model
        }
        return nil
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
                            processLanguages: Dictionary(uniqueKeysWithValues: ActionOutputLanguage.options))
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
    var bookOrgans: [ArchitectureInterpretation.Organ] = []
    /// The automatic code analysis, for the Code view's status line.
    let automaticState: ArchitectureStore.AutomaticStatePayload
    /// The automatic pipeline applies to this X-Ray (the project's, not a folder's):
    /// Refresh runs it, with the automatic scenarios.
    let automaticAnalysis: Bool
    /// One entry per `snapshot.codeSequences`, in the same order: what the scenario
    /// list shows (the snapshot's own sequences carry the diagram and citations).
    var codeSequenceInfo: [ArchitectureStore.CodeSequenceInfo] = []
    let processLanguages: [String: String]
    var qaLinks: [WorkflowQALink] = [], qaScenarios: [QAScenarioSummary] = []

    /// QA links, the scenario list and the Code view, built from the snapshot.
    mutating func prepare(qaRoot: URL?, outlines: [String: XRayContent.Outline], index: SourceIndexSnapshot?,
                          organismModel: OrganismProgramModel? = nil) {
        if let qaRoot { (qaLinks, qaScenarios) = PRWorkflowImpactRunner.applyQALinks(root: qaRoot, to: &pr) }
        if let sequences = snapshot?.codeSequences, !sequences.isEmpty {
            let modules = snapshot?.view("modules")
            codeSequenceDiagrams = sequences.map { DiagramAI.sequenceMermaid($0.diagram) }
            codeSequenceInfo = sequences.map { sequence in
                ArchitectureStore.CodeSequenceInfo(title: sequence.diagram.title, scope: sequence.scope, auto: sequence.auto,
                                                   stale: modules.map { sequence.isStale(modules: $0) } ?? false,
                                                   createdAt: sequence.createdAt)
            }
        }
        if let index, let map = snapshot?.interpretation, map.signature == index.id {
            bookOrgans = map.organs
        } else if let model = organismModel, let groups = model.anatomy?.organGroups, !groups.isEmpty {
            let organsByModule = model.anatomy?.organs ?? [:]
            let filesByID = Dictionary(uniqueKeysWithValues: model.files.map { ($0.id, $0) })
            bookOrgans = groups.compactMap { group -> ArchitectureInterpretation.Organ? in
                let members = group.fileIds ?? group.evidence?.fileIds ?? group.moduleIds
                guard !members.isEmpty else { return nil }
                let role: String?
                if let runtimeRole = group.runtimeRole {
                    role = runtimeRole.rawValue
                } else {
                    var counts: [OrganismPhysiologicalSystem: Int] = [:]
                    let moduleIDs = group.moduleIds.isEmpty
                        ? Set(members.compactMap { filesByID[$0]?.moduleId })
                        : Set(group.moduleIds)
                    for modID in moduleIDs {
                        if let sys = organsByModule[modID]?.system { counts[sys, default: 0] += 1 }
                    }
                    role = counts.max(by: { $0.value < $1.value })?.key.rawValue
                }
                let purpose = group.evidence?.responsibility
                    ?? "\(members.count) member\(members.count == 1 ? "" : "s") (\(group.loc) lines)"
                return ArchitectureInterpretation.Organ(
                    id: group.id,
                    name: group.name,
                    purpose: purpose,
                    members: members,
                    system: group.runtimeSystem ?? (group.id == "organ:unassigned" ? "Unresolved code" : nil),
                    role: role
                )
            }
        }
        snapshot = snapshot.map { Self.withCodeArchitecture(XRayContent.addingOutlines(to: $0, outlines: outlines), index: index) }
    }

    private static func withCodeArchitecture(_ snapshot: ArchitectureSnapshot, index: SourceIndexSnapshot?) -> ArchitectureSnapshot {
        var next = snapshot
        next.views.removeAll { $0.id == "code" || $0.id == "functional" }
        let code = CodeArchitecture.view(snapshot, index: index)
        next.views.append(code)
        if let index {
            // Keep the exact file projection for PR reviews, overlays and overrides.
            next.views.append(FunctionalArchitecture.view(snapshot, index: index, code: code))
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
