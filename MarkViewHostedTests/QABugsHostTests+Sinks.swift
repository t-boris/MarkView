import Foundation
import MarkViewCore
@testable import MarkView

struct QABugSinkFailure: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

actor QABugFakeSink: QABugSink {
    private var folder: URL?
    private var failKeys: Set<String> = []
    private var failLookup = false
    private var delay: UInt64 = 0
    private var lookupDelay: UInt64 = 0
    private(set) var preexisting: [String: String] = [:]
    private(set) var created: [QABugReport] = []
    private var ids: [String: String] = [:]

    init(folder: URL? = nil) { self.folder = folder }

    func setFailing(_ keys: Set<String>) { failKeys = keys }
    func setLookupFails(_ value: Bool) { failLookup = value }
    func setDelay(create: UInt64 = 0, lookup: UInt64 = 0) { delay = create; lookupDelay = lookup }
    func setPreexisting(_ value: [String: String]) { preexisting = value }

    func bugFolder() async -> URL? { folder }

    func filedBugs(forKeys keys: [String]) async throws -> [String: String] {
        if lookupDelay > 0 { try? await Task.sleep(nanoseconds: lookupDelay) }
        if failLookup { throw QABugSinkFailure(message: "the folder is locked") }
        var found: [String: String] = [:]
        for key in keys { if let id = preexisting[key] ?? ids[key] { found[key] = id } }
        return found
    }

    func allFiledKeys() async throws -> [String] {
        if failLookup { throw QABugSinkFailure(message: "the folder is locked") }
        return (Array(preexisting.keys) + Array(ids.keys)).sorted()
    }

    private(set) var triaged: [(key: String, change: QABugTriageChange)] = []

    func applyTriage(key: String, _ change: QABugTriageChange) async throws -> QABugTriageOutcome {
        triaged.append((key, change))
        guard let id = preexisting[key] ?? ids[key] else { return .noReport }
        return .updated(id: id)
    }

    func createBug(_ report: QABugReport) async throws -> String {
        if delay > 0 { try await Task.sleep(nanoseconds: delay) }
        if failKeys.contains(report.key) { throw QABugSinkFailure(message: "disk full") }
        let id = String(format: "BUG-%03d", created.count + preexisting.count + 1)
        created.append(report)
        ids[report.key] = id
        return id
    }
}

/// Files into a real folder the way FeatureStore.createBug does: BugReportWriter writes a numbered file.
actor QABugDiskSink: QABugSink {
    let folder: URL
    init(folder: URL) { self.folder = folder }

    func bugFolder() async -> URL? { folder }

    func filedBugs(forKeys keys: [String]) async throws -> [String: String] { try QABugIndex.filedBugs(in: folder, keys: Set(keys)) }

    func allFiledKeys() async throws -> [String] { try QABugIndex.allKeys(in: folder) }

    func applyTriage(key: String, _ change: QABugTriageChange) async throws -> QABugTriageOutcome {
        guard let file = try QABugIndex.file(forKey: key, in: folder) else { return .noReport }
        var (front, body) = FrontMatter.split(try String(contentsOf: file, encoding: .utf8))
        QABugTriage.apply(change, front: &front, body: &body)
        try front.join(body: body).write(to: file, atomically: true, encoding: .utf8)
        return .updated(id: front.string("id"))
    }

    func createBug(_ report: QABugReport) async throws -> String {
        let count = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("BUG-") }.count
        let id = String(format: "BUG-%03d", count + 1)
        var draft = BugReportDraft(title: report.title, body: report.body, status: "open", severity: report.severity, reporter: "Tester", provenance: report.provenance)
        draft.fields = report.fields.map { (key: $0.key, value: $0.value) }
        let slug = String(report.title.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }).split(separator: "-").prefix(8).joined(separator: "-")
        try BugReportWriter.write(draft, id: id, slug: slug, created: "2026-11-09", in: folder)
        return id
    }
}
