import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - AI analysis

extension ArchitectureStore {
    /// Assistant processes one Analyze runs at once, as before the Book joined the naming: three naming calls and the deployment map.
    private static let analysisSideBySide = 4

    /// Enriches the source-index projection with names, responsibilities and deployment evidence.
    func analyze(root: URL, db: SemanticDatabase?) {
        guard !busy, let current = snapshot, let modules = current.view("modules") else { return }
        let token = beginRun()
        let started = Date()
        tasks.store(Task {
            defer { endRun(token) }
            do {
                try await runAnalysisStages(of: current, modules: modules, root: root, db: db, started: started)
            } catch is CancellationError {
                // Stopped: what landed is kept below.
            } catch {
                self.error = "Analysis failed: \(error.localizedDescription)"
            }
            // What the stages showed unsaved; not after `reset`, when what the store shows is another workspace's.
            if token == runToken, showsUnsaved, let found = snapshot { commit(found, db: db) }
            setStatus(nil)
        }, for: "analysis")
    }

    private func runAnalysisStages(of current: ArchitectureSnapshot, modules: ArchView, root: URL,
                                   db: SemanticDatabase?, started: Date) async throws {
        // Every assistant call of this run takes one of these, so the stages that run side by side stay within one limit.
        let slots = SideBySide.Slots(limit: Self.analysisSideBySide)
        beginStep(1, "Finding the structure", started: started)
        let (plan, clusters) = await Self.structure(of: modules, root: root)
        try Task.checkCancellation()
        // The clusters under provisional names, on screen right away.
        if current.components.isEmpty || current.logicalDraft {
            update(save: true, db: db) {
                $0.logicalSignature = plan.signature
                $0 = LogicalView.applyClusters(clusters, names: [:], grouping: nil, to: $0)
            }
        }

        beginStep(2, "Naming components", started: started)
        setProgressScope("\(clusters.count) components across \(plan.units.count) files")
        async let deployment = mapDeployment(in: current, plan: plan, root: root, db: db, slots: slots)
        // The Book reads only its own view and the naming only the folders, and each writes only its own part of the
        // snapshot (`update`), so the chapters are annotated while the components are named.
        async let book: Void = annotateBook(root: root, db: db, only: nil, slots: slots)
        if !clusters.isEmpty { try await nameClusters(clusters, plan: plan, root: root, db: db, slots: slots) }

        beginStep(3, "Mapping deployment", started: started)
        var deploymentView: ArchView?
        var deploymentError: String?
        do {
            deploymentView = try await deployment
        } catch let empty as EmptyDeploymentMap {
            // Keep the previous map and its signature, so the next Analyze maps again.
            deploymentError = empty.localizedDescription
        }
        commitEnrichment(deployment: deploymentView, db: db)
        if let deploymentError { self.error = deploymentError }

        beginStep(4, "Annotating the book", started: started)
        showBookProgress()
        try await book

        beginStep(5, "Indexing file contents", started: started)
        // The outlines of the scan's own build are superseded by this one, which shows its progress.
        tasks.cancel(key: "outline")
        await buildOutlines(root: root)
    }

    nonisolated private static func structure(of modules: ArchView, root: URL) async -> (XRayDigest.Plan, [XRayCluster.Cluster]) {
        await Task.detached(priority: .userInitiated) { () -> (XRayDigest.Plan, [XRayCluster.Cluster]) in
            let source: SourceIndexSnapshot?
            if let saved = try? SourceCodeIndex.stored(root: root, scope: "xray") {
                source = saved
            } else {
                let files = await AuditSource.readFiles(root: root)
                source = (try? SourceCodeIndex.snapshot(root: root, texts: files.texts, configurations: files.configurations, scope: "xray"))
                    ?? SourceCodeIndex.analyze(texts: files.texts, configurations: files.configurations)
            }
            let plan = XRayDigest.plan(root: root, modules: modules, indexed: source)
            return (plan, XRayCluster.clusters(plan: plan))
        }.value
    }

    private func commitEnrichment(deployment: ArchView?, db: SemanticDatabase?) {
        update(save: true, db: db) { next in
            if let deployment {
                next.views.removeAll { $0.id == "deployment" }
                next.views.insert(deployment, at: next.views.firstIndex { $0.id == "docs" } ?? next.views.count)
                next.deploymentSignature = pendingDeploymentSignature ?? next.deploymentSignature
            }
            next.enrichedAt = Date()
            next.language = Self.graphLanguage
        }
    }

    /// Stop a running analysis; the assistant's process is terminated.
    func cancelAnalysis() {
        tasks.cancel(key: "analysis")
        processes.cancel()
    }
}
