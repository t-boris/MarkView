import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What an accepted context plan becomes: the derived scenario, its name, and the change described for the person.
extension StudioContextValidator {
    /// The new scenario derived from `current`: a new id and a unique name, kind custom, the request as its description, and
    /// the plan's records (replacing those entities only), user, overrides, route, steps, clock, locale, time zone and theme.
    static func scenario(_ plan: StudioContextPlan, from current: StudioScenario, spec: StudioEnvironmentSpec, request: String,
                         taken: [StudioScenario]) -> StudioScenario {
        var next = current
        let unique = uniqueName(plan.name.isEmpty ? request : plan.name, taken: taken)
        next.id = unique.id
        next.name = unique.name
        next.kind = .custom
        next.description = String(request.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2_000))
        next.revision = 1
        next.updated = Date()
        if plan.changesRecords { next.data = plan.baseline(from: current.data ?? spec.seed) }
        if let user = plan.user { next.role.user = user }
        next.overrides = plan.overrides(keeping: current.overrides, spec: spec)
        if !plan.route.isEmpty { next.route = plan.route }
        next.steps = plan.steps
        next.expectedPath = plan.expectedPath.nonEmpty
        next.expectedSelector = plan.expectedSelector.nonEmpty
        if let time = plan.testTime { next.testTime = time }
        if !plan.locale.isEmpty { next.locale = plan.locale }
        if !plan.timeZone.isEmpty { next.timeZone = plan.timeZone }
        if let theme = plan.theme { next.theme = theme }
        next.contractFingerprint = StudioScenarioCompatibility.fingerprint(next, spec: spec)
        return next
    }

    /// A name no other scenario has, and its file id; never a built-in id.
    static func uniqueName(_ wanted: String, taken: [StudioScenario]) -> (name: String, id: String) {
        let line = wanted.split(whereSeparator: \.isNewline).first.map(String.init) ?? wanted
        var base = String(line.trimmingCharacters(in: .whitespaces).prefix(48)).trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = "Scenario" }
        let names = Set(taken.map { $0.name.lowercased() }), ids = Set(taken.map(\.id))
        func id(_ name: String) -> String {
            let slug = StudioStore.safeID(name)
            return slug.hasPrefix("builtin") ? "scenario-" + slug : slug
        }
        var name = base
        var number = 2
        while names.contains(name.lowercased()) || ids.contains(id(name)) {
            name = "\(base) \(number)"
            number += 1
            if number > 999 {
                name = "\(base) \(UUID().uuidString.prefix(6).lowercased())"
                break
            }
        }
        return (name, id(name))
    }

    /// What changed from `previous` to `next`, in words, with what could not be done.
    static func change(from previous: StudioScenario, to next: StudioScenario, spec: StudioEnvironmentSpec,
                       unsupported: [String]) -> StudioContextChange {
        var change = StudioContextChange(previousScenarioId: previous.id, previousScenarioName: previous.name, previous: previous,
                                         scenarioId: next.id, scenarioName: next.name)
        describeRecords(from: previous.data ?? spec.seed, to: next.data ?? spec.seed, in: &change)
        describeOverrides(from: previous.overrides, to: next.overrides, spec: spec, in: &change)
        describePage(from: previous, to: next, in: &change)
        describeSettings(from: previous, to: next, in: &change)
        change.unsupported = unsupported
        return change
    }

    private static func describeRecords(from before: [String: [StudioJSON]], to after: [String: [StudioJSON]],
                                        in change: inout StudioContextChange) {
        for name in Set(before.keys).union(after.keys) where before[name] != after[name] {
            change.records[name] = after[name]?.count ?? 0
            change.recordsBefore[name] = before[name]?.count ?? 0
        }
    }

    /// Only what the change added or replaced; the overrides that stayed are not news.
    private static func describeOverrides(from previous: [StudioOverride], to next: [StudioOverride], spec: StudioEnvironmentSpec,
                                          in change: inout StudioContextChange) {
        guard next != previous else { return }
        let kept = Set(previous)
        change.overrides = next.filter { !kept.contains($0) }.map(describe)
        let stillThere = Set(next.map { StudioContextPlan.ruleKey($0, spec: spec) })
        for old in previous where !stillThere.contains(StudioContextPlan.ruleKey(old, spec: spec)) {
            change.other.append("Override removed: " + StudioContextPlan.ruleKey(old, spec: spec))
        }
    }

    /// The route, the steps and what the page is expected to show.
    private static func describePage(from previous: StudioScenario, to next: StudioScenario, in change: inout StudioContextChange) {
        if next.route != previous.route { change.route = next.route }
        if next.steps != previous.steps { change.steps = next.steps.map(describe) }
        if next.expectedPath != previous.expectedPath {
            change.other.append(next.expectedPath.map { "Expected page: " + $0 } ?? "Expected page removed")
        }
        if next.expectedSelector != previous.expectedSelector {
            change.other.append(next.expectedSelector.map { "Expected element: " + $0 } ?? "Expected element removed")
        }
    }

    /// The test user, the clock, the locale, the time zone and the theme.
    private static func describeSettings(from previous: StudioScenario, to next: StudioScenario, in change: inout StudioContextChange) {
        if next.role.user != previous.role.user { change.other.append(describeUser(next.role.user)) }
        if next.testTime != previous.testTime { change.other.append("Clock: " + ISO8601DateFormatter().string(from: next.testTime)) }
        if next.locale != previous.locale { change.other.append("Locale: \(next.locale)") }
        if next.timeZone != previous.timeZone { change.other.append("Time zone: \(next.timeZone ?? "the Mac's")") }
        if next.theme != previous.theme { change.other.append("Theme: \(next.theme.rawValue)") }
    }

    private static func describeUser(_ user: StudioJSON) -> String {
        let label = [user["name"], user["email"], user["id"]].compactMap { $0?.identityKey }.first ?? "changed"
        let role = user["app_metadata"]?["role"]?.stringValue ?? user["role"]?.stringValue
        return "Test user (simulation only): \(label)" + (role.map { " · role: " + $0 } ?? "")
    }

    static func describe(_ override: StudioOverride) -> String {
        let rule = override.ruleId ?? [override.method, override.path].compactMap { $0 }.joined(separator: " ")
        var parts: [String] = []
        if override.hang == true { parts.append("never answers (loading)") }
        if let status = override.status { parts.append("status \(status)") }
        if override.body != nil { parts.append("a new answer") }
        if override.empty == true { parts.append("empty") }
        if let delay = override.delayMs, delay > 0 { parts.append("after \(delay) ms") }
        return rule + ": " + parts.joined(separator: ", ")
    }

    static func describe(_ step: StudioStep) -> String {
        switch step.action {
        case .click: return "click \(step.selector ?? "?")"
        case .type: return "type \"\(step.text ?? "")\" into \(step.selector ?? "?")"
        case .press: return "press \(step.text ?? "Enter") in \(step.selector ?? "?")"
        case .wait: return "wait \(step.ms ?? 0) ms"
        case .navigate: return "navigate to \(step.text ?? "/")"
        }
    }

    /// Whether the project's sources are the same in both snapshots. MarkView's own `.markview/studio/` and `.dde/studio/`
    /// files do not count: a context change is saved there, and rules prepared and captures taken meanwhile are kept there.
    static func sameSources(_ a: StudioWorkingSnapshot, _ b: StudioWorkingSnapshot) -> Bool {
        func sources(_ snapshot: StudioWorkingSnapshot) -> [String: String?] {
            snapshot.files.filter { !$0.key.hasPrefix(".markview/studio/") && !$0.key.hasPrefix(ProjectPaths.studioRelativePath + "/") }
        }
        return a.head == b.head && sources(a) == sources(b) && a.editorBuffers == b.editorBuffers
    }
}
