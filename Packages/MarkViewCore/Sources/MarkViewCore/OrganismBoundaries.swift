import Foundation

/// A rules document belongs to one source identity. Both production and all-files views
/// of the working tree edit the same project rules. No historical lookup falls back to it.
public struct OrganismBoundaryRules: Codable, Equatable, Sendable {
    /// One saved change to the inferred grouping: a rename, or members assigned to a boundary.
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

    /// An empty document means the grouping is exactly the inferred one.
    public init(snapshotId: String, rules: [Rule] = []) {
        self.snapshotId = snapshotId
        self.rules = rules
    }

    /// The source identity whose rules apply to `model`: the working tree's, or the snapshot's own.
    public static func key(for model: OrganismProgramModel) -> String {
        model.sourceKind == .liveWorkspace ? OrganismSnapshotIdentity.liveWorkspaceId() : model.snapshotId
    }

    /// A change a person asks for, before it is turned into rules.
    public struct Edit: Equatable, Sendable {
        /// What the change does to a boundary or to an existing rule.
        public enum Kind: String, Codable, Sendable {
            case rename, split, merge, move, share, remove, repair
        }
        public let kind: Kind
        public let source: String
        public let target: String
        public let name: String
        public let members: [String]
        public let ruleId: String

        /// A change to a boundary or to a selection of its members.
        public init(kind: Kind, source: String = "", target: String = "", name: String = "",
                    members: [String] = []) {
            self.kind = kind
            self.source = source
            self.target = target
            self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            self.members = members
            ruleId = ""
        }

        /// The removal or repair of an existing rule. A repair replaces the reference `source` with `target`.
        public init(kind: Kind, source: String = "", target: String = "", ruleId: String) {
            self.kind = kind
            self.source = source
            self.target = target
            name = ""
            members = []
            self.ruleId = ruleId
        }
    }

    /// Why a change or a saved rules document cannot be applied.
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
        if edit.kind == .remove { return try removing(edit.ruleId) }
        if edit.kind == .repair { return try repairing(edit, reviews: state.reviews, groups: groups, in: model) }

        guard let source = groups.first(where: { $0.id == edit.source }) else { throw Problem.stale }
        if [.split, .share, .rename].contains(edit.kind) { try Self.validate(name: edit.name) }
        if edit.kind == .rename { return try renaming(source, to: edit.name) }
        return try assigning(edit, from: source, among: groups, in: model)
    }

    private static func validate(name: String) throws {
        guard !name.isEmpty, name.count <= 100,
              name.rangeOfCharacter(from: .controlCharacters) == nil else { throw Problem.invalid }
    }

    private func index(ofRule ruleId: String) throws -> Int {
        guard let index = rules.firstIndex(where: { $0.id == ruleId }) else { throw Problem.stale }
        return index
    }

    private func removing(_ ruleId: String) throws -> Self {
        var result = self
        result.rules.remove(at: try index(ofRule: ruleId))
        return result
    }

    private func repairing(
        _ edit: Edit, reviews: [OrganismBoundaries.Review], groups: [OrganismOrganGroup], in model: OrganismProgramModel
    ) throws -> Self {
        let index = try self.index(ofRule: edit.ruleId)
        guard let review = reviews.first(where: {
            $0.ruleId == edit.ruleId && $0.reference == edit.source
        }) else { throw Problem.stale }
        if review.isTarget { return try retargeting(ruleAt: index, to: edit.target, among: groups) }
        return try replacingMember(ofRuleAt: index, edit: edit, in: model)
    }

    private func retargeting(ruleAt index: Int, to target: String, among groups: [OrganismOrganGroup]) throws -> Self {
        guard let group = groups.first(where: { $0.id == target }) else { throw Problem.invalid }
        if rules[index].kind == .rename && rules.contains(where: { $0.kind == .rename && $0.target == target }) {
            throw Problem.conflict
        }
        var result = self
        result.rules[index].target = group.id
        result.rules[index].shared = group.shared == true
        return result
    }

    private func replacingMember(ofRuleAt index: Int, edit: Edit, in model: OrganismProgramModel) throws -> Self {
        let exists = edit.source.hasPrefix("fn:")
            ? model.functions.contains(where: { $0.id == edit.target })
            : model.modules.contains(where: { $0.id == edit.target })
        guard exists else { throw Problem.invalid }
        guard !rules.contains(where: { $0.members.contains(edit.target) }) else { throw Problem.conflict }
        var result = self
        result.rules[index].members = rules[index].members.map { $0 == edit.source ? edit.target : $0 }
        return result
    }

    private func renaming(_ source: OrganismOrganGroup, to name: String) throws -> Self {
        guard name != source.name else { throw Problem.invalid }
        var result = self
        result.rules.removeAll { $0.kind == .rename && $0.target == source.id }
        result.rules.append(Rule(id: UUID().uuidString, kind: .rename, target: source.id, members: [],
                                 name: name, shared: false))
        return result
    }

    /// Split, merge, move and share: the selected members leave their rules and get one new assignment.
    private func assigning(
        _ edit: Edit, from source: OrganismOrganGroup, among groups: [OrganismOrganGroup], in model: OrganismProgramModel
    ) throws -> Self {
        let selected = try selection(edit, from: source, among: groups, in: model)
        let rule = try assignment(edit, of: selected.sorted(), from: source, among: groups)
        // An organ needs a physical module for its shell. Merge transfers both
        // its modules and its explicit cells, including ones from other files.
        if Set(source.moduleIds).isSubset(of: selected), !Set(source.functionIds ?? []).isSubset(of: selected) {
            throw Problem.invalid
        }
        var result = self
        for index in result.rules.indices {
            result.rules[index].members.removeAll { selected.contains($0) }
        }
        result.rules.removeAll { $0.kind != .rename && $0.members.isEmpty }
        result.rules.append(rule)
        return result
    }

    private func selection(
        _ edit: Edit, from source: OrganismOrganGroup, among groups: [OrganismOrganGroup], in model: OrganismProgramModel
    ) throws -> Set<String> {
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
        return selected
    }

    private func assignment(
        _ edit: Edit, of members: [String], from source: OrganismOrganGroup, among groups: [OrganismOrganGroup]
    ) throws -> Rule {
        let id = UUID().uuidString
        let newGroup = edit.kind == .split || edit.kind == .share
        let destination = groups.first { $0.id == edit.target && $0.id != source.id }
        guard newGroup || destination != nil else { throw Problem.invalid }
        let target = newGroup ? "project:" + id : edit.target
        // A later move to a custom group must survive removal of its founding assignment.
        let original = rules.first { $0.target == target && $0.kind != .rename }
        let name = newGroup ? edit.name : original?.name ?? destination?.name ?? ""
        let shared = newGroup ? edit.kind == .share : destination?.shared == true
        return Rule(id: id, kind: edit.kind, target: target, members: members, name: name, shared: shared)
    }
}

/// The project's boundary rules as applied to one snapshot, and what in them needs a person's review.
public struct OrganismBoundaries: Codable, Equatable, Sendable {
    /// A rule reference that no longer resolves, with the names it could stand for now.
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
        var resolution = OrganismBoundaryResolution(model: model)
        try resolution.declare(document.rules)
        for rule in document.rules {
            try resolution.apply(rule)
        }
        let groups = try resolution.groups(rules: document.rules, anatomy: &anatomy)

        var result = input
        let reposition = anatomy.organGroups?.map(\.moduleIds) != groups.map(\.moduleIds)
            || anatomy.organGroups?.map(\.fileIds) != groups.map(\.fileIds)
        anatomy.organGroups = groups
        if reposition {
            let placed = OrganismAnatomyLayout.layoutAnatomy(model: model, anatomy: anatomy)
            anatomy = placed.anatomy
            result.layout = placed.layout
            result.layout.camera = input.layout.camera
        } else {
            anatomy.organGroups = OrganismOrganGrouping.measure(
                groups,
                modulePositions: input.layout.modulePositions,
                filePositions: input.layout.filePositions,
                files: model.files
            )
        }
        result.model.anatomy = anatomy
        result.model.boundaries = Self(token: UUID().uuidString, document: document, reviews: resolution.reviews,
                                       inferredHomes: resolution.proposals,
                                       assignedMembers: resolution.assigned.intersection(resolution.homes.keys))
        return result
    }
}
