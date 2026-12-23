import Foundation

// MARK: - Coherence

/// Something in the seed that would leave a screen empty or broken (REQ-014): a reference to a record that does not exist,
/// a value a list filters by that no record has, or a list with no records at all.
struct StudioCoherenceGap: Equatable, Sendable {
    enum Kind: String, Sendable {
        case dangling, uncovered, empty
    }

    var kind: Kind
    var entity: String
    /// The field it is about; "" for an empty list.
    var field: String
    /// The missing ids or the values without records, at most a few.
    var values: [String]
    var line: String
}

/// The coherence check of the seed (REQ-014), after every group was prepared: references between records (the fields'
/// `references`, or a field named after an entity such as `categoryId`) and the coverage of every list rule's filter fields.
enum StudioCoherence {
    static let shownValues = 6

    static func check(_ spec: StudioEnvironmentSpec, seed: [String: [StudioJSON]]? = nil) -> [StudioCoherenceGap] {
        let seed = seed ?? spec.seed
        return danglingGaps(spec, seed: seed) + listGaps(spec, seed: seed)
    }

    /// The identities a field holds: one, or each of a list.
    private static func values(_ value: StudioJSON?) -> [String] {
        guard let value, !value.isNull else { return [] }
        if let list = value.arrayValue { return list.compactMap(\.identityKey) }
        return value.identityKey.map { [$0] } ?? []
    }

    /// References to records that do not exist.
    private static func danglingGaps(_ spec: StudioEnvironmentSpec, seed: [String: [StudioJSON]]) -> [StudioCoherenceGap] {
        var gaps: [StudioCoherenceGap] = []
        for entity in spec.entities.sorted(by: { $0.name < $1.name }) {
            for field in entity.fields {
                guard let target = referencedEntity(field, of: entity, in: spec),
                      let gap = danglingGap(field.name, of: entity.name, target: target, spec: spec, seed: seed) else { continue }
                gaps.append(gap)
            }
        }
        return gaps
    }

    private static func danglingGap(_ field: String, of entity: String, target: String, spec: StudioEnvironmentSpec,
                                    seed: [String: [StudioJSON]]) -> StudioCoherenceGap? {
        let idField = spec.entity(target)?.idField ?? "id"
        let existing = Set((seed[target] ?? []).compactMap { $0[idField]?.identityKey })
        let absent = (seed[entity] ?? []).flatMap { values($0[field]) }.filter { !existing.contains($0) }
        let missing = absent.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard !missing.isEmpty else { return nil }
        let shown = missing.prefix(shownValues).joined(separator: ", ") + (missing.count > shownValues ? "…" : "")
        return StudioCoherenceGap(kind: .dangling, entity: entity, field: field, values: Array(missing.prefix(shownValues)),
                                  line: "\(entity).\(field) points at \(target) that do not exist: \(shown) "
                                      + "(\(absent.count) record\(absent.count == 1 ? "" : "s"))")
    }

    /// Lists that are empty, and values a list filters by that no record has.
    private static func listGaps(_ spec: StudioEnvironmentSpec, seed: [String: [StudioJSON]]) -> [StudioCoherenceGap] {
        var gaps: [StudioCoherenceGap] = []
        var checked = Set<String>()
        for rule in spec.rules where rule.operation == .list {
            guard let name = rule.entity, let entity = spec.entity(name) else { continue }
            let records = seed[name] ?? []
            if records.isEmpty {
                if checked.insert(name + "\n").inserted {
                    gaps.append(StudioCoherenceGap(kind: .empty, entity: name, field: "", values: [],
                                                   line: "\(name) has no records, so the list \(rule.method) \(rule.path) is empty"))
                }
                continue
            }
            for filter in rule.filters ?? [] where !StudioPaging.parameters.contains(filter.lowercased()) {
                guard checked.insert(name + "\n" + filter).inserted else { continue }
                let present = Set(records.flatMap { values($0[filter]) })
                let uncovered = wanted(filter, of: entity, in: spec, seed: seed).filter { !present.contains($0.value) }
                if !uncovered.isEmpty { gaps.append(uncoveredGap(uncovered, filter: filter, of: name, rule: rule)) }
            }
        }
        return gaps
    }

    /// The values a filter can take, with a name for those that are records.
    private static func wanted(_ filter: String, of entity: StudioEntity, in spec: StudioEnvironmentSpec,
                               seed: [String: [StudioJSON]]) -> [(value: String, label: String)] {
        let field = entity.fields.first { $0.name == filter }
        if let field, let target = referencedEntity(field, of: entity, in: spec) {
            let idField = spec.entity(target)?.idField ?? "id"
            return (seed[target] ?? []).compactMap { record in
                record[idField]?.identityKey.map { ($0, label(of: record)) }
            }
        }
        return field?.enumValues?.map { ($0, "") } ?? []
    }

    private static func uncoveredGap(_ uncovered: [(value: String, label: String)], filter: String, of name: String,
                                     rule: StudioRule) -> StudioCoherenceGap {
        let shown = uncovered.prefix(shownValues).map { $0.label.isEmpty ? $0.value : "\($0.value) (\($0.label))" }
            .joined(separator: ", ") + (uncovered.count > shownValues ? "…" : "")
        return StudioCoherenceGap(kind: .uncovered, entity: name, field: filter, values: uncovered.prefix(shownValues).map(\.value),
                                  line: "No \(name) with \(filter) \(shown), which the list \(rule.method) \(rule.path) filters by")
    }

    /// The entity a field points at: its `references`, or an entity named like the field without `Id` (`categoryId` →
    /// `categories`, `city_id` → `cities`) when exactly one fits.
    static func referencedEntity(_ field: StudioField, of entity: StudioEntity, in spec: StudioEnvironmentSpec) -> String? {
        if let target = field.references, !target.isEmpty { return spec.entity(target) == nil ? nil : target }
        guard field.name != entity.idField, !["boolean", "number", "object"].contains(field.type),
              let match = field.name.range(of: #"^(.+?)(Ids?|IDs?|_ids?)$"#, options: .regularExpression) else { return nil }
        let base = String(field.name[match]).replacingOccurrences(of: #"(Ids?|IDs?|_ids?)$"#, with: "", options: .regularExpression)
        return entityNamed(like: base, among: spec.entities.map(\.name))
    }

    /// The one entity named `base` or its plural, else the one whose name ends so.
    private static func entityNamed(like base: String, among names: [String]) -> String? {
        func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        let stem = plain(base)
        guard !stem.isEmpty else { return nil }
        var forms: Set<String> = [stem, stem + "s", stem + "es"]
        if stem.hasSuffix("y") { forms.insert(String(stem.dropLast()) + "ies") }
        let exact = names.filter { forms.contains(plain($0)) }
        if exact.count == 1 { return exact[0] }
        let suffixed = names.filter { name in forms.contains { plain(name).hasSuffix($0) && $0.count >= 3 } }
        return exact.isEmpty && suffixed.count == 1 ? suffixed[0] : nil
    }

    /// A record's name for the person: its name, title, label or slug.
    static func label(of record: StudioJSON) -> String {
        for key in ["name", "title", "label", "slug"] {
            if let text = record[key]?.stringValue, !text.isEmpty { return String(text.prefix(40)) }
        }
        return ""
    }

    /// The order in which entities are refilled: an entity after the entities it points at, so its new records can point at
    /// their new ids; entities that point at each other come last.
    static func refillOrder(_ names: [String], spec: StudioEnvironmentSpec) -> [[String]] {
        let wanted = Set(names)
        var needs: [String: Set<String>] = [:]
        for name in names {
            guard let entity = spec.entity(name) else { needs[name] = []; continue }
            needs[name] = Set(entity.fields.compactMap { referencedEntity($0, of: entity, in: spec) }.filter { $0 != name && wanted.contains($0) })
        }
        var levels: [[String]] = []
        var placed = Set<String>()
        var rest = names.filter { needs[$0] != nil }
        rest = rest.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        while !rest.isEmpty {
            let ready = rest.filter { (needs[$0] ?? []).isSubset(of: placed) }
            let level = ready.isEmpty ? rest : ready
            levels.append(level)
            placed.formUnion(level)
            rest.removeAll { placed.contains($0) }
        }
        return levels
    }
}
