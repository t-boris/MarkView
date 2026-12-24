import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The assistant reads the code and proposes the project's layers, only when the person asks. Its proposal waits for the
/// person's review; nothing is written until they save it in the editor of the layers.
extension AuditHost {
    /// What the person asks for on a project that already has layers.
    enum LayersMode: String {
        case again = "Propose again"
        case refine = "Refine the current layers"
    }

    /// Who reads the code, as the screen names them.
    struct LayersReader: Equatable {
        let name: String
        let model: String
        /// False when the assistant is not on this Mac: there is nobody to ask.
        let isInstalled: Bool

        var title: String { "\(name) · \(model)" }
    }

    /// One run of the assistant.
    struct LayersRun: Equatable, Identifiable {
        let id = UUID()
        let reader: LayersReader
        /// Nil on a project without layers, where there is nothing to choose.
        let mode: LayersMode?
        let started = Date()
    }

    typealias LayersProposal = (answer: AuditLayersAnswer, assumptions: [String])

    /// A proposal the person has not saved or closed yet. It is the only place that holds the reasons.
    struct LayersReview: Equatable, Identifiable {
        let run: LayersRun
        let answer: AuditLayersAnswer
        /// What the assistant assumed when nobody answered its question.
        let assumptions: [String]
        /// The layers the proposal would replace, or nil when the project has none.
        let saved: AuditRules?
        /// The paths of every file of the project, for telling a folder that does not exist.
        let projectFiles: [String]

        var id: UUID { run.id }
    }

    /// How a run ended without a proposal.
    enum LayersEnding: Equatable {
        case cancelled
        /// The run itself failed.
        case failed(String)
        /// The assistant answered, in a form that cannot be used.
        case unusable(String)
    }

    enum LayersRequest: Equatable {
        case idle
        case reading(LayersRun)
        case ended(LayersRun, LayersEnding)
        case review(LayersReview)
    }

    /// The project's assistant and model as they are chosen now: what a run started now would use.
    var layersReader: LayersReader {
        let assistant = passAssistant
        let model = (assistant.model ?? "").trimmingCharacters(in: .whitespaces)
        return LayersReader(name: assistant.tool.displayName, model: model.isEmpty ? "default model" : model,
                            isInstalled: CLIToolLocator.resolve(assistant.tool) != nil)
    }

    var isReadingForLayers: Bool {
        if case .reading = layersRequest { return true }
        return false
    }

    /// The proposal in review, or nil.
    var layersReview: LayersReview? {
        if case .review(let review) = layersRequest { return review }
        return nil
    }

    /// Define layers from the code: the assistant starts reading. A project that has layers needs the person's choice of
    /// `mode`; without it nothing starts. A check of the rules may run beside it, because both only read.
    func defineLayers(_ mode: LayersMode? = nil) {
        guard let root, !isReadingForLayers, layersReview == nil else { return }
        let saved = savedLayers
        guard saved == nil || mode != nil else { return }
        let current = LayersRun(reader: layersReader, mode: saved == nil ? nil : mode)
        layersRequest = .reading(current)
        let session = AuditSemanticPass.Session(root: root, assistant: passAssistant, database: project.database)
        let refined = current.mode == .refine ? saved : nil
        tasks.store(Task { [weak self] in
            let outcome: Result<LayersProposal, Error>
            do { outcome = .success(try await AuditLayersPass.propose(refining: refined, session: session)) } catch { outcome = .failure(error) }
            let files = (try? outcome.get()) == nil ? [] : await AuditSource.listFiles(root: root)
            self?.finishLayers(current, outcome: outcome, projectFiles: files)
        }, for: Self.layersKey)
    }

    /// Cancel: the assistant ends and nothing is changed.
    func cancelLayers() {
        guard case .reading(let run) = layersRequest else { return }
        tasks.cancel(key: Self.layersKey)
        layersRequest = .ended(run, .cancelled)
    }

    /// The editor was closed: the proposal and its reasons are gone.
    func closeLayersReview() {
        if layersReview != nil { layersRequest = .idle }
    }

    /// Takes the outcome of the run that is still being waited for; the answer of a cancelled run, or of a run for a
    /// project the window left, changes nothing.
    private func finishLayers(_ run: LayersRun, outcome: Result<LayersProposal, Error>, projectFiles: [String]) {
        guard !Task.isCancelled, layersRequest == .reading(run) else { return }
        let seconds = Int(Date().timeIntervalSince(run.started))
        switch outcome {
        case .success(let (answer, assumptions)):
            layersRequest = .review(LayersReview(run: run, answer: answer, assumptions: assumptions, saved: savedLayers, projectFiles: projectFiles))
            // Counts and the duration only (REQ-009).
            AppLog.store.info("Audit layers: \(answer.layers.count) proposed, \(seconds) s")
        case .failure(let unusable as AuditLayersAnswer.Unusable):
            layersRequest = .ended(run, .unusable(unusable.message))
            AppLog.store.info("Audit layers: unusable answer, \(seconds) s")
        case .failure(let error):
            let reason = error is CancellationError ? "The run was stopped before it answered." : error.localizedDescription
            layersRequest = .ended(run, .failed(reason))
            AppLog.store.info("Audit layers: the run failed, \(seconds) s")
        }
    }
}
