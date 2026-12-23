import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Writes a finding of the Audit into the project as a bug or a feature, through the project's own store, and finds the
/// record a finding already has, so that recording it twice opens the first one (Project Audit, REQ-006).
@MainActor
struct AuditRecorder {
    let features: FeatureStore
    let project: any ProjectProviding

    /// The front-matter field of a bug or feature recorded from a finding: recording it again finds the record.
    nonisolated static let field = "audit_key"

    /// The record a finding already has, and the decision that names it: the one its decision names, a bug or a feature
    /// that carries its key.
    func existing(of finding: AuditFinding, known: [String: URL], root: URL) -> (url: URL, decision: AuditDecision)? {
        if case .recorded(_, _, let path) = finding.decision {
            let url = root.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: url.path) { return (url, finding.decision) }
        }
        if let url = known[finding.key] {
            return (url, .recorded(kind: .bug, id: features.bug(at: url)?.key ?? url.deletingPathExtension().lastPathComponent,
                                   path: project.relativePath(of: url)))
        }
        if let feature = features.features.first(where: { $0.front.string(Self.field) == finding.key }) {
            return (feature.overviewURL, .recorded(kind: .feature, id: feature.slug, path: project.relativePath(of: feature.overviewURL)))
        }
        return nil
    }

    /// Creates the bug or the feature; returns the decision that names it.
    func create(_ finding: AuditFinding, as kind: AuditRecordKind) throws -> AuditDecision {
        switch kind {
        case .bug:
            guard let status = features.bugStatus(role: .notStarted) else {
                throw BugReportWriter.Failure(message: "this project's bug workflow has no status with the role \"Not started\".")
            }
            var draft = BugReportDraft(title: finding.title, body: "## Finding\n\n\(finding.reportText)\n", status: status,
                                       severity: finding.severity.rawValue, reporter: features.defaultOwner,
                                       provenance: "Project Audit, \(finding.label)")
            draft.fields = [(key: Self.field, value: finding.key)]
            let bug = try features.createBug(draft)
            return .recorded(kind: .bug, id: bug.id, path: project.relativePath(of: bug.url))
        case .feature:
            guard let slug = features.createFeature(title: finding.title, idea: finding.reportText), let feature = features.feature(slug) else {
                throw BugReportWriter.Failure(message: features.lastError ?? "the feature could not be created.")
            }
            features.updateFeature(slug) { front, _ in front.set(Self.field, finding.key) }
            return .recorded(kind: .feature, id: slug, path: project.relativePath(of: feature.overviewURL))
        }
    }

    /// The bug reports that carry one of the keys, read off the main actor: the head of each report is enough.
    nonisolated static func recordedBugs(in folder: URL?, keys: Set<String>) async -> [String: URL] {
        guard let folder, let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [:] }
        var found: [String: URL] = [:]
        for name in names.sorted() where name.hasSuffix(".md") {
            let url = folder.appendingPathComponent(name)
            guard let handle = try? FileHandle(forReadingFrom: url) else { continue }
            let head = String(decoding: (try? handle.read(upToCount: 16_384)) ?? Data(), as: UTF8.self)
            do {
                try handle.close()
            } catch {
                // The head is read already; the report is still looked at.
                AppLog.store.notice("A bug report could not be closed after reading: \(error.localizedDescription)")
            }
            guard head.contains(field) else { continue }
            let key = FrontMatter.split(head).0.string(field)
            if keys.contains(key), found[key] == nil { found[key] = url }
        }
        return found
    }
}
