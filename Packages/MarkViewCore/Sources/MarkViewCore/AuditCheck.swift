import Foundation

// MARK: - A check that remembers (REQ-012)

/// What a check keeps between two looks at a project, so that the next one measures only the files that changed.
public struct AuditCheckState: Sendable {
    public internal(set) var texts: [String: String] = [:]
    /// The configuration files that say how imports are resolved. They are not measured.
    public internal(set) var configurations: [String: String] = [:]
    public internal(set) var measurements: [String: AuditFileMeasurement] = [:]
    var fileProblems: [String: [AuditProblem]] = [:]
    /// What each file's text says about its AI readiness.
    var facts: [String: AuditReadiness.FileFacts] = [:]
    /// The limits the kept problems were found with.
    var limits: [String: [Int]] = [:]
    public internal(set) var sourceIndex: SourceIndexSnapshot?

    /// The state before the first look at a project.
    public init() {}

    public var files: [AuditFile] { measurements.values.map(\.file).sorted { $0.path < $1.path } }
}

/// The repeated look at a project: it measures what changed and keeps the rest.
public enum AuditCheck {
    private struct Scanned: Sendable {
        let path: String
        let measurement: AuditFileMeasurement?
        let problems: [AuditProblem]
        let facts: AuditReadiness.FileFacts?
    }

    /// Brings `state` up to `texts`: files that are new or changed are measured and scanned, files that are gone are
    /// dropped. Returns the paths that differ from before. Rules that are off are still found; `AuditRuleSettings.shows`
    /// decides what is shown.
    @discardableResult
    public static func update(_ state: inout AuditCheckState, texts: [String: String], configurations: [String: String] = [:],
                              settings: AuditRuleSettings, root: URL? = nil) async -> Set<String> {
        let every = AuditRuleSettings(limits: settings.limits)
        if state.limits != settings.limits {
            state.fileProblems = [:]
            state.limits = settings.limits
        }
        if let root, state.sourceIndex == nil || state.texts != texts || state.configurations != configurations {
            state.sourceIndex = await Task.detached(priority: .utility) {
                try? SourceCodeIndex.snapshot(root: root, texts: texts, configurations: configurations, scope: "audit")
            }.value
        }
        var changed = Set(state.texts.keys).subtracting(texts.keys)
        for path in changed {
            state.measurements[path] = nil
            state.fileProblems[path] = nil
            state.facts[path] = nil
        }
        let stale = texts.keys.filter { state.texts[$0] != texts[$0] || state.measurements[$0] == nil }.sorted()
        let rescan = texts.keys.filter { state.fileProblems[$0] == nil }.sorted()
        let staleSet = Set(stale)
        let indexed = state.sourceIndex?.measurements ?? [:]
        let reusable = state.measurements.filter { !staleSet.contains($0.key) }.merging(indexed) { kept, _ in kept }
        let kept = state.facts.filter { !staleSet.contains($0.key) }
        let work = Array(staleSet.union(rescan)).sorted()
        changed.formUnion(stale)
        for done in await scan(work, texts: texts, kept: Kept(measurements: reusable, facts: kept), settings: every) {
            state.measurements[done.path] = done.measurement
            state.fileProblems[done.path] = done.problems
            state.facts[done.path] = done.facts
        }
        state.texts = texts
        let paths = Set(state.configurations.keys).union(configurations.keys)
        changed.formUnion(paths.filter { state.configurations[$0] != configurations[$0] })
        state.configurations = configurations
        return changed
    }

    /// What the files whose text did not change keep from the look before.
    private struct Kept: Sendable {
        let measurements: [String: AuditFileMeasurement]
        let facts: [String: AuditReadiness.FileFacts]
    }

    /// Scans `paths` in parallel chunks. A path with a measurement in `kept` is not measured again.
    private static func scan(_ paths: [String], texts: [String: String], kept: Kept, settings: AuditRuleSettings) async -> [Scanned] {
        let chunkSize = max(8, paths.count / max(1, ProcessInfo.processInfo.activeProcessorCount * 2) + 1)
        let chunks = stride(from: 0, to: paths.count, by: chunkSize).map { Array(paths[$0..<min($0 + chunkSize, paths.count)]) }
        return await withTaskGroup(of: [Scanned].self) { group in
            for chunk in chunks {
                group.addTask { chunk.compactMap { scan($0, text: texts[$0], kept: kept, settings: settings) } }
            }
            var all: [Scanned] = []
            for await part in group { all += part }
            return all
        }
    }

    /// One file; nil when there is no text for it or the task was cancelled.
    private static func scan(_ path: String, text: String?, kept: Kept, settings: AuditRuleSettings) -> Scanned? {
        guard !Task.isCancelled, let text else { return nil }
        guard let measurement = kept.measurements[path] ?? CodeAudit.measure(path: path, text: text) else {
            return Scanned(path: path, measurement: nil, problems: [], facts: nil)
        }
        let problems = AuditScan.file(AuditScan.FileInput(measurement: measurement, text: text), settings: settings)
        return Scanned(path: path, measurement: measurement, problems: problems,
                       facts: kept.facts[path] ?? AuditReadiness.facts(of: measurement, text: text))
    }

    /// Puts what `state` holds into `run` (the measured files, the layers, every problem, the AI readiness of the files)
    /// and leaves the facts a look at the files cannot give (the commit, the change history, the project's instructions
    /// for assistants) as they are.
    public static func apply(_ state: AuditCheckState, to run: inout AuditRun, rulesFile: Data?, settings: AuditRuleSettings,
                             code: AuditCodeMap? = nil) {
        let measured = state.measurements.values.sorted { $0.file.path < $1.file.path }
        run.files = measured.map(\.file)
        run.functions = measured.flatMap(\.functions)
        run.types = measured.flatMap(\.types)
        run.limits = settings.limits
        let source = state.sourceIndex ?? SourceCodeIndex.analyze(texts: state.texts, configurations: state.configurations)
        let input = state.texts.merging(state.configurations) { text, _ in text }
        let dependencies = AuditLayers.read(texts: input, links: source.links)
        run.checkLayers(rulesFile: rulesFile, dependencies: dependencies, code: code)
        let components = code?.components(paths: Set(state.texts.keys)) ?? AuditComponents.from(source.groups, paths: state.texts.keys)
        run.components = components
        run.architecture = AuditArchitecture.make(files: run.files, dependencies: dependencies, rules: run.layers?.rules,
                                                  components: AuditComponents.Index(components), draft: code == nil ? nil : run.proposal)
        let functionLength = (settings.limit(.longFunction) ?? AuditThresholds.functionLength).warning
        run.readiness = AuditReadiness.measure(
            AuditReadiness.Inputs(measurements: measured, facts: state.facts, dependencies: dependencies, functionLength: functionLength),
            project: run.readiness?.project)
        var every = settings
        every.off = []
        let ofFiles = state.fileProblems.keys.sorted().flatMap { state.fileProblems[$0] ?? [] }
        // What the external tools found in the last full check stays until they run again.
        run.problems = AuditScan.ordered(ofFiles + AuditScan.project(run: run, texts: state.texts, settings: every)
                                         + AuditTools.problems(from: run.tools ?? []))
    }
}
