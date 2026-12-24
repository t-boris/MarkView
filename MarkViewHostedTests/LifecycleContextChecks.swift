import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// The shared times, actors and inputs of the lifecycle context scenarios.
struct LifecycleContextChecks: NamedChecks {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)   // 2027-01-15 08:00 UTC
    func at(_ minutes: Int) -> Date { t0.addingTimeInterval(Double(minutes) * 60) }

    let sessionAI = LifecycleActor.ai("claude-code", session: "s1")
    let person = LifecycleActor.human("Boris")
    let robot = LifecycleActor.system("MarkView")

    func has(_ text: String, _ needle: String) -> Bool { text.contains(needle) }
    func lineCount(_ text: String) -> Int { text.components(separatedBy: "\n").count }

    /// What a journal record says besides its phase, step and actor.
    struct RecordDetails {
        let minute: Int
        var kind: IssueKind = .feature
        var issue = "export-pdf"
        var reason: String?
        var override = false
        var bypassed: [LifecycleCondition] = []
        var missing: [LifecycleCondition] = []
        var transition: TransitionKind?
        var message: String?
        var verified: Bool?
        var id = UUID()
    }

    func record(_ phase: TransitionRecord.Phase, _ from: String, _ to: String, _ actor: LifecycleActor, _ details: RecordDetails) -> TransitionRecord {
        TransitionRecord(id: details.id, phase: phase, command: UUID().uuidString, kind: details.kind, issue: details.issue, from: from, to: to,
                         actor: actor, at: at(details.minute), reason: details.reason, transitionKind: details.transition, override: details.override,
                         bypassed: details.bypassed, missing: details.missing, message: details.message, verified: details.verified)
    }

    func history(_ records: [TransitionRecord], kind: IssueKind = .feature, issue: String = "export-pdf") -> IssueHistory {
        IssueHistory(kind: kind, issue: issue, all: records)
    }

    /// How a session is linked to an issue.
    struct AttachmentDetails {
        var tool = "Claude Code"
        var issue = "export-pdf"
        var kind: IssueKind = .feature
        var since = 5
        var via: SessionAttachment.Via = .attached
        var seen: Int?
    }

    func attachment(_ session: String, _ details: AttachmentDetails = AttachmentDetails()) -> SessionAttachment {
        SessionAttachment(issue: details.issue, kind: details.kind, session: session, tool: details.tool, since: at(details.since),
                          via: details.via, lastSeen: details.seen.map(at))
    }

    /// What the context of the feature `export-pdf` holds besides its status and delivery verdict.
    struct FeatureDetails {
        var records: [TransitionRecord] = []
        var actor: LifecycleActorKind = .ai
        var criteria: Bool?
        var sessions: [SessionAttachment] = []
        var discrepancies: [String] = []
        var label = "not complete"
        var links: [String] = []
    }

    func featureInput(status: String, delivery: DeliveryVerdict, _ details: FeatureDetails = FeatureDetails()) -> IssueContextInput {
        IssueContextInput(kind: .feature, issue: "export-pdf", title: "Export to PDF", status: status, history: history(details.records),
                          delivery: delivery, completionLabel: details.label, discrepancies: details.discrepancies, attached: details.sessions,
                          actor: details.actor, criteriaTicked: details.criteria, githubLinks: details.links)
    }

    func bugInput(status: String, delivery: DeliveryVerdict = .notCollected, actor: LifecycleActorKind = .ai,
                  sessions: [SessionAttachment] = []) -> IssueContextInput {
        IssueContextInput(kind: .bug, issue: "BUG-012", title: "Crash on export", status: status,
                          history: history([], kind: .bug, issue: "BUG-012"), delivery: delivery, attached: sessions, actor: actor)
    }
}
