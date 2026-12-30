import Foundation

// Delivery evidence of an issue (issue-lifecycle-management, plan I-4, DEC-007, DEC-012): which merged work, passed checks and
// published release show that the implementation of a feature or a bug is complete. This file holds the facts as the collector
// reads them and the rules that turn them into one verdict. Missing, unavailable, stale or ambiguously associated evidence is
// never a pass (REQ-005 criterion 1). Foundation only: tools/tests/issue-lifecycle-tests.sh compiles it on its own; the
// collector that reads git and GitHub is IssueEvidenceCollector.swift.

enum EvidenceSourceState: Equatable, Sendable {
    case available
    case unavailable(String)
}

/// A place the evidence is read from ("git", "GitHub pull requests", "GitHub checks", "GitHub releases").
struct EvidenceSource: Equatable, Sendable {
    var name: String
    var state: EvidenceSourceState

    static func available(_ name: String) -> EvidenceSource { EvidenceSource(name: name, state: .available) }
    static func unavailable(_ name: String, _ reason: String) -> EvidenceSource { EvidenceSource(name: name, state: .unavailable(reason)) }
}

/// A pull request or a commit made straight on the default branch.
enum WorkRef: Hashable, Codable, Sendable {
    case pullRequest(Int)
    case commit(String)

    var label: String {
        switch self {
        case .pullRequest(let number): return "PR #\(number)"
        case .commit(let sha): return "commit \(sha.prefix(7))"
        }
    }
}

/// What the workflow runs of a head commit say. The sha is the commit the answer is about.
enum CheckState: Equatable, Sendable {
    case passed(sha: String)
    case failed(sha: String)
    case pending(sha: String)
    /// The commit has no workflow run at all.
    case noRuns(sha: String)
    case unknown(String)
}

enum WorkAssociation: Equatable, Sendable {
    /// The work names the issue itself (its folder, its key, or an issue number only it links).
    case explicit
    /// The only link is something that more than one issue claims (a shared GitHub issue number).
    case ambiguous(String)
}

struct WorkUnit: Equatable, Sendable {
    var ref: WorkRef
    /// The commit the checks are judged on: the head of a pull request, the commit itself otherwise.
    var headSHA: String
    /// When it entered the default branch; nil while it has not.
    var mergedAt: Date?
    /// A pull request closed without merging counts for nothing.
    var closedUnmerged: Bool = false
    /// nil: the list of changed files could not be read.
    var changedPaths: [String]?
    var checks: CheckState
    var association: WorkAssociation = .explicit
    /// The commit on the default branch containing this work; it may differ from the PR head after a squash merge.
    var landedSHA: String?
    /// False when GitHub could not confirm that a pull request was merged.
    var pullRequestVerified: Bool?
    /// Why it is not known whether a pull request brought this commit (GitHub is off, or did not answer); nil when it is known.
    var pullRequestUnknown: String?

    /// A change of documentation only needs neither a release nor counts as implementation work (DEC-012).
    var isDocumentationOnly: Bool {
        guard let paths = changedPaths, !paths.isEmpty else { return false }
        return paths.allSatisfy(DocumentationPaths.isDocumentation)
    }
}

enum DocumentationPaths {
    /// docs/, tasks/ and Markdown files anywhere (README.md, CLAUDE.md …).
    static func isDocumentation(_ path: String) -> Bool {
        let value = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
        return value.hasPrefix("docs/") || value.hasPrefix("tasks/") || value.lowercased().hasSuffix(".md")
    }
}

/// The project checklist is authoritative unless an explicit operator rule in the project guide overrides it.
struct ProjectDeliveryPolicy {
    var pullRequestRequired: Bool
    var checksRequired: Bool

    // The operator rules a project guide may declare. Only these are recognised, not a casual mention of direct commits or disabled CI.
    private static let guideRequiresPullRequest = #"(?im)^[-*]?[ \t]*Never commit to main directly[^\n]*"#
    private static let guideOpensPullRequest = #"(?i)open a pull request"#
    private static let guideExplicitPullRequest = #"(?i)\bevery feature and bug fix goes through a pull request\b"#
    private static let guideDirectCommits = #"(?ims)^##[ \t]+Commits? go straight to main[^\n]*\n(?:(?!^##[ \t]).)*commit directly to `?main`?"#
    private static let guideCIOff = #"(?ims)^##[ \t]+CI is switched off[^\n]*\n(?:(?!^##[ \t]).)*do not wait for CI"#

    private static func matches(_ guide: String, _ pattern: String) -> Bool { guide.range(of: pattern, options: .regularExpression) != nil }

    static func read(definition: Data?, guide: String?) -> ProjectDeliveryPolicy {
        let object = definition.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let items = object?["items"] as? [[String: Any]] ?? []
        func mode(_ id: String) -> String? { items.first { $0["id"] as? String == id }?["mode"] as? String }
        var pr = mode("pr") != "skip"
        var ci = mode("ci") != "skip"
        // A project may explicitly override its checklist in its guide.
        if let guide {
            let mandatory = (matches(guide, guideRequiresPullRequest) && matches(guide, guideOpensPullRequest)) || matches(guide, guideExplicitPullRequest)
            if mandatory { pr = true }
            else if matches(guide, guideDirectCommits) { pr = false }
            if matches(guide, guideCIOff) { ci = false }
        }
        return ProjectDeliveryPolicy(pullRequestRequired: pr, checksRequired: ci)
    }

    /// Whether the project itself said anything about delivery: it saved a Definition of Done (`read` then follows that checklist),
    /// or its guide carries one of the operator rules above. A project that did neither has only the defaults of `read`, which ask for
    /// a pull request and checks and so cannot work where GitHub is not connected (feature workflow-templates, DEC-004).
    static func isDeclared(definition: Data?, guide: String?) -> Bool {
        if definition != nil { return true }
        guard let guide else { return false }
        return matches(guide, guideRequiresPullRequest) && matches(guide, guideOpensPullRequest)
            || matches(guide, guideExplicitPullRequest) || matches(guide, guideDirectCommits) || matches(guide, guideCIOff)
    }
}

/// Whether the release a unit needs has been published.
enum ReleaseState: Equatable, Sendable {
    case delivered(tag: String)
    /// Checked: no published release contains the unit yet.
    case pending
    case unknown(String)
}

struct DeliveryInput: Sendable {
    var sources: [EvidenceSource]
    var work: [WorkUnit]
    /// The project's definition of done requires the deploy item (DEC-012).
    var releaseRequired: Bool
    var releases: [WorkRef: ReleaseState] = [:]
    /// When the issue was last reopened: implementation work for a reopened issue is work merged
    /// after that time, so that a reopened issue does not complete again on the work that was already there.
    var since: Date?
    /// Project policy can require a pull request or allow direct commits, and can disable CI.
    var pullRequestRequired: Bool = false
    var checksRequired: Bool = true
    /// The delivery event the rule variant asks a person to confirm (DEC-018, DEC-027), and the person's confirmation of it in the
    /// current round of work; nil: nothing is asked, or it was not confirmed.
    var confirmedEvent: String?
    var eventConfirmation: String?
}

enum DeliveryEvaluator {
    /// What stands between the work and completion: a definite gap, or something that could not be judged.
    private struct Gaps {
        var missing: [String] = []
        var unknown: [String] = []
    }

    /// complete only when there is merged implementation work, all of it merged with passing checks of its current head
    /// and, when the project requires it, a published release containing each unit. A definite gap makes the verdict
    /// incomplete; a gap in what could be read makes it unknown; neither completes anything.
    static func evaluate(_ input: DeliveryInput) -> DeliveryVerdict {
        var gaps = Gaps()
        judgeSources(input.sources, into: &gaps)
        let code = attributableCode(input.work, into: &gaps)
        for unit in code { judge(unit, input, into: &gaps) }

        let merged = code.filter { $0.mergedAt != nil }
        judgeRound(merged: merged, since: input.since, into: &gaps)

        // A delivery event outside GitHub is proven by a person's confirmation; without it the work is not delivered (DEC-018).
        if let event = input.confirmedEvent, input.eventConfirmation == nil {
            gaps.missing.append("the delivery event \"\(event)\" has not been confirmed by a person")
        }

        if !gaps.missing.isEmpty { return .incomplete(missing: gaps.missing + gaps.unknown) }
        if !gaps.unknown.isEmpty { return .unknown(reasons: gaps.unknown) }
        var lines = merged.map { summary($0, input) }
        if let event = input.confirmedEvent, let note = input.eventConfirmation { lines.append("\"\(event)\" confirmed by a person: \(note)") }
        return .complete(summary: lines)
    }

    private static func judgeSources(_ sources: [EvidenceSource], into gaps: inout Gaps) {
        for source in sources {
            if case .unavailable(let reason) = source.state { gaps.unknown.append("\(source.name) could not be read: \(reason)") }
        }
    }

    /// The implementation work that counts for this issue alone; work that cannot be tied to it is a gap in what is known.
    private static func attributableCode(_ work: [WorkUnit], into gaps: inout Gaps) -> [WorkUnit] {
        let units = work.filter { !$0.closedUnmerged }
        var ambiguous = Set<WorkRef>()
        for unit in units {
            if case .ambiguous(let reason) = unit.association {
                gaps.unknown.append("\(unit.ref.label) cannot be tied to this issue alone (\(reason))")
                ambiguous.insert(unit.ref)
            }
        }
        return units.filter { !$0.isDocumentationOnly && !ambiguous.contains($0.ref) }
    }

    /// The gaps of one unit of implementation work.
    private static func judge(_ unit: WorkUnit, _ input: DeliveryInput, into gaps: inout Gaps) {
        // Without its files the unit may be documentation: it is no definite gap, only something that cannot be judged (BUG-106).
        if unit.changedPaths == nil {
            gaps.unknown.append("the changed files of \(unit.ref.label) could not be read")
            return
        }
        guard unit.mergedAt != nil else {
            gaps.missing.append("\(unit.ref.label) is not merged into the default branch")
            return
        }
        if input.pullRequestRequired { judgePullRequest(unit, into: &gaps) }
        if input.checksRequired { judgeChecks(unit, into: &gaps) }
        if input.releaseRequired { judgeRelease(unit, input.releases[unit.ref], into: &gaps) }
    }

    private static func judgePullRequest(_ unit: WorkUnit, into gaps: inout Gaps) {
        switch unit.ref {
        case .commit:
            if let reason = unit.pullRequestUnknown {
                gaps.unknown.append("\(unit.ref.label): whether a pull request brought it could not be read (\(reason))")
            } else {
                gaps.missing.append("\(unit.ref.label): this project requires a merged pull request")
            }
        case .pullRequest where unit.pullRequestVerified == false:
            gaps.unknown.append("\(unit.ref.label): GitHub could not confirm that the pull request was merged")
        case .pullRequest: break
        }
    }

    private static func judgeChecks(_ unit: WorkUnit, into gaps: inout Gaps) {
        switch unit.checks {
        case .passed(let sha):
            if sha != unit.headSHA { gaps.missing.append("\(unit.ref.label): the checks that passed are for an older commit, not its head") }
        case .failed:
            gaps.missing.append("\(unit.ref.label): a check failed")
        case .pending:
            gaps.missing.append("\(unit.ref.label): checks are still running")
        case .noRuns:
            gaps.unknown.append("\(unit.ref.label) has no workflow run, so its checks are unknown")
        case .unknown(let reason):
            gaps.unknown.append("\(unit.ref.label): checks could not be read (\(reason))")
        }
    }

    private static func judgeRelease(_ unit: WorkUnit, _ state: ReleaseState?, into gaps: inout Gaps) {
        switch state ?? .unknown("release state was not collected") {
        case .delivered: break
        case .pending: gaps.missing.append("\(unit.ref.label) is not in a published release yet")
        case .unknown(let reason): gaps.unknown.append("the release of \(unit.ref.label) could not be determined (\(reason))")
        }
    }

    /// Whether there is merged work at all, and some of it belongs to the current round.
    private static func judgeRound(merged: [WorkUnit], since: Date?, into gaps: inout Gaps) {
        if merged.isEmpty {
            gaps.missing.append("no merged implementation work was found (documentation-only changes, unmerged and closed pull requests do not count)")
        } else if let since, !merged.contains(where: { ($0.mergedAt ?? .distantPast) >= since }) {
            gaps.missing.append("no implementation work was merged since the issue was started or reopened")
        }
    }

    private static func summary(_ unit: WorkUnit, _ input: DeliveryInput) -> String {
        var line = "\(unit.ref.label) merged, " + (input.checksRequired ? "checks passed" : "CI not required")
        if input.releaseRequired, case .delivered(let tag)? = input.releases[unit.ref] { line += ", in release \(tag)" }
        return line
    }
}

// MARK: - Association

/// How a commit message or a pull request text names an issue (DEC-012).
enum WorkAssociationRules {
    /// A PR can explicitly mention earlier work while disclaiming that it fixes it. Such a line is not a delivery link.
    static func deliveryDescription(_ text: String) -> String {
        text.components(separatedBy: .newlines).filter { line in
            let lower = line.lowercased()
            return !lower.contains("previously addressed") && !lower.contains("does not claim new fixes")
        }.joined(separator: "\n")
    }

    /// A feature: its folder, a `Feature: <slug>` trailer, a backtick-quoted slug, or a linked GitHub issue number.
    static func mentionsFeature(_ text: String, slug: String, issues: Set<Int>) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: slug)
        let folder = NSRegularExpression.escapedPattern(for: "docs/features/") + escaped + "(?![A-Za-z0-9_-])"
        let trailer = "(?m)^[ \\t]*Feature:[ \\t]*" + escaped + "[ \\t]*$"
        let quoted = "`" + escaped + "`"
        if text.range(of: folder, options: .regularExpression) != nil { return true }
        if text.range(of: trailer, options: [.regularExpression, .caseInsensitive]) != nil { return true }
        if text.range(of: quoted, options: [.regularExpression, .caseInsensitive]) != nil { return true }
        return mentionsIssueNumber(text, in: issues)
    }

    /// A bug: its key (`BUG-065`, not `BUG-0651`), or `#n` of one of its linked GitHub issues.
    static func mentionsBug(_ text: String, key: String, issues: Set<Int>) -> Bool {
        let pattern = "(?<![A-Za-z0-9-])" + NSRegularExpression.escapedPattern(for: key) + "(?![A-Za-z0-9])"
        if text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil { return true }
        // A batch may abbreviate repeated keys as BUG-012/013/014.
        if key.uppercased().hasPrefix("BUG-"),
           let regex = try? NSRegularExpression(pattern: #"(?i)(?<![A-Za-z0-9-])BUG-(\d+(?:/\d+)+)(?![A-Za-z0-9])"#) {
            let wanted = String(key.dropFirst(4))
            let range = NSRange(text.startIndex..., in: text)
            if regex.matches(in: text, range: range).contains(where: { match in
                guard let group = Range(match.range(at: 1), in: text) else { return false }
                return text[group].split(separator: "/").contains(Substring(wanted))
            }) { return true }
        }
        return mentionsIssueNumber(text, in: issues)
    }

    /// `#12` as a whole token, not `a#12`, `&#12;` or `#123`.
    static func mentionsIssueNumber(_ text: String, in issues: Set<Int>) -> Bool {
        guard !issues.isEmpty, let regex = try? NSRegularExpression(pattern: #"(?<![A-Za-z0-9&])#(\d+)\b"#) else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).contains { match in
            Range(match.range(at: 1), in: text).flatMap { Int(text[$0]) }.map(issues.contains) ?? false
        }
    }

    /// The GitHub issue numbers of an issue that no other issue also links: a commit that names only a shared number cannot be
    /// attributed to one of them.
    static func exclusiveNumbers(_ numbers: Set<Int>, claimedByOthers: Set<Int>) -> (exclusive: Set<Int>, shared: Set<Int>) {
        (numbers.subtracting(claimedByOthers), numbers.intersection(claimedByOthers))
    }
}

/// `git log --name-only` output: a record per commit with its files, newest first.
enum GitWorkLog {
    struct Commit: Equatable, Sendable {
        var sha: String
        var date: Date
        var message: String
        var paths: [String]
        /// True for the commit that ends a shallow clone when GitHub could not say which files it changed: git sees no parent
        /// for it, so `paths` would be its whole tree (BUG-106).
        var pathsUnknown = false

        /// Changes documentation only (DEC-012). Unknown files are not documentation; neither is a commit without files.
        var isDocumentationOnly: Bool {
            !pathsUnknown && !paths.isEmpty && paths.allSatisfy(DocumentationPaths.isDocumentation)
        }
    }

    static let separator = "\u{1e}"

    /// Arguments for `git`; the output is read by `commits(from:)`.
    static func arguments(ref: String, limit: Int = 400) -> [String] {
        ["log", ref, "-n", String(limit), "--name-only", "--format=\(separator)%H%x1f%cI%x1f%B%x1f"]
    }

    static func commits(from output: String) -> [Commit] {
        output.components(separatedBy: separator).compactMap { record in
            let fields = record.components(separatedBy: "\u{1f}")
            guard fields.count >= 4 else { return nil }
            let sha = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let stamp = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sha.isEmpty, let date = parseDate(stamp) else { return nil }
            let paths = fields[3].split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return Commit(sha: sha, date: date, message: fields[2], paths: paths)
        }
    }

    static func parseDate(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}

/// Whether the project's definition of done requires the deploy item (DEC-012). `.dde/definition-of-done.json`:
/// `{"items": [{"id": "deploy", "mode": "require"}, ...]}`; absent or unreadable means not required.
enum ReleaseRequirement {
    static func isRequired(definitionOfDoneJSON: Data?) -> Bool {
        guard let data = definitionOfDoneJSON,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object["items"] as? [[String: Any]] else { return false }
        return items.contains { ($0["id"] as? String) == "deploy" && ($0["mode"] as? String) == "require" }
    }
}

/// `gh run list --commit <sha> --json status,conclusion`: the checks of one commit.
enum RunsVerdict {
    static func state(runsJSON: Data, sha: String) -> CheckState {
        guard let runs = try? JSONSerialization.jsonObject(with: runsJSON) as? [[String: Any]] else { return .unknown("unexpected answer from GitHub") }
        if runs.isEmpty { return .noRuns(sha: sha) }
        var pending = false
        for run in runs {
            let status = (run["status"] as? String ?? "").lowercased()
            let conclusion = (run["conclusion"] as? String ?? "").lowercased()
            if status != "completed" { pending = true; continue }
            if !["success", "skipped", "neutral"].contains(conclusion) { return .failed(sha: sha) }
        }
        return pending ? .pending(sha: sha) : .passed(sha: sha)
    }

    /// A pull request's `statusCheckRollup.state` of its head commit.
    static func state(rollup: String?, sha: String) -> CheckState {
        switch (rollup ?? "").uppercased() {
        case "SUCCESS": return .passed(sha: sha)
        case "FAILURE", "ERROR": return .failed(sha: sha)
        case "PENDING", "EXPECTED": return .pending(sha: sha)
        case "": return .noRuns(sha: sha)
        default: return .unknown("check state \(rollup ?? "")")
        }
    }
}
