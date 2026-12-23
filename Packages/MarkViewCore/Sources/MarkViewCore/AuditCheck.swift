import Foundation

// MARK: - A check that remembers (REQ-012)

/// What a check keeps between two looks at a project, so that the next one measures only the files that changed.
public struct AuditCheckState: Sendable {
    public internal(set) var texts: [String: String] = [:]
    public internal(set) var measurements: [String: AuditFileMeasurement] = [:]
    var fileProblems: [String: [AuditProblem]] = [:]
    /// The limits the kept problems were found with.
    var limits: [String: [Int]] = [:]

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
    }

    /// Brings `state` up to `texts`: files that are new or changed are measured and scanned, files that are gone are
    /// dropped. Returns the paths that differ from before. Rules that are off are still found; `AuditRuleSettings.shows`
    /// decides what is shown.
    @discardableResult
    public static func update(_ state: inout AuditCheckState, texts: [String: String], settings: AuditRuleSettings) async -> Set<String> {
        let every = AuditRuleSettings(limits: settings.limits)
        if state.limits != settings.limits {
            state.fileProblems = [:]
            state.limits = settings.limits
        }
        var changed = Set(state.texts.keys).subtracting(texts.keys)
        for path in changed {
            state.measurements[path] = nil
            state.fileProblems[path] = nil
        }
        let stale = texts.keys.filter { state.texts[$0] != texts[$0] || state.measurements[$0] == nil }.sorted()
        let rescan = texts.keys.filter { state.fileProblems[$0] == nil }.sorted()
        let staleSet = Set(stale)
        let reusable = state.measurements.filter { !staleSet.contains($0.key) }
        let work = Array(staleSet.union(rescan)).sorted()
        changed.formUnion(stale)
        for done in await scan(work, texts: texts, reusable: reusable, settings: every) {
            state.measurements[done.path] = done.measurement
            state.fileProblems[done.path] = done.problems
        }
        state.texts = texts
        return changed
    }

    /// Scans `paths` in parallel chunks. A path with a measurement in `reusable` is not measured again.
    private static func scan(_ paths: [String], texts: [String: String], reusable: [String: AuditFileMeasurement],
                             settings: AuditRuleSettings) async -> [Scanned] {
        let chunkSize = max(8, paths.count / max(1, ProcessInfo.processInfo.activeProcessorCount * 2) + 1)
        let chunks = stride(from: 0, to: paths.count, by: chunkSize).map { Array(paths[$0..<min($0 + chunkSize, paths.count)]) }
        return await withTaskGroup(of: [Scanned].self) { group in
            for chunk in chunks {
                group.addTask { scan(chunk: chunk, texts: texts, reusable: reusable, settings: settings) }
            }
            var all: [Scanned] = []
            for await part in group { all += part }
            return all
        }
    }

    private static func scan(chunk: [String], texts: [String: String], reusable: [String: AuditFileMeasurement],
                             settings: AuditRuleSettings) -> [Scanned] {
        chunk.compactMap { scan($0, text: texts[$0], reusable: reusable[$0], settings: settings) }
    }

    /// One file; nil when there is no text for it or the task was cancelled.
    private static func scan(_ path: String, text: String?, reusable: AuditFileMeasurement?, settings: AuditRuleSettings) -> Scanned? {
        guard !Task.isCancelled, let text else { return nil }
        guard let measurement = reusable ?? CodeAudit.measure(path: path, text: text) else {
            return Scanned(path: path, measurement: nil, problems: [])
        }
        let problems = AuditScan.file(AuditScan.FileInput(measurement: measurement, text: text), settings: settings)
        return Scanned(path: path, measurement: measurement, problems: problems)
    }

    /// Puts what `state` holds into `run` (the measured files, the layers, every problem) and leaves the facts a look at
    /// the files cannot give (the commit, the change history) as they are.
    public static func apply(_ state: AuditCheckState, to run: inout AuditRun, rulesFile: Data?, settings: AuditRuleSettings) {
        let measured = state.measurements.values.sorted { $0.file.path < $1.file.path }
        run.files = measured.map(\.file)
        run.functions = measured.flatMap(\.functions)
        run.types = measured.flatMap(\.types)
        run.limits = settings.limits
        let dependencies = AuditLayers.read(texts: state.texts, types: run.types)
        run.checkLayers(rulesFile: rulesFile, dependencies: dependencies)
        if let components = run.components {
            var rules: AuditRules?
            if let rulesFile, case .success(let parsed) = AuditRules.parse(rulesFile) { rules = parsed }
            run.architecture = AuditArchitecture.make(files: run.files, dependencies: dependencies, rules: rules,
                                                      components: AuditComponents.Index(components))
        }
        var every = settings
        every.off = []
        let ofFiles = state.fileProblems.keys.sorted().flatMap { state.fileProblems[$0] ?? [] }
        run.problems = AuditScan.ordered(ofFiles + AuditScan.project(run: run, texts: state.texts, settings: every))
    }
}
