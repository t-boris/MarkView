import Foundation

extension StudioEnvironmentMapper {
    // MARK: Coherence and refill

    /// Checks the seed, logs what it found, and refills the entities with gaps (at most `limits.maxRefills`, one call each).
    /// Returns whether seed records were replaced.
    func checkAndRefill(requested: Bool) async -> Bool {
        guard let hooks else { return false }
        phase = .checking
        let found = StudioCoherence.check(hooks.spec())
        gaps = found
        logGaps(found, label: "Coherence check")
        guard !found.isEmpty else {
            update { $0.gaps = [] }
            return false
        }
        var names: [String] = []
        for gap in found where !names.contains(gap.entity) { names.append(gap.entity) }
        let refilled = await refillEntities(Array(names.prefix(limits.maxRefills)), gaps: found, full: false)
        if stopped { return false }
        let after = StudioCoherence.check(hooks.spec())
        gaps = after
        if refilled { logGaps(after, label: "Coherence check after the refill") }
        update { $0.gaps = after.prefix(20).map(\.line) }
        return refilled
    }

    private func logGaps(_ gaps: [StudioCoherenceGap], label: String) {
        if gaps.isEmpty {
            log("\(label): no gaps — every reference points at a record that exists and every value a list filters by has records")
            return
        }
        log("\(label): \(gaps.count) gap\(gaps.count == 1 ? "" : "s")", problem: true)
        for gap in gaps.prefix(12) { log("\(label): " + gap.line, problem: true) }
    }

    func runRefill(_ names: [String]) async {
        guard let hooks else { return }
        let found = StudioCoherence.check(hooks.spec())
        log("Refilling the simulated data of \(names.count) entit\(names.count == 1 ? "y" : "ies"); the rules stay")
        let refilled = await refillEntities(names, gaps: found, full: true)
        if stopped {
            if !closing { log("Refilling the data was cancelled; the records are as they were") }
            return
        }
        let after = StudioCoherence.check(hooks.spec())
        gaps = after
        logGaps(after, label: "Coherence check after the refill")
        if map != nil { update { $0.gaps = after.prefix(20).map(\.line) } }
        let summary = refilled ? "Refilled the simulated data of \(names.count) entities" + (after.isEmpty ? "." : "; \(after.count) data gaps left.")
            : "The simulated data was not refilled: no answer could be used."
        hooks.finished(summary, refilled, true)
    }

    /// The seed as a refill writes it: every answer used so far is part of the data the next prompt and check read.
    private struct RefillRun {
        let spec: StudioEnvironmentSpec
        let gaps: [StudioCoherenceGap]
        /// Every entity is refilled, so ids pointed at by another refilled entity need not be kept.
        let full: Bool
        let refilling: Set<String>
        var seed: [String: [StudioJSON]]
        var replaced: [String: [StudioJSON]] = [:]
    }

    private struct RefillCall {
        var name: String
        var request: StudioMapRequest
        var keep: [String]
    }

    /// New seed for `names`, in the order of their references, `limits.concurrent` calls at a time. Each answer is checked like
    /// a proposal's records against the data written so far; an invalid one keeps the entity's records. Everything is applied
    /// at once at the end, and after a check (not for a full refill) only when it leaves fewer gaps. Returns whether records
    /// were replaced.
    private func refillEntities(_ names: [String], gaps: [StudioCoherenceGap], full: Bool) async -> Bool {
        guard let hooks, let assistant, !names.isEmpty else { return false }
        let spec = hooks.spec()
        var run = RefillRun(spec: spec, gaps: gaps, full: full, refilling: Set(names), seed: spec.seed)
        phase = .refilling
        total = names.count
        done = 0
        for level in StudioCoherence.refillOrder(names, spec: spec) {
            var rest = level
            while !rest.isEmpty {
                if stopped { return false }
                let batch = Array(rest.prefix(max(1, limits.concurrent)))
                rest.removeFirst(batch.count)
                guard await refill(batch, with: assistant, in: &run) else { return false }
            }
        }
        guard !run.replaced.isEmpty else { return false }
        if !full, !leavesFewerGaps(run) { return false }
        hooks.replaceSeed(run.replaced)
        return true
    }

    /// One batch of calls side by side; false when the refill ends here (stopped or cancelled).
    private func refill(_ batch: [String], with assistant: StudioMapAssistant, in run: inout RefillRun) async -> Bool {
        let calls = batch.compactMap { refillCall($0, run: run) }
        let deadline = limits.refillDeadline
        let answers = await Self.answers(to: calls, from: assistant, deadline: deadline)
        if stopped { return false }
        for call in calls {
            done += 1
            guard let answer = answers[call.name] else { return false }
            guard use(answer, for: call, deadline: deadline, in: &run) else { return false }
        }
        return true
    }

    private func refillCall(_ name: String, run: RefillRun) -> RefillCall? {
        guard let entity = run.spec.entity(name) else { return nil }
        let keep = Self.referencedIDs(of: name, spec: run.spec, seed: run.seed, except: run.full ? run.refilling : [])
        let prompt = StudioMapPrompts.refillPrompt(entity, spec: run.spec, seed: run.seed, gaps: run.gaps.filter { $0.entity == name }, keep: keep)
        log("Refilling the records of \(name)")
        return RefillCall(name: name, request: StudioMapRequest(prompt: prompt, timeout: limits.refillDeadline + 5, label: "ui-studio:map-refill"),
                          keep: keep)
    }

    private static func answers(to calls: [RefillCall], from assistant: StudioMapAssistant,
                                deadline: TimeInterval) async -> [String: StudioPreparationQueue.Answer<StudioMapRefill>] {
        await withTaskGroup(of: (String, StudioPreparationQueue.Answer<StudioMapRefill>).self) { group in
            for call in calls {
                let name = call.name, request = call.request
                group.addTask { (name, await answer(to: request, from: assistant, deadline: deadline)) }
            }
            var answers: [String: StudioPreparationQueue.Answer<StudioMapRefill>] = [:]
            for await (name, answer) in group { answers[name] = answer }
            return answers
        }
    }

    private nonisolated static func answer(to request: StudioMapRequest, from assistant: StudioMapAssistant,
                                           deadline: TimeInterval) async -> StudioPreparationQueue.Answer<StudioMapRefill> {
        await StudioPreparationQueue.withDeadline(Date().addingTimeInterval(deadline)) { try await assistant.refill(request) }
    }

    /// Takes one answer into the run; false when it was cancelled.
    private func use(_ answer: StudioPreparationQueue.Answer<StudioMapRefill>, for call: RefillCall, deadline: TimeInterval,
                     in run: inout RefillRun) -> Bool {
        let name = call.name
        guard let entity = run.spec.entity(name) else { return true }
        switch answer {
        case .value(let refill):
            let target = RefillTarget(entity: entity, spec: run.spec, seed: run.seed, keep: call.keep)
            let problems = Self.refillProblems(refill.records, against: target, limits: limits)
            if problems.isEmpty {
                run.seed[name] = refill.records
                run.replaced[name] = refill.records
                log("Refilled \(name): \(refill.records.count) records")
            } else {
                log("The new records of \(name) were not used: " + problems.prefix(4).joined(separator: "; "), problem: true)
            }
        case .failed(let reason): log("Refilling \(name) failed: \(reason)", problem: true)
        case .timedOut: log("Refilling \(name): the agent did not finish within \(Int(deadline)) s", problem: true)
        case .cancelled: return false
        }
        return true
    }

    private func leavesFewerGaps(_ run: RefillRun) -> Bool {
        var candidate = run.spec
        candidate.seed = run.seed
        let before = StudioCoherence.check(run.spec).count, after = StudioCoherence.check(candidate).count
        guard after < before else {
            log("The refilled records were not used: they leave \(after) gaps, the current ones \(before)", problem: true)
            return false
        }
        return true
    }

    /// Ids of `name`'s records that records of other entities (not those in `except`) point at.
    static func referencedIDs(of name: String, spec: StudioEnvironmentSpec, seed: [String: [StudioJSON]], except: Set<String>) -> [String] {
        var ids: [String] = []
        for entity in spec.entities where entity.name != name && !except.contains(entity.name) {
            for field in entity.fields where StudioCoherence.referencedEntity(field, of: entity, in: spec) == name {
                for id in heldIDs(field.name, in: seed[entity.name] ?? []) where !ids.contains(id) { ids.append(id) }
            }
        }
        return ids
    }

    /// The ids the records hold in `field`: one each, or each of a list.
    private static func heldIDs(_ field: String, in records: [StudioJSON]) -> [String] {
        records.flatMap { record -> [StudioJSON] in
            let value = record[field]
            return value?.arrayValue ?? value.map { [$0] } ?? []
        }.compactMap(\.identityKey)
    }

    /// What new records of an entity are checked against: the environment, the data written so far, and the ids other
    /// records point at.
    struct RefillTarget {
        var entity: StudioEntity
        var spec: StudioEnvironmentSpec
        var seed: [String: [StudioJSON]]
        var keep: [String]
    }

    /// Why new records cannot replace the entity's seed: the validator's record checks against the data written so far,
    /// ids used twice, ids other records point at that are gone, and the size.
    static func refillProblems(_ records: [StudioJSON], against target: RefillTarget, limits: StudioMapLimits) -> [String] {
        if records.isEmpty { return ["no records"] }
        if records.count > limits.maxRefillRecords { return ["\(records.count) records, more than \(limits.maxRefillRecords)"] }
        let entity = target.entity
        var state = target.seed
        state[entity.name] = records
        var problems: [String] = []
        var ids = Set<String>()
        for record in records {
            problems += StudioValidator.problems(record: record, entity: entity, state: state, spec: target.spec)
            if let id = record[entity.idField]?.identityKey, !ids.insert(id).inserted { problems.append("\(entity.name): id \(id) is used twice") }
        }
        let missing = target.keep.filter { !ids.contains($0) }
        if !missing.isEmpty { problems.append("ids other records point at are missing: " + missing.prefix(6).joined(separator: ", ")) }
        return problems
    }
}
