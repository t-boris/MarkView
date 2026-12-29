import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Deterministic scan

extension ArchitectureStore {
    /// Deterministic scan (no AI). Keeps AI descriptions and the Deployment view
    /// from the previous snapshot for nodes that still exist.
    func scan(root: URL, db: SemanticDatabase?) {
        guard !busy else { return }
        let token = beginRun()
        tasks.store(Task {
            _ = await performScan(root: root, db: db)
            // Explicit, not deferred: the outlines below run after the flag is released.
            endRun(token)
            // Contents: stored outlines at once, then new or changed files.
            if token == runToken { outlineContents(root: root) }
        }, for: "scan")
    }

    /// The scan itself, shared by `scan` and the automatic pipeline. Returns the scanner's
    /// result once it is committed, or nil when the run was cancelled or the store moved
    /// to another root meanwhile (nothing is committed then).
    func performScan(root: URL, db: SemanticDatabase?) async -> ArchitectureScanner.Result? {
        setStatus("Scanning project…")
        let previous = snapshot
        let result = await runScanner(root: root)
        // Cancelled by `reset` or moved to another workspace: commit nothing.
        guard !Task.isCancelled, rootPath == root.standardizedFileURL.path else { return nil }
        progress?.done = 0
        progress?.total = 0
        progress?.unit = nil
        progress?.current = "Preparing source digest and feature evidence"
        var next = Self.rescanned(previous: previous, result: result)
        pendingDeploymentSignature = result.deploymentSignature
        let indexed = result.sourceIndex
        let scannedModules = result.modules
        let (plan, features) = await Task.detached(priority: .utility) {
            (XRayDigest.plan(root: root, modules: scannedModules, indexed: indexed),
             FeatureEvidence.read(root: root, modules: scannedModules))
        }.value
        progress?.current = "Following entry points through the code"
        var scenarios: [EntryScenario] = []
        var source: ScenarioSource?
        if let indexed {
            let current = await ScenarioSource.read(indexed, root: root)
            // Unchanged code under unchanged declarations keeps the entry points already read from it.
            if current == scenarioSource, let known = entryScenarios { scenarios = known }
            else { scenarios = await Self.scenarios(of: indexed, from: current, root: root) }
            source = current
        }
        guard !Task.isCancelled, rootPath == root.standardizedFileURL.path else { return nil }
        progress?.current = "Building logical clusters"
        next.features = features
        next.interpretation = previous?.interpretation
        if previous?.features != features { next.interpretation?.signature = nil }
        if next.logicalSignature != plan.signature {
            next.logicalSignature = plan.signature
            next = LogicalView.applyClusters(XRayCluster.clusters(plan: plan), to: next)
        } else {
            next = LogicalView.apply(next)
        }
        progress?.current = "Calculating coverage"
        next.codeCoverage = await codeCoverage(modules: result.modules, model: next.codeModel, skipped: result.skipped,
                                               inventory: next, index: indexed)
        guard !Task.isCancelled, rootPath == root.standardizedFileURL.path else { return nil }
        sourceIndex = indexed
        entryScenarios = scenarios
        scenarioSource = source
        commit(next, db: db)
        markStage("scan", status: .completed)
        if progress?.stages == nil { setStatus(nil) }
        // Local structure is available without an assistant. AI enrichment starts
        // only from the visible Analyze action or the automatic pipeline.
        return result
    }

    /// Every entry point of the code with its path, computed off the main thread.
    nonisolated static func scenarios(of index: SourceIndexSnapshot, from source: ScenarioSource, root: URL) async -> [EntryScenario] {
        await Task.detached(priority: .utility) {
            EntryScenarios.find(index, contactPoints: source.declared) { (try? String(contentsOf: root.appendingPathComponent($0), encoding: .utf8)) ?? "" }
        }.value
    }

    /// What the entry points and what each reaches are read from: a generation of the index, and what the project
    /// declares as its own ways to a model, a database or a cache. A change of either reads them again.
    struct ScenarioSource: Equatable, Sendable {
        let generation: String
        let declared: ContactPoints

        nonisolated static func read(_ index: SourceIndexSnapshot, root: URL) async -> ScenarioSource {
            await Task.detached(priority: .utility) {
                // A file of declarations that cannot be read is reported where the Living map is built; the scan goes on without it.
                ScenarioSource(generation: index.id, declared: (try? ContactPointsStore.load(root)) ?? ContactPoints())
            }.value
        }
    }

    /// The scanner off the main thread, its phases shown in `progress`.
    private func runScanner(root: URL) async -> ArchitectureScanner.Result {
        if !advanceStage("scan", title: "Scanning the project", usesAssistant: false, detail: "Reading project files") {
            let started = Date()
            progress = AnalysisProgress(step: 1, steps: 1, title: "Scanning the project", scope: nil,
                                        startedAt: started, stepStartedAt: started, current: "Reading project files",
                                        stages: [.init(id: "scan", title: "Source scan", status: .active)])
        }
        var configured = ArchitectureScanner(root: root)
        configured.onProgress = { [weak self] phase, done, total in
            Task { @MainActor in
                guard let self, self.progress != nil else { return }
                let scanningStage = self.progress?.stages?.first(where: { $0.id == "scan" })?.status == .active
                guard scanningStage || self.progress?.steps == 1 else { return }
                self.progress?.current = phase
                self.progress?.done = done
                self.progress?.total = total
                self.progress?.unit = total > 0 ? "files" : nil
            }
        }
        let scanner = configured
        return await Task.detached(priority: .userInitiated) { scanner.run() }.value
    }

    /// The previous snapshot's AI work carried onto the fresh scan.
    private static func rescanned(previous: ArchitectureSnapshot?, result: ArchitectureScanner.Result) -> ArchitectureSnapshot {
        let modules = carryDescriptions(from: previous?.view("modules"), into: result.modules)
        var views = [modules]
        if let deployment = previous?.view("deployment") { views.append(deployment) }
        views.append(carryBookAnnotations(from: previous?.view("docs"), into: result.docs))
        return ArchitectureSnapshot(views: views, coverage: result.coverage, metrics: result.metrics,
                                    coverageReport: result.coverageReport,
                                    deploymentSignature: previous?.deploymentSignature,
                                    systemName: previous?.systemName, systemPurpose: previous?.systemPurpose,
                                    components: previous?.components ?? [],
                                    assignments: previous?.assignments ?? [:],
                                    overrides: previous?.overrides ?? [:],
                                    logicalSignature: previous?.logicalSignature,
                                    language: previous?.language,
                                    logicalDraft: previous?.logicalDraft ?? false,
                                    ratings: (previous?.ratings ?? [:]).mapValues {
                                        keepBookRatings(XRayFilterStore.keepCurrentRatings($0, modules: modules), docs: result.docs)
                                    },
                                    deploymentHints: result.deploymentHints, scannedAt: Date(),
                                    enrichedAt: previous?.enrichedAt, gitHead: result.gitHead,
                                    codeSequences: previous?.codeSequences, codeModel: previous?.codeModel,
                                    processGraphs: previous?.processGraphs, processCatalogs: previous?.processCatalogs)
    }

    /// AI descriptions (and names of folders) of the nodes that still exist.
    private static func carryDescriptions(from old: ArchView?, into scanned: ArchView) -> ArchView {
        guard let old else { return scanned }
        var modules = scanned
        let byId = Dictionary(old.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for i in modules.nodes.indices {
            guard let before = byId[modules.nodes[i].id] else { continue }
            modules.nodes[i].summary = before.summary
            modules.nodes[i].role = before.role
            modules.nodes[i].summarySignature = before.summarySignature
            if before.kind != "file", before.name != modules.nodes[i].name, before.summary != nil {
                modules.nodes[i].name = before.name
            }
        }
        return modules
    }

    /// What the code model covers of the scanned sources, computed off the main thread.
    func codeCoverage(modules: ArchView, model: CodeArchitectureModel?,
                      skipped: [CodeCoverage.Skipped], inventory: ArchitectureSnapshot, index: SourceIndexSnapshot?) async -> CodeCoverage {
        let sourceFileCount = automaticSourceFileCount(modules)
        return await Task.detached(priority: .userInitiated) {
            CodeArchitecture.coverage(modules: modules, model: CodeArchitecture.currentModel(model, modules: modules),
                                      skipped: skipped, capabilities: .current, sourceFileCount: sourceFileCount,
                                      indexedPaths: CodeArchitecture.indexedPaths(inventory, index: index))
        }.value
    }

    /// The source file count behind the size cap of the automatic analysis (DEC-003), for
    /// the coverage reasons; nil for a folder X-Ray, which is never analyzed automatically.
    private func automaticSourceFileCount(_ modules: ArchView) -> Int? {
        projectRoot == nil ? modules.nodes.filter { $0.kind == "file" && $0.language != "markdown" }.count : nil
    }
}
