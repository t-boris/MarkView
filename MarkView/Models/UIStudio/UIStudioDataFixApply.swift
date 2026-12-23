import Foundation

extension StudioDataFix {
    // MARK: Checking and applying corrections

    /// One record field that was changed, in the seed, in the scenario's own records, or in both.
    struct Applied: Equatable, Sendable {
        var entity: String
        var id: String
        var field: String
        var old: StudioJSON
        var new: StudioJSON
        var reason: String
        var inSeed: Bool
        var inScenario: Bool
    }

    struct Outcome: Equatable, Sendable {
        var seed: [String: [StudioJSON]]
        var scenarioData: [String: [StudioJSON]]?
        var applied: [Applied]
        /// Everything that stops the corrections from being saved; empty = they may be.
        var problems: [String]
        var ok: Bool { problems.isEmpty && !applied.isEmpty }
    }

    /// Applies `changes` to copies of the environment's seed and of the scenario's own records (`scenarioData`, nil when the
    /// scenario shows the seed), and checks them. A correction names an existing record of a known entity, changes a field
    /// other than the id and a confidential one, and really changes it; the changed record passes the entity's checks (shape,
    /// types, enumerations, references) and has no problem that it did not have before. The copies are returned either way,
    /// but only a result without `problems` may be saved.
    static func apply(_ changes: [Change], spec: StudioEnvironmentSpec, scenarioData: [String: [StudioJSON]]?,
                      redactor: StudioRedactor) -> Outcome {
        var application = Application(spec: spec, redactor: redactor, scenarioData: scenarioData)
        if changes.isEmpty { application.problems.append("There is no correction to apply.") }
        if changes.count > maxChanges { application.problems.append("Too many corrections (\(changes.count) > \(maxChanges)).") }
        for (number, change) in changes.prefix(maxChanges).enumerated() {
            application.apply(change, label: "Correction \(number + 1) (\(change.entity) \(change.id), \(change.field))")
        }
        // The changed records pass the entity's checks, with no problem they did not already have.
        application.check(application.touchedSeed, now: application.seed, before: spec.seed)
        if let own = application.own, let scenarioData { application.check(application.touchedOwn, now: own, before: scenarioData) }
        return Outcome(seed: application.seed, scenarioData: application.own, applied: application.applied, problems: application.problems)
    }

    /// The corrections of one run as they are written into the copies, with what was changed and what refused.
    private struct Application {
        let spec: StudioEnvironmentSpec
        let redactor: StudioRedactor
        var seed: [String: [StudioJSON]]
        var own: [String: [StudioJSON]]?
        var applied: [Applied] = []
        var problems: [String] = []
        /// The indexes of the records that changed, by entity.
        var touchedSeed: [String: Set<Int>] = [:]
        var touchedOwn: [String: Set<Int>] = [:]
        /// The value each corrected field was given, to refuse two different ones.
        private var targets: [String: StudioJSON] = [:]

        init(spec: StudioEnvironmentSpec, redactor: StudioRedactor, scenarioData: [String: [StudioJSON]]?) {
            self.spec = spec
            self.redactor = redactor
            seed = spec.seed
            own = scenarioData
        }

        mutating func apply(_ change: Change, label: String) {
            guard let entity = spec.entity(change.entity) else {
                let known = spec.entities.map(\.name).sorted().joined(separator: ", ")
                problems.append("\(label): \(change.entity) is not an entity of the environment (entities: \(known.isEmpty ? "none" : known)).")
                return
            }
            if let refusal = refusal(of: change, entity: entity) {
                problems.append("\(label): " + refusal)
                return
            }
            let seedIndex = Self.index(of: change.id, in: seed[entity.name], entity: entity)
            let ownIndex = Self.index(of: change.id, in: own?[entity.name], entity: entity)
            guard seedIndex != nil || ownIndex != nil else {
                problems.append("\(label): there is no \(entity.name) record with the id \(change.id) in the seed or in the scenario's records.")
                return
            }
            let targetKey = "\(entity.name)\u{1}\(change.id)\u{1}\(change.field)"
            if let earlier = targets[targetKey], earlier != change.value {
                problems.append("\(label): the field is corrected twice, with two values.")
                return
            }
            targets[targetKey] = change.value
            write(change, entity: entity.name, at: (seed: seedIndex, own: ownIndex), label: label)
        }

        /// Why the field or the value may not be written at all.
        private func refusal(of change: Change, entity: StudioEntity) -> String? {
            if change.field.range(of: #"^[A-Za-z_$][A-Za-z0-9_$-]{0,63}$"#, options: .regularExpression) == nil {
                return "\(change.field) is not a plain field name; change a top-level field."
            }
            if change.field == entity.idField { return "the id of a record cannot change." }
            if redactor.isConfidential(change.field) { return "\(change.field) is confidential and cannot be changed." }
            if change.value.approximateSize > maxValueSize { return "the new value is too large." }
            if change.value.text.contains(StudioJSON.shortenedNote) {
                return "the value copies a shortened list (\"… more like these\"); write every item."
            }
            return nil
        }

        private static func index(of id: String, in records: [StudioJSON]?, entity: StudioEntity) -> Int? {
            records?.firstIndex { $0[entity.idField]?.identityKey == id }
        }

        /// Writes the value into the scenario's record and the seed's, and notes the change when either really changed.
        private mutating func write(_ change: Change, entity: String, at index: (seed: Int?, own: Int?), label: String) {
            var ownBefore: StudioJSON?
            if let i = index.own, var records = own?[entity] {
                ownBefore = Self.replace(change.field, with: change.value, in: &records, at: i)
                if ownBefore != nil {
                    own?[entity] = records
                    touchedOwn[entity, default: []].insert(i)
                }
            }
            var seedBefore: StudioJSON?
            if let i = index.seed, var records = seed[entity] {
                seedBefore = Self.replace(change.field, with: change.value, in: &records, at: i)
                if seedBefore != nil {
                    seed[entity] = records
                    touchedSeed[entity, default: []].insert(i)
                }
            }
            guard let old = ownBefore ?? seedBefore else {
                problems.append("\(label): the record already has this value, so the correction changes nothing.")
                return
            }
            applied.append(Applied(entity: entity, id: change.id, field: change.field, old: old, new: change.value,
                                   reason: change.reason, inSeed: seedBefore != nil, inScenario: ownBefore != nil))
        }

        /// The field's earlier value; nil when the record is no object or already has `value`.
        private static func replace(_ field: String, with value: StudioJSON, in records: inout [StudioJSON], at index: Int) -> StudioJSON? {
            guard var record = records[index].objectValue else { return nil }
            let before = record[field] ?? .null
            guard before != value else { return nil }
            record[field] = value
            records[index] = .object(record)
            return before
        }

        mutating func check(_ touched: [String: Set<Int>], now: [String: [StudioJSON]], before: [String: [StudioJSON]]) {
            for (name, indexes) in touched.sorted(by: { $0.key < $1.key }) {
                guard let entity = spec.entity(name), let old = before[name], let new = now[name] else { continue }
                for i in indexes.sorted() {
                    let was = Set(StudioValidator.problems(record: old[i], entity: entity, state: before, spec: spec))
                    problems += StudioValidator.problems(record: new[i], entity: entity, state: now, spec: spec).filter { !was.contains($0) }
                }
            }
        }
    }
}
