import Foundation

// AI readiness in the audit of a change (REQ-002): the changed files with their numbers before and after the change.

/// One changed production file with its readiness on both sides (nil where it does not exist).
public struct AuditChangedReadiness: Codable, Equatable, Sendable, Identifiable {
    public let path: String
    public let before: AuditFileReadiness?
    public let after: AuditFileReadiness?

    public var id: String { path }

    /// "introduced": the change took the file past a token limit it was under; "was there": over it before and after.
    public var origin: AuditChangeOrigin {
        .of(before: [before?.level(of: .tokens) ?? .ok], after: after.map { [$0.level(of: .tokens)] })
    }
}

extension AuditChange {
    /// The project as the folder holds it, measured: what each side of a change is laid over.
    public struct Project: Sendable {
        public var texts: [String: String]
        public var measurements: [AuditFileMeasurement]
        public var facts: [String: AuditReadiness.FileFacts]

        /// Reads the facts of the measured files from their texts.
        public init(texts: [String: String], measurements: [AuditFileMeasurement]) async {
            self.texts = texts
            self.measurements = measurements
            facts = await AuditReadiness.facts(of: measurements, texts: texts)
        }
    }

    /// The readiness of the changed production files on both sides, what the change introduced first, and the readiness
    /// of the files as they are after the change. The files the change does not touch are the ones of `project`.
    public static func readiness(project: Project, inputs: [Input], functionLength: Int) -> (files: [AuditChangedReadiness], after: AuditReadiness) {
        let changed = Set(inputs.map(\.file.path))
        func measure(_ side: KeyPath<Input, String?>) -> AuditReadiness {
            var texts = project.texts.filter { !changed.contains($0.key) }
            var measurements = project.measurements.filter { !changed.contains($0.file.path) }
            var facts = project.facts.filter { !changed.contains($0.key) }
            for input in inputs {
                guard let text = input[keyPath: side], let measured = CodeAudit.measure(path: input.file.path, text: text) else { continue }
                texts[input.file.path] = text
                measurements.append(measured)
                facts[input.file.path] = AuditReadiness.facts(of: measured, text: text)
            }
            let dependencies = AuditLayers.read(texts: texts, types: measurements.flatMap(\.types), only: changed)
            return AuditReadiness.measure(AuditReadiness.Inputs(measurements: measurements, facts: facts, dependencies: dependencies,
                                                                functionLength: functionLength, only: changed))
        }
        let after = measure(\.after)
        let before = Dictionary(measure(\.before).files.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let now = Dictionary(after.files.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let files = Set(before.keys).union(now.keys).map { AuditChangedReadiness(path: $0, before: before[$0], after: now[$0]) }
            .sorted { ($0.origin, $1.after?.tokens ?? 0, $0.path) < ($1.origin, $0.after?.tokens ?? 0, $1.path) }
        return (files, after)
    }
}
