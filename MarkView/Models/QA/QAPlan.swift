import Foundation
import CryptoKit

// End-to-End QA (feature end-to-end-qa, REQ-002, REQ-003, DEC-002, DEC-011): what a run of the selected branches against one target
// would do before and during the check, so the person can approve exactly that. The plan is derived from the scenario, never
// stored; its fingerprint ties an approval to the plan it was given for. Foundation (and CryptoKit for the fingerprint) only;
// checked by the app-hosted QA tests.

/// One thing the run does to the environment before the checks: the sign-ins, the accounts it creates, the baseline and the conditions.
struct QAPreparationStep: Equatable, Identifiable {
    enum Kind: String {
        case login
        case createAccount
        case baseline
        case condition
    }

    var id: String
    var kind: Kind
    var title: String
    var detail: String = ""
    var actor: String? = nil
    var app: String? = nil
    var branch: String? = nil
    var node: String? = nil
    var changesData: QADataChange
    /// True when the run brings the condition about itself (a network fault or a delay is injected into the page); false when it is
    /// brought about by following the written instructions.
    var automated: Bool = false
    /// True when a person brings it about before the check and confirms it; the run does not try (`QACondition.manual`).
    var manual: Bool = false
}

/// Something that stops the plan from being approved, or only deserves a look.
struct QAPlanProblem: Equatable {
    enum Kind: String {
        case noTarget
        case unknownTarget
        case scenarioUnsound
        case targetIncomplete
        case noBranch
        case loginNotSaved
        case loginHostMismatch
        case actorWithoutAccess
        case noBaseline
    }
    var kind: Kind
    var subject: String
    var message: String
    var blocks: Bool
}

/// A step that needs a yes of its own: it changes data on production, or a person has to do it first.
struct QAConfirmation: Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var reason: String
    /// The person does this themselves and says when it is done; the run then goes on without doing it.
    var manual: Bool = false
}

struct QAExecutionPlan: Equatable {
    var scenarioID: String
    var target: QATarget?
    var branches: [QABranch]
    var preparation: [QAPreparationStep]
    var problems: [QAPlanProblem]
    var confirmations: [QAConfirmation]
    /// Hash of everything that decides what the run does; any change to it makes an earlier approval void.
    var fingerprint: String

    var isProduction: Bool { target?.kind == .production }
    var blockingProblems: [QAPlanProblem] { problems.filter(\.blocks) }
    var canBeApproved: Bool { target != nil && !branches.isEmpty && blockingProblems.isEmpty }
}

enum QAPlanner {
    /// `savedLogins` are the logins the browser's store holds (host and user name, never passwords).
    static func make(_ scenario: QAScenario, targetID: String?, savedLogins: Set<QALoginReference>) -> QAExecutionPlan {
        var draft = QAPlanDraft(scenario: scenario, savedLogins: savedLogins)
        draft.chooseTarget(targetID)
        draft.checkScenario()
        draft.chooseBranches()
        draft.preparePlayers()
        draft.prepareBaseline()
        draft.prepareConditions()
        draft.collectConfirmations()
        return QAExecutionPlan(scenarioID: scenario.id, target: draft.target, branches: draft.branches, preparation: draft.preparation, problems: draft.problems,
                               confirmations: draft.confirmations, fingerprint: fingerprint(scenario, target: draft.target, branches: draft.branches))
    }

    /// An action that does something and is not known to leave data alone. A check only looks.
    static func needsConfirmation(_ node: QANode) -> Bool { node.kind != .check && node.changesData != .no }

    // MARK: Fingerprint

    /// A hash of what decides what a run does: the steps, players, applications, the chosen environment, the baseline and the chosen
    /// branches. Titles, goals, review requirements, other environments and dates are left out: changing them changes nothing the run does.
    static func fingerprint(_ scenario: QAScenario, target: QATarget?, branches: [QABranch]) -> String {
        struct Executable: Encodable {
            var id: String
            var appKind: QAAppKind
            var apps: [String]
            var actors: [QAActor]
            var nodes: [QANode]
            var edges: [QAEdge]
            var start: String?
            var baseline: QACondition?
            var target: QATarget?
            var branches: [String]
        }
        var nodes = scenario.nodes
        for index in nodes.indices { nodes[index].title = "" }   // a title is a label
        let value = Executable(id: scenario.id, appKind: scenario.appKind, apps: scenario.apps.map(\.id).sorted(), actors: scenario.actors.map { actor in
            var actor = actor; actor.name = ""; return actor
        }, nodes: nodes, edges: scenario.edges, start: scenario.start, baseline: scenario.baseline, target: target, branches: branches.map(\.id).sorted())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(value)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Hosts

    /// The same rule as the browser's passwords: lower case, without a leading `www.`.
    static func normalized(_ host: String) -> String {
        let lower = host.lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }

    static func hostOf(_ address: String?) -> String? {
        guard let address, let host = URL(string: address)?.host, !host.isEmpty else { return nil }
        return normalized(host)
    }
}
