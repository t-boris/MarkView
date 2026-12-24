import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What a plan allows its steps to do, as the person set it.
struct CockpitControls: Codable, Equatable {
    var createScenarios = false
    var checks = ""
    var fileBugs = true
    var fixBugs = false
    var build = false
    var deployment = "Disabled"
    /// Whether the Copilot answers the questions the step agents ask (`CockpitSupervisor`). Runs saved before it existed get it on.
    var supervisor = true
    /// How long the run's agents may work in total, in minutes; nil means no limit.
    var timeLimitMinutes: Int?
    /// How many fix cycles the run may use; nil means no limit.
    var fixCycleLimit: Int?
    /// Who answers the step agents' questions: an agent's display name (`CLITool.displayName`) and one of its models.
    /// nil means the project's own assistant and model. Runs saved before the choice existed have neither.
    var supervisorAgent: String?
    var supervisorModel: String?
    /// Whether a step's agent may delegate independent work to its own subagents where its launch profile supports it (REQ-002).
    /// A new plan starts with it on (`newPlan`); controls that cannot be read and plans saved before it existed have it off and
    /// encode as before.
    var allowDelegation = false
    /// Whether adjacent independent steps that only inspect may run at the same time, as the planner groups them
    /// (cockpit-runs-independent-plan-steps-side-by-side REQ-007). On in a new plan, off in controls that cannot be read and in plans
    /// saved before it existed, which encode as before.
    var parallelSteps = false

    init() {}

    /// The controls a new plan starts with, a feature draft's or a goal of the person's own: delegation on where the agent supports
    /// it (DEC-033, DEC-038) and independent steps side by side (REQ-007); the person can switch either off before approving.
    static var newPlan: CockpitControls {
        var controls = CockpitControls()
        controls.allowDelegation = true
        controls.parallelSteps = true
        return controls
    }

    /// The controls as a step carries them (JSON text). Controls that cannot be read are replaced by the defaults, which are the
    /// restrictive ones, and the failure is logged.
    init(storedJSON text: String) {
        self = StoredJSON.decode(CockpitControls.self, from: Data(text.utf8), owner: "cockpit controls") ?? CockpitControls()
    }

    /// Runs saved before the limits were enforced hold free text ("2h", "3") and a budget limit that no longer exists.
    /// Text that is not a clear amount is read as "no limit"; unknown keys are ignored.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        createScenarios = try container.decodeIfPresent(Bool.self, forKey: .createScenarios) ?? false
        checks = try container.decodeIfPresent(String.self, forKey: .checks) ?? ""
        fileBugs = try container.decodeIfPresent(Bool.self, forKey: .fileBugs) ?? true
        fixBugs = try container.decodeIfPresent(Bool.self, forKey: .fixBugs) ?? false
        build = try container.decodeIfPresent(Bool.self, forKey: .build) ?? false
        deployment = try container.decodeIfPresent(String.self, forKey: .deployment) ?? "Disabled"
        supervisor = try container.decodeIfPresent(Bool.self, forKey: .supervisor) ?? true
        allowDelegation = try container.decodeIfPresent(Bool.self, forKey: .allowDelegation) ?? false
        parallelSteps = try container.decodeIfPresent(Bool.self, forKey: .parallelSteps) ?? false
        supervisorAgent = Self.chosen(try container.decodeIfPresent(String.self, forKey: .supervisorAgent))
        supervisorModel = Self.chosen(try container.decodeIfPresent(String.self, forKey: .supervisorModel))
        if let minutes = try container.decodeIfPresent(Int.self, forKey: .timeLimitMinutes) {
            timeLimitMinutes = minutes > 0 ? minutes : nil
        } else if let text = try container.decodeIfPresent(String.self, forKey: .timeLimit) {
            timeLimitMinutes = Self.minutes(in: text)
        }
        if let count = try? container.decodeIfPresent(Int.self, forKey: .fixCycleLimit) {
            fixCycleLimit = count > 0 ? count : nil
        } else if let text = try? container.decodeIfPresent(String.self, forKey: .fixCycleLimit) {
            fixCycleLimit = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0 > 0 ? $0 : nil }
        }
    }

    private enum Key: String, CodingKey {
        case createScenarios, checks, fileBugs, fixBugs, build, deployment, supervisor, supervisorAgent, supervisorModel, timeLimitMinutes, fixCycleLimit, allowDelegation
        case parallelSteps
        /// Only read, from runs saved with a free-text time limit.
        case timeLimit
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        try container.encode(createScenarios, forKey: .createScenarios)
        try container.encode(checks, forKey: .checks)
        try container.encode(fileBugs, forKey: .fileBugs)
        try container.encode(fixBugs, forKey: .fixBugs)
        try container.encode(build, forKey: .build)
        try container.encode(deployment, forKey: .deployment)
        try container.encode(supervisor, forKey: .supervisor)
        try container.encodeIfPresent(Self.chosen(supervisorAgent), forKey: .supervisorAgent)
        try container.encodeIfPresent(Self.chosen(supervisorModel), forKey: .supervisorModel)
        try container.encodeIfPresent(timeLimitMinutes, forKey: .timeLimitMinutes)
        try container.encodeIfPresent(fixCycleLimit, forKey: .fixCycleLimit)
        if allowDelegation { try container.encode(true, forKey: .allowDelegation) }
        if parallelSteps { try container.encode(true, forKey: .parallelSteps) }
    }

    /// An empty choice is no choice: the same value everywhere, so a plan that never chose encodes exactly as before.
    private static func chosen(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    /// Whether the steps the planner chose may no longer fit: what the planner was told differs. The limits and the supervisor are applied
    /// by MarkView while the plan runs and change no step.
    func affectsSteps(comparedTo other: CockpitControls) -> Bool {
        createScenarios != other.createScenarios || checks != other.checks || fileBugs != other.fileBugs
            || fixBugs != other.fixBugs || build != other.build || deployment != other.deployment || allowDelegation != other.allowDelegation
            || parallelSteps != other.parallelSteps
    }

    /// "90", "90 min", "2h", "1h30m", "1.5 hours": the minutes they name, or nil when the text is not just an amount of time.
    static func minutes(in text: String) -> Int? {
        let value = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              let pattern = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*(hours?|hrs?|h|minutes?|mins?|m)?"#) else { return nil }
        let whole = NSRange(value.startIndex..., in: value)
        var total = 0.0, covered = 0
        for match in pattern.matches(in: value, range: whole) {
            guard let numberRange = Range(match.range(at: 1), in: value), let number = Double(value[numberRange]) else { return nil }
            let unit = Range(match.range(at: 2), in: value).map { String(value[$0]) } ?? "m"
            total += unit.hasPrefix("h") ? number * 60 : number
            covered += match.range.length
        }
        // Whatever the amounts do not cover must be only separators ("1h and 30m", "1h, 30m").
        let rest = value.replacingOccurrences(of: #"(\d+(?:\.\d+)?)\s*(hours?|hrs?|h|minutes?|mins?|m)?"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "and", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,;+"))
        guard covered > 0, rest.isEmpty else { return nil }
        let minutes = Int(total.rounded())
        return minutes > 0 ? minutes : nil
    }
}

// MARK: What the person switches off while a run is going (DEC-028)

/// What the person turned OFF on the run screen. It can only say "off": applying it to the approved controls never gives a step more than
/// the person approved, and putting a lever back up returns to exactly what the plan allows. Limits and the instruction-only controls
/// (create scenarios, build, checks) are not here: they change only through a revised plan.
struct CockpitLiveSwitches: Codable, Equatable, Sendable {
    var fileBugsCut = false
    var fixBugsCut = false
    var deploymentCut = false
    var supervisorCut = false

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        fileBugsCut = try container.decodeIfPresent(Bool.self, forKey: .fileBugsCut) ?? false
        fixBugsCut = try container.decodeIfPresent(Bool.self, forKey: .fixBugsCut) ?? false
        deploymentCut = try container.decodeIfPresent(Bool.self, forKey: .deploymentCut) ?? false
        supervisorCut = try container.decodeIfPresent(Bool.self, forKey: .supervisorCut) ?? false
    }

    private enum Key: String, CodingKey { case fileBugsCut, fixBugsCut, deploymentCut, supervisorCut }

    var isEmpty: Bool { !fileBugsCut && !fixBugsCut && !deploymentCut && !supervisorCut }

    /// The names of the levers that differ between two states, for the timeline: ("File bugs", now off).
    static func changes(from old: CockpitLiveSwitches, to new: CockpitLiveSwitches) -> [(name: String, off: Bool)] {
        var found: [(String, Bool)] = []
        if old.fileBugsCut != new.fileBugsCut { found.append(("Filing bugs", new.fileBugsCut)) }
        if old.fixBugsCut != new.fixBugsCut { found.append(("Fixing bugs", new.fixBugsCut)) }
        if old.deploymentCut != new.deploymentCut { found.append(("Deployment", new.deploymentCut)) }
        if old.supervisorCut != new.supervisorCut { found.append(("The supervisor", new.supervisorCut)) }
        return found
    }
}

extension CockpitControls {
    /// The controls the run is under now: what the plan approved, minus what the person has switched off.
    func narrowed(by cuts: CockpitLiveSwitches) -> CockpitControls {
        var narrowed = self
        if cuts.fileBugsCut { narrowed.fileBugs = false }
        if cuts.fixBugsCut { narrowed.fixBugs = false }
        if cuts.deploymentCut { narrowed.deployment = "Disabled" }
        if cuts.supervisorCut { narrowed.supervisor = false }
        return narrowed
    }
}
