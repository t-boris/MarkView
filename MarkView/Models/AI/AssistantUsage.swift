import Combine
import Foundation
import os
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The app's account of what assistants used: one ledger for every project, in Application Support (`UsageLedger`).
enum AssistantUsage {
    static let ledger = UsageLedger(url: file)

    #if MARKVIEW_HOSTED_TEST_HOST
    /// The test host keeps its own ledger for the time of the process, away from the person's.
    static let file: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("markview-host-usage-\(UUID().uuidString).sqlite")
        atexit { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: AssistantUsage.file.path + suffix) } }
        return url
    }()
    #else
    static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MarkView", isDirectory: true).appendingPathComponent("ai-usage.sqlite")
    #endif

    #if MARKVIEW_HOSTED_TEST_HOST
    /// The test host reads no log of the person's: in a host that was given a home of its own the assistants keep theirs
    /// there, in any other in a folder that stays empty.
    static let logsHome = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.temporaryDirectory.appendingPathComponent("markview-host-logs-\(UUID().uuidString)", isDirectory: true)
    #else
    /// Where the assistants keep their data directories, and their session logs in them.
    static let logsHome = FileManager.default.homeDirectoryForCurrentUser
    #endif

    /// The project a call is filed under: its folder, as the ledger and the readers of the assistants' logs spell it.
    static func project(_ folder: URL?) -> String {
        folder?.standardizedFileURL.path ?? ""
    }
}

/// Says when a figure made from the usage ledger is out of date: `version` goes up after a write that changed one, at most
/// every `pace` seconds, so a view that shows a sum of the ledger reads it again (`.task(id:)`).
@MainActor
final class UsageLedgerChanges: ObservableObject {
    static let shared = UsageLedgerChanges(of: AssistantUsage.ledger)
    static let pace: TimeInterval = 2

    @Published private(set) var version = 0

    init(of ledger: UsageLedger) {
        NotificationCenter.default.publisher(for: UsageLedger.didChange, object: ledger)
            .throttle(for: .seconds(Self.pace), scheduler: DispatchQueue.main, latest: true)
            .scan(0) { count, _ in count + 1 }
            .assign(to: &$version)
    }
}

extension UsageWork {
    /// The symbol a type of work is shown with.
    var icon: String {
        switch self {
        case .planning: return "list.bullet.clipboard"
        case .design: return "pencil.and.ruler"
        case .coding: return "chevron.left.forwardslash.chevron.right"
        case .testing: return "checkmark.shield"
        case .review: return "eye"
        case .fixing: return "wrench.and.screwdriver"
        case .delivery: return "shippingbox"
        case .analysis: return "doc.text.magnifyingglass"
        case .research: return "globe"
        case .documents: return "doc.text"
        case .conversation: return "bubble.left.and.bubble.right"
        case .notStated: return "questionmark.circle"
        }
    }
}

/// One one-shot call from its start to its end. What its run reports is kept here while it runs, so a call that fails, runs
/// out of time or is stopped is written with what it had used, like one that ends well.
// unchecked Sendable: `lock` guards what the run reported; everything else is `let`.
final class AssistantCallRecord: @unchecked Sendable {
    /// The key of the call's entry in the ledger.
    let key = UUID().uuidString
    /// Stands still while the call waits for the person; that time is not the assistant's work.
    let clock = AssistantCallClock()
    private let started = Date()
    private let request: CLICompletion.Request
    private let tool: CLITool
    /// The model MarkView asked for; nil for the assistant's own default.
    private let model: String?
    private let lock = NSLock()
    private var usage = CompletionUsage()

    init(_ request: CLICompletion.Request, tool: CLITool, model: String?) {
        self.request = request
        self.tool = tool
        self.model = model
    }

    /// What the run has used, as far as its assistant said by now.
    func reported(_ usage: CompletionUsage) {
        lock.withLock { self.usage = usage }
    }

    /// The run keeps session `id` of its assistant on disk while it runs. What the subagents it starts use is in that
    /// session's logs and in no report of the run: the reader of the logs files those calls as parts of this call.
    func keeps(session id: String, in ledger: UsageLedger = AssistantUsage.ledger) {
        let call = UsageSessionCall(key: key, operation: request.operation?.rawValue ?? "", detail: request.detail)
        do {
            try ledger.attribute(UsageAttribution(
                assistant: tool.rawValue, session: id, since: started, project: AssistantUsage.project(request.project ?? request.readableFolder),
                source: .call, task: request.task, work: request.operation?.work ?? .notStated, call: call))
        } catch {
            AppLog.app.error("[AssistantUsage] a kept session was not noted: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Writes the call to `ledger`: the run ended with `outcome`.
    func ended(_ outcome: UsageOutcome, at moment: Date = Date(), in ledger: UsageLedger = AssistantUsage.ledger) {
        ledger.add(entries(outcome, at: moment))
    }

    /// The call's own entry, and one for each further model its run used (a subagent or a helper on another model).
    func entries(_ outcome: UsageOutcome, at moment: Date) -> [UsageEntry] {
        let usage = lock.withLock { self.usage }
        let waited = clock.waited(until: moment)
        // The model the assistant reports, else the one asked for, else "": its own default, which it did not name.
        var own = usage.model ?? model ?? ""
        var tokens = usage.tokens
        // The run's own tokens are under the model it reports. An assistant that spells that model another way in its
        // account, and used one model only, means that one.
        if tokens[own] == nil, tokens[""] == nil, tokens.count == 1, let only = tokens.keys.first { own = only }
        let ownTokens = tokens.removeValue(forKey: own) ?? tokens.removeValue(forKey: "") ?? UsageTokens()
        let entry = UsageEntry(
            key: key, started: started, seconds: max(0, moment.timeIntervalSince(started) - waited), waited: waited,
            project: AssistantUsage.project(request.project ?? request.readableFolder), operation: request.operation?.rawValue ?? "",
            detail: request.detail, work: request.operation?.work ?? .notStated, task: request.task, assistant: tool.rawValue, model: own,
            effort: request.effort ?? "", tokens: ownTokens, requests: usage.requests, outcome: outcome, source: .call)
        return [entry] + tokens.sorted { $0.key < $1.key }.map { further in
            var part = entry
            part.key = key + "#" + further.key
            part.run = key
            part.model = further.key
            part.tokens = further.value
            (part.seconds, part.waited, part.requests) = (0, 0, 0)
            return part
        }
    }
}

/// The calls recorded before the ledger (`ai-calls.jsonl`, since September 2026), read into it once so the history stays.
enum EarlierCallLog {
    static let name = "ai-calls.jsonl"

    static var file: URL {
        AssistantUsage.file.deletingLastPathComponent().appendingPathComponent(name)
    }

    /// One line of the earlier log.
    private struct Call: Decodable {
        let timestamp: Date
        let project: String
        let label: String
        let tool: String
        let model: String
        let effort: String
        let seconds: Double
        let inputTokens: Int
        let outputTokens: Int
        let outcome: String
    }

    /// Reads `file` into `ledger` unless that was done; off the main thread. A log that is not there is nothing to read, and
    /// is asked for again at the next start.
    static func bringIn(from file: URL = EarlierCallLog.file, into ledger: UsageLedger = AssistantUsage.ledger) {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            let added = try ledger.addOnce(named: name) { try entries(of: file) }
            if added { AppLog.app.notice("[AssistantUsage] the earlier call log is in the ledger") }
        } catch {
            AppLog.app.error("[AssistantUsage] the earlier call log was not read: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The calls of the log as entries, in its order. A damaged line is no call: it is left out, and how many were is logged.
    static func entries(of file: URL) throws -> [UsageEntry] {
        let text = try String(contentsOf: file, encoding: .utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let calls = JSONLinesFile.decode(Call.self, from: text, using: decoder, owner: "The earlier call log").records
        return calls.enumerated().map { index, call in
            let named = operation(of: call.label)
            return UsageEntry(
                key: "earlier:\(index)", started: call.timestamp, seconds: call.seconds, project: call.project, operation: named.id,
                detail: named.detail, work: named.work, assistant: call.tool, model: call.model, effort: call.effort,
                tokens: UsageTokens(input: call.inputTokens, output: call.outputTokens), requests: 1,
                outcome: UsageOutcome(rawValue: call.outcome) ?? .failed, source: .call)
        }
    }

    /// The names the earlier log used, with the type of work of each: the ids of today's operations, and the names that have
    /// none today. Used by this reading only; a call of today carries its operation.
    private static let works: [String: UsageWork] = {
        var works = Dictionary(uniqueKeysWithValues: AssistantOperation.allCases.map { ($0.rawValue, $0.work) })
        // X-Ray's calls that had no name of their own.
        works["xray"] = .analysis
        return works
    }()

    /// The operation an earlier name stands for: the longest beginning of the name, cut at a ":", that the table knows; what
    /// follows it is what the call was about. A name the table does not know is kept as it was, its type of work not stated.
    static func operation(of label: String) -> (id: String, detail: String, work: UsageWork) {
        let parts = label.split(separator: ":", omittingEmptySubsequences: false)
        for count in stride(from: parts.count, to: 0, by: -1) {
            let id = parts.prefix(count).joined(separator: ":")
            if let work = works[id] { return (id, parts.dropFirst(count).joined(separator: ":"), work) }
        }
        return (label, "", .notStated)
    }
}
