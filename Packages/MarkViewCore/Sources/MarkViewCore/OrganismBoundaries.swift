import Foundation

/// A rules document belongs to one source identity. Both production and all-files views
/// of the working tree edit the same project rules. No historical lookup falls back to it.
public struct OrganismBoundaryRules: Codable, Equatable, Sendable {
    public struct Rule: Codable, Equatable, Sendable {
        public let id: String
        public let kind: Edit.Kind
        public var target: String
        public var members: [String]
        public let name: String
        public var shared: Bool
    }

    public let snapshotId: String
    public private(set) var rules: [Rule]

    public init(snapshotId: String, rules: [Rule] = []) {
        self.snapshotId = snapshotId
        self.rules = rules
    }

    public static func key(for model: OrganismProgramModel) -> String {
        model.sourceKind == .liveWorkspace ? OrganismSnapshotIdentity.liveWorkspaceId() : model.snapshotId
    }

    public struct Edit: Equatable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case rename, split, merge, move, share, remove, repair
        }
        public let kind: Kind
        public let source: String
        public let target: String
        public let name: String
        public let members: [String]
        public let ruleId: String

        public init(kind: Kind, source: String = "", target: String = "", name: String = "",
                    members: [String] = [], ruleId: String = "") {
            self.kind = kind
            self.source = source
            self.target = target
            self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            self.members = members
            self.ruleId = ruleId
        }
    }

    public enum Problem: LocalizedError {
        case stale, invalid, conflict
        public var errorDescription: String? {
            switch self {
            case .stale: return "The source or project rules changed. Reload the snapshot and preview again."
            case .invalid: return "Select a valid boundary, name and members for this change."
            case .conflict: return "That member or name already has a rule. Review the existing rule first."
            }
        }
    }

    /// Materialize the selection at preview time. A merge never becomes a wildcard
    /// that absorbs modules added to the same folder on a later rebuild.
    public func editing(_ edit: Edit, in model: OrganismProgramModel) throws -> Self {
        guard let state = model.boundaries, state.document == self,
              let groups = model.anatomy?.organGroups else { throw Problem.stale }
        var result = self
        if edit.kind == .remove || edit.kind == .repair {
            guard let index = rules.firstIndex(where: { $0.id == edit.ruleId }) else { throw Problem.stale }
            if edit.kind == .remove {
                result.rules.remove(at: index)
            } else {
                guard let review = state.reviews.first(where: {
                    $0.ruleId == edit.ruleId && $0.reference == edit.source
                }) else { throw Problem.stale }
                if review.isTarget {
                    guard let group = groups.first(where: { $0.id == edit.target }) else { throw Problem.invalid }
                    if rules[index].kind == .rename && rules.contains(where: { $0.kind == .rename && $0.target == edit.target }) {
                        throw Problem.conflict
                    }
                    result.rules[index].target = group.id
                    result.rules[index].shared = group.shared == true
                } else {
                    let isFunction = edit.source.hasPrefix("fn:")
                    guard isFunction ? model.functions.contains(where: { $0.id == edit.target }) :
                        model.modules.contains(where: { $0.id == edit.target }) else { throw Problem.invalid }
                    guard !rules.contains(where: { $0.members.contains(edit.target) }) else { throw Problem.conflict }
                    result.rules[index].members = rules[index].members.map { $0 == edit.source ? edit.target : $0 }
                }
            }
            return result
        }

        guard let source = groups.first(where: { $0.id == edit.source }) else { throw Problem.stale }
        let newGroup = edit.kind == .split || edit.kind == .share
        if newGroup || edit.kind == .rename {
            guard !edit.name.isEmpty, edit.name.count <= 100,
                  edit.name.rangeOfCharacter(from: .controlCharacters) == nil else { throw Problem.invalid }
        }
        let id = UUID().uuidString
        if edit.kind == .rename {
            guard edit.name != source.name else { throw Problem.invalid }
            result.rules.removeAll { $0.kind == .rename && $0.target == source.id }
            result.rules.append(Rule(id: id, kind: .rename, target: source.id, members: [], name: edit.name, shared: false))
            return result
        }

        let members = edit.kind == .merge ? source.moduleIds + (source.functionIds ?? []) : edit.members
        let selected = Set(members)
        let modules = Set(source.moduleIds)
        var allowed = modules
        if edit.kind == .move || edit.kind == .merge {
            let pinned = Set(groups.flatMap { $0.functionIds ?? [] })
            allowed.formUnion(source.functionIds ?? [])
            allowed.formUnion(model.functions.lazy.filter { modules.contains($0.moduleId) && !pinned.contains($0.id) }.map(\.id))
        }
        guard !selected.isEmpty, selected.count == members.count, selected.isSubset(of: allowed),
              edit.kind != .split || selected.count < modules.count else { throw Problem.invalid }
        let destination = groups.first { $0.id == edit.target && $0.id != source.id }
        guard newGroup || destination != nil else { throw Problem.invalid }
        let target = newGroup ? "project:" + id : edit.target
        // A later move to a custom group must survive removal of its founding assignment.
        let original = rules.first { $0.target == target && $0.kind != .rename }
        let name = newGroup ? edit.name : original?.name ?? destination?.name ?? ""
        let shared = newGroup ? edit.kind == .share : destination?.shared == true
        // An organ needs a physical module for its shell. Merge transfers both
        // its modules and its explicit cells, including ones from other files.
        if modules.isSubset(of: selected), !Set(source.functionIds ?? []).isSubset(of: selected) {
            throw Problem.invalid
        }
        for index in result.rules.indices {
            result.rules[index].members.removeAll { selected.contains($0) }
        }
        result.rules.removeAll { $0.kind != .rename && $0.members.isEmpty }
        result.rules.append(Rule(id: id, kind: edit.kind, target: target,
                                 members: members.sorted(), name: name, shared: shared))
        return result
    }
}

public struct OrganismBoundaries: Codable, Equatable, Sendable {
    public struct Review: Codable, Equatable, Sendable {
        public let ruleId: String
        public let reference: String
        public let isTarget: Bool
        public let candidates: [String]
    }

    public let token: String
    public let document: OrganismBoundaryRules
    public let reviews: [Review]
    public let inferredHomes: [String: String]
    public let assignedMembers: Set<String>

    /// Recompute from source facts even when the input is an earlier preview. Only exact
    /// identities participate. Similar leaf names are shown solely for manual review.
    public static func resolving(
        _ document: OrganismBoundaryRules, on input: OrganismSnapshotArtifact
    ) throws -> OrganismSnapshotArtifact {
        let model = input.model
        guard var anatomy = model.anatomy, document.snapshotId == OrganismBoundaryRules.key(for: model) else {
            throw OrganismBoundaryRules.Problem.stale
        }
        let inferred = OrganismOrganGrouping.group(modules: model.modules, files: model.files)
        let functions = Dictionary(uniqueKeysWithValues: model.functions.map { ($0.id, $0) })
        var pinned: [String: [String]] = [:]
        var byID = Dictionary(uniqueKeysWithValues: inferred.map { ($0.id, $0) })
        var homes: [String: String] = [:]
        var proposals: [String: String] = [:]
        for group in inferred {
            for id in group.moduleIds {
                homes[id] = group.id
                proposals[id] = group.name
            }
        }
        var reviews: [Review] = []
        var touched = Set<String>()
        var assigned = Set<String>()
        var names: [String: String] = [:]
        var ruleIDs = Set<String>()
        for rule in document.rules {
            guard UUID(uuidString: rule.id) != nil, !rule.target.isEmpty,
                  rule.kind != .repair, rule.kind != .remove,
                  (rule.kind == .rename) == rule.members.isEmpty else { throw OrganismBoundaryRules.Problem.invalid }
            guard ruleIDs.insert(rule.id).inserted else { throw OrganismBoundaryRules.Problem.conflict }
            if rule.kind != .rename && rule.target.hasPrefix("project:") && byID[rule.target] == nil {
                var group = OrganismOrganGroup(id: rule.target, name: rule.name, paths: [], moduleIds: [], loc: 0)
                group.shared = rule.shared
                byID[group.id] = group
            }
        }
        for rule in document.rules {
            if byID[rule.target] == nil {
                let matches = byID.values.filter { $0.name == rule.name }.map(\.id).sorted()
                reviews.append(Review(ruleId: rule.id, reference: rule.target, isTarget: true, candidates: matches))
                continue
            }
            if rule.kind == .rename {
                guard names[rule.target] == nil else { throw OrganismBoundaryRules.Problem.conflict }
                names[rule.target] = rule.name
                touched.insert(rule.target)
            }
            for id in rule.members {
                guard assigned.insert(id).inserted else { throw OrganismBoundaryRules.Problem.conflict }
                if id.hasPrefix("fn:") {
                    guard let fn = functions[id] else {
                        let name = id.split(separator: "|").last
                        let matches = functions.keys.filter { $0.split(separator: "|").last == name }.sorted()
                        reviews.append(Review(ruleId: rule.id, reference: id, isTarget: false, candidates: matches))
                        continue
                    }
                    pinned[rule.target, default: []].append(id)
                    proposals[id] = proposals[fn.moduleId]
                    continue
                }
                guard let from = homes[id] else {
                    let leaf = id.dropFirst(4).split(separator: "/").last
                    let matches = homes.keys.filter { $0.dropFirst(4).split(separator: "/").last == leaf }.sorted()
                    reviews.append(Review(ruleId: rule.id, reference: id, isTarget: false, candidates: matches))
                    continue
                }
                touched.formUnion([from, rule.target])
                homes[id] = rule.target
            }
        }
        let files = Dictionary(grouping: model.files, by: \.moduleId)
        let members = Dictionary(grouping: model.modules) { homes[$0.id] ?? "" }
        for (key, ids) in pinned {
            guard members[key] != nil else {
                for rule in document.rules where rule.target == key && !rule.members.isEmpty {
                    reviews.append(Review(ruleId: rule.id, reference: key, isTarget: true, candidates: []))
                }
                continue
            }
            touched.insert(key)
            for id in ids {
                if let fn = functions[id], let from = homes[fn.moduleId] { touched.insert(from) }
                homes[id] = key
            }
        }
        var groups: [OrganismOrganGroup] = []
        for key in members.keys.sorted() {
            guard var group = byID[key], let modules = members[key] else { throw OrganismBoundaryRules.Problem.invalid }
            group.name = names[key] ?? group.name
            group.projectDefined = touched.contains(key)
            group.moduleIds = modules.map(\.id).sorted()
            group.functionIds = pinned[key]?.sorted()
            if group.projectDefined == true {
                group.paths = modules.map(\.modulePath).sorted()
                group.loc = modules.reduce(0) { $0 + $1.loc }
            }
            for id in group.moduleIds { anatomy.organs[id]?.groupId = key }
            groups.append(group)
        }
        // Every organ that gained or lost a member is project-defined, so no other organ's entry points changed.
        let entries = OrganismOrganGrouping.entryPoints(of: groups, modules: model.modules)
        for index in groups.indices where groups[index].projectDefined == true {
            groups[index].evidence = OrganismOrganGrouping.evidence(
                entryPoints: entries[groups[index].id] ?? [],
                files: groups[index].moduleIds.flatMap { files[$0] ?? [] }
            )
        }
        var result = input
        let reposition = anatomy.organGroups?.map(\.moduleIds) != groups.map(\.moduleIds)
        anatomy.organGroups = groups
        if reposition {
            let placed = OrganismAnatomyLayout.layoutAnatomy(model: model, anatomy: anatomy)
            anatomy = placed.anatomy
            result.layout = placed.layout
            result.layout.camera = input.layout.camera
        } else {
            anatomy.organGroups = OrganismOrganGrouping.measure(groups, modulePositions: input.layout.modulePositions)
        }
        result.model.anatomy = anatomy
        result.model.boundaries = Self(token: UUID().uuidString, document: document, reviews: reviews,
                                       inferredHomes: proposals, assignedMembers: assigned.intersection(homes.keys))
        return result
    }
}
