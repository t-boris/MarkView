import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// End-to-End QA (feature end-to-end-qa, DEC-010): the bug reports a run asks for. A failed, blocked or interrupted check gets one bug
// each, whatever the cause, except that one Stop is one bug however many branches it interrupted; a finding of the step-by-step review
// gets one only when it is a defect, and a suggestion stays in the run report. This file is the pure mapping from a run to the reports
// (nothing is written here); QABugFiler.swift files them. Foundation only; checked on its own by tools/tests/qa-bugs-tests.sh.

/// A picture of the run to copy beside a bug report: a screen a finding is about.
struct QABugPicture: Equatable, Sendable {
    var label: String
    /// The file inside the run's folder.
    var file: URL
}

/// One bug report a run asks for, before it is written. `key` names what it reports (a check of a run, or a finding of a run), so that
/// filing the same candidate again is recognised and creates nothing.
struct QABugCandidate: Equatable, Identifiable, Sendable {
    enum Origin: Equatable, Sendable {
        /// A branch of the run that failed, was blocked or was interrupted.
        case check(branch: String, outcome: QAOutcome)
        /// The person stopped the run while these branches were in progress, in the order they were selected.
        case stop(branches: [String])
        /// A finding of the review that is a defect.
        case finding(id: String)
    }

    var key: String
    var origin: Origin
    var runID: String
    var title: String
    /// One of the project's bug severities (`FeatureVocabulary.severities`).
    var severity: String
    /// The Markdown after the front matter. Pictures are not in it: the filer appends them once they are copied.
    var body: String
    var pictures: [QABugPicture]

    var id: String { key }

    /// The outcome of the check; nil for a finding.
    var outcome: QAOutcome? {
        switch origin {
        case .check(_, let outcome): return outcome
        case .stop: return .interrupted
        case .finding: return nil
        }
    }

    var branch: String? {
        if case .check(let branch, _) = origin { return branch }
        return nil
    }

    var findingID: String? {
        if case .finding(let id) = origin { return id }
        return nil
    }
}

/// The recording of one branch: where it is (relative to the project) and when it began, in seconds from the start of the run.
struct QABugVideo: Equatable {
    var path: String
    var startsAt: Double = 0
}

/// What a run left on disk that its reports refer to.
struct QABugMedia {
    /// The recordings on this Mac by branch id (`.dde/` is not committed, so a report names the file and does not link it).
    var videos: [String: QABugVideo] = [:]
    /// Where the findings' frames are.
    var runFolder: URL?
}

enum QABugDrafts {
    /// Title of the bug made for a defect finding (the bug of a check opens with `QAOutcome.bugTitlePrefix`).
    static let defectTitlePrefix = "QA defect"
    /// The pictures one bug carries at most.
    static let maxPictures = 6
    /// The findings one check bug lists at most.
    static let maxListedFindings = 20

    static let highSeverity = "high"
    static let mediumSeverity = "medium"
    static let lowSeverity = "low"

    // MARK: Mapping

    /// The bug reports of a run, in the order they are told: the checks in the order they were selected, then the defect findings in
    /// the order they were noticed. Passed, uncovered and not yet checked branches and suggestions give none. The branches one Stop
    /// interrupted share one report, told where the first of them is.
    static func drafts(run: QARunRecord, scenario: QAScenario, findings: [QAFinding], media: QABugMedia, now: Date) -> [QABugCandidate] {
        let context = QABugReportWriter(run: run, scenario: scenario, findings: findings, media: media, now: now)
        var candidates: [QABugCandidate] = []
        var seen = Set<String>()
        let checked = run.selected.compactMap { branch in run.results.first { $0.branch == branch } }
        let stopped = checked.filter { $0.verdict.outcome == .interrupted && $0.verdict.interruption == .stoppedByUser }
        for result in checked {
            guard result.verdict.outcome.createsBug, let prefix = result.verdict.outcome.bugTitlePrefix else { continue }
            let candidate: QABugCandidate
            if stopped.count > 1, stopped.contains(where: { $0.branch == result.branch }) {
                guard result.branch == stopped.first?.branch else { continue }
                candidate = context.stop(stopped, prefix: prefix)
            } else {
                candidate = context.check(result, prefix: prefix)
            }
            if seen.insert(candidate.key).inserted { candidates.append(candidate) }
        }
        for finding in findings where finding.isDefect {
            let candidate = context.defect(finding)
            if seen.insert(candidate.key).inserted { candidates.append(candidate) }
        }
        return candidates
    }

    /// The key of the bug of a branch's check in a run. A branch id has only letters, digits, - and _ between its > signs, so the key
    /// of a check cannot equal the key of a finding.
    static func key(run: String, branch: String) -> String { "\(run):\(component(branch))" }

    static func key(run: String, finding: String) -> String { "\(run):finding:\(component(finding))" }

    /// The key of the bug of one Stop: its two colons keep it apart from the key of a branch's check.
    static func key(run: String, stopped branches: [String]) -> String { "\(run):stopped:\(component(branches.joined(separator: ",")))" }

    /// Severity of the bug of a check: a check that did not hold is the product's fault, a blocked or interrupted one is not (yet).
    static func severity(of outcome: QAOutcome) -> String {
        switch outcome {
        case .failed: return highSeverity
        case .blocked: return mediumSeverity
        case .interrupted: return lowSeverity
        case .passed, .uncovered: return mediumSeverity
        }
    }

    /// The picture file of a finding's frame, which is named relative to the run's folder. Nil without a folder or a frame, and for a
    /// frame that is an absolute path or leaves the folder.
    static func frameURL(_ frame: String?, in folder: URL?) -> URL? {
        guard let folder, let frame, !frame.isEmpty, !frame.hasPrefix("/"), !frame.hasPrefix("~"), !frame.contains("\0") else { return nil }
        let parts = frame.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.contains(".."), !parts.contains("") else { return nil }
        let url = folder.appendingPathComponent(frame).standardizedFileURL
        return ProjectPaths.containsStrictly(url, root: folder) ? url : nil
    }

    // MARK: Text

    /// `text` on one line: every run of white space or control characters is one space; cut with an ellipsis at `limit` characters.
    static func line(_ text: String, _ limit: Int) -> String {
        let blank = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        let flat = String(String.UnicodeScalarView(text.unicodeScalars.map { blank.contains($0) ? " " : $0 }))
        let joined = flat.split(separator: " ").joined(separator: " ")
        guard joined.count > limit else { return joined }
        return String(joined.prefix(max(limit - 1, 0))).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// `line`, cut at a word when there is one near the end.
    static func short(_ text: String, _ limit: Int) -> String {
        let joined = line(text, Int.max)
        guard joined.count > limit else { return joined }
        var head = Substring(joined.prefix(max(limit - 1, 0)))
        if let space = head.lastIndex(of: " "), head.distance(from: head.startIndex, to: space) > limit / 2 { head = head[..<space] }
        return String(head).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",;:-–—"))) + "…"
    }

    /// `text` as a code span that its own back ticks cannot end.
    static func code(_ text: String) -> String {
        var longest = 0, run = 0
        for character in text {
            run = character == "`" ? run + 1 : 0
            longest = max(longest, run)
        }
        let fence = String(repeating: "`", count: longest + 1)
        return longest == 0 ? "`\(text)`" : "\(fence) \(text) \(fence)"
    }

    static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// An id as part of a key: white space and control characters (which a front matter line cannot hold) become underscores.
    private static func component(_ text: String) -> String {
        let blank = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        return String(String.UnicodeScalarView(text.unicodeScalars.map { blank.contains($0) ? "_" : $0 }))
    }

    private static let blockReasonWords: [QABlockReason: String] = [
        .baselineNotEstablished: "the baseline could not be established",
        .launchFailed: "the application could not be launched",
        .secondInstanceRefused: "a second instance of the application was refused",
        .loginFailed: "a login failed",
        .permissionMissing: "a permission is missing",
        .approvalMissing: "an approval is missing",
        .elementNotFound: "an element was not found",
        .stepBudgetExhausted: "the step budget ran out",
        .stepStuck: "the step went in circles",
        .other: "another cause",
    ]

    static func words(_ reason: QABlockReason) -> String { blockReasonWords[reason] ?? "another cause" }

    static func words(_ interruption: QAInterruption) -> String {
        switch interruption {
        case .stoppedByUser: return "stopped by the user"
        case .applicationCrashed: return "the application crashed"
        case .permissionRevoked: return "a permission was revoked"
        case .other: return "another cause"
        }
    }

    static func verb(_ outcome: QAOutcome) -> String {
        switch outcome {
        case .failed: return "failed"
        case .blocked: return "was blocked"
        case .interrupted: return "was interrupted"
        case .passed: return "passed"
        case .uncovered: return "was not covered"
        }
    }

    static func kindWord(_ kind: QANodeKind) -> String {
        switch kind {
        case .action: return "Action"
        case .check: return "Check"
        case .alternative: return "Alternative"
        case .failure: return "Failure"
        }
    }
}
