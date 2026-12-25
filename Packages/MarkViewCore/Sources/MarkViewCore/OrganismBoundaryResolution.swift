import Foundation

/// Applies boundary rules, one at a time, over the grouping inferred from the source.
struct OrganismBoundaryResolution {
    private let model: OrganismProgramModel
    private let functions: [String: OrganismFunction]
    private var groupsByID: [String: OrganismOrganGroup]
    private let splitModules: Set<String>
    private let splitFileIdsByGroup: [String: [String]]
    /// The group each module, and each pinned function, belongs to.
    private(set) var homes: [String: String] = [:]
    /// The inferred group name of each module and pinned function.
    private(set) var proposals: [String: String] = [:]
    private(set) var reviews: [OrganismBoundaries.Review] = []
    private(set) var assigned = Set<String>()
    private var pinned: [String: [String]] = [:]
    private var touched = Set<String>()
    private var names: [String: String] = [:]

    init(model: OrganismProgramModel) {
        self.model = model
        let inferred = OrganismOrganGrouping.group(model: model)
        functions = Dictionary(uniqueKeysWithValues: model.functions.map { ($0.id, $0) })
        groupsByID = Dictionary(uniqueKeysWithValues: inferred.map { ($0.id, $0) })
        var unanimous = Set<String>()
        for group in inferred {
            for id in group.moduleIds {
                unanimous.insert(id)
                homes[id] = group.id
                proposals[id] = group.name
            }
        }
        let split = Set(model.modules.map(\.id)).subtracting(unanimous)
        splitModules = split
        if split.isEmpty {
            splitFileIdsByGroup = [:]
        } else {
            let filesById = Dictionary(uniqueKeysWithValues: model.files.map { ($0.id, $0) })
            var map: [String: [String]] = [:]
            for group in inferred {
                let ids = (group.fileIds ?? []).filter { fid in
                    guard let file = filesById[fid] else { return false }
                    return split.contains(file.moduleId)
                }
                if !ids.isEmpty { map[group.id] = ids }
            }
            splitFileIdsByGroup = map
        }
    }

    /// Rejects a malformed document and creates the groups the project defines itself.
    mutating func declare(_ rules: [OrganismBoundaryRules.Rule]) throws {
        var ruleIDs = Set<String>()
        for rule in rules {
            guard UUID(uuidString: rule.id) != nil, !rule.target.isEmpty,
                  rule.kind != .repair, rule.kind != .remove,
                  (rule.kind == .rename) == rule.members.isEmpty else { throw OrganismBoundaryRules.Problem.invalid }
            guard ruleIDs.insert(rule.id).inserted else { throw OrganismBoundaryRules.Problem.conflict }
            if rule.kind != .rename && rule.target.hasPrefix("project:") && groupsByID[rule.target] == nil {
                var group = OrganismOrganGroup(id: rule.target, name: rule.name, paths: [], moduleIds: [], loc: 0)
                group.shared = rule.shared
                groupsByID[group.id] = group
            }
        }
    }

    mutating func apply(_ rule: OrganismBoundaryRules.Rule) throws {
        if groupsByID[rule.target] == nil {
            let matches = groupsByID.values.filter { $0.name == rule.name }.map(\.id).sorted()
            review(rule, reference: rule.target, isTarget: true, candidates: matches)
            return
        }
        if rule.kind == .rename {
            guard names[rule.target] == nil else { throw OrganismBoundaryRules.Problem.conflict }
            names[rule.target] = rule.name
            touched.insert(rule.target)
        }
        for id in rule.members {
            guard assigned.insert(id).inserted else { throw OrganismBoundaryRules.Problem.conflict }
            if id.hasPrefix("fn:") {
                pin(function: id, by: rule)
            } else {
                move(module: id, by: rule)
            }
        }
    }

    private mutating func review(
        _ rule: OrganismBoundaryRules.Rule, reference: String, isTarget: Bool, candidates: [String]
    ) {
        reviews.append(.init(ruleId: rule.id, reference: reference, isTarget: isTarget, candidates: candidates))
    }

    private mutating func pin(function id: String, by rule: OrganismBoundaryRules.Rule) {
        guard let fn = functions[id] else {
            let name = id.split(separator: "|").last
            let matches = functions.keys.filter { $0.split(separator: "|").last == name }.sorted()
            review(rule, reference: id, isTarget: false, candidates: matches)
            return
        }
        pinned[rule.target, default: []].append(id)
        proposals[id] = proposals[fn.moduleId]
    }

    private mutating func move(module id: String, by rule: OrganismBoundaryRules.Rule) {
        guard let from = homes[id] else {
            let leaf = id.dropFirst(4).split(separator: "/").last
            let matches = homes.keys.filter { $0.dropFirst(4).split(separator: "/").last == leaf }.sorted()
            review(rule, reference: id, isTarget: false, candidates: matches)
            return
        }
        touched.formUnion([from, rule.target])
        homes[id] = rule.target
    }

    /// The groups that result from the applied rules; each organ of `anatomy` is told its group.
    mutating func groups(
        rules: [OrganismBoundaryRules.Rule], anatomy: inout OrganismAnatomy
    ) throws -> [OrganismOrganGroup] {
        let unanimousModules = model.modules.filter { !splitModules.contains($0.id) }
        let members = Dictionary(grouping: unanimousModules) { homes[$0.id] ?? "" }
        let keys = Set(members.keys).union(splitFileIdsByGroup.keys).sorted()
        movePinnedFunctions(into: members, validKeys: Set(keys), rules: rules)
        var groups: [OrganismOrganGroup] = []
        for key in keys {
            let modules = members[key] ?? []
            let group = try resolvedGroup(key, modules: modules)
            for id in group.moduleIds { anatomy.organs[id]?.groupId = key }
            groups.append(group)
        }
        describeProjectGroups(&groups)
        return groups
    }

    private mutating func movePinnedFunctions(
        into members: [String: [OrganismModule]], validKeys: Set<String>, rules: [OrganismBoundaryRules.Rule]
    ) {
        for (key, ids) in pinned {
            guard validKeys.contains(key) else {
                for rule in rules where rule.target == key && !rule.members.isEmpty {
                    review(rule, reference: key, isTarget: true, candidates: [])
                }
                continue
            }
            touched.insert(key)
            for id in ids {
                if let fn = functions[id], let from = homes[fn.moduleId] { touched.insert(from) }
                homes[id] = key
            }
        }
    }

    private func resolvedGroup(_ key: String, modules: [OrganismModule]) throws -> OrganismOrganGroup {
        guard var group = groupsByID[key] else { throw OrganismBoundaryRules.Problem.invalid }
        group.name = names[key] ?? group.name
        group.projectDefined = touched.contains(key)
        group.moduleIds = modules.map(\.id).sorted()
        group.functionIds = pinned[key]?.sorted()
        if group.projectDefined == true {
            let splitIds = splitFileIdsByGroup[key] ?? []
            if splitModules.isEmpty {
                group.paths = modules.map(\.modulePath).sorted()
                group.loc = modules.reduce(0) { $0 + $1.loc }
            } else {
                let filesByModule = Dictionary(grouping: model.files, by: \.moduleId)
                let filesById = Dictionary(uniqueKeysWithValues: model.files.map { ($0.id, $0) })
                let ownedFiles = modules.flatMap { filesByModule[$0.id] ?? [] } + splitIds.compactMap { filesById[$0] }
                group.fileIds = ownedFiles.map(\.id).sorted()
                group.paths = ownedFiles.map(\.filePath).sorted()
                group.loc = ownedFiles.reduce(0) { $0 + $1.loc }
            }
        }
        return group
    }

    /// Every organ that gained or lost a member is project-defined, so no other organ's entry points changed.
    private func describeProjectGroups(_ groups: inout [OrganismOrganGroup]) {
        let filesByModule = Dictionary(grouping: model.files, by: \.moduleId)
        let filesById = Dictionary(uniqueKeysWithValues: model.files.map { ($0.id, $0) })
        let entries = OrganismOrganGrouping.entryPoints(of: groups, modules: model.modules, files: model.files)
        for index in groups.indices where groups[index].projectDefined == true {
            let groupFiles: [OrganismFile]
            if let fids = groups[index].fileIds {
                groupFiles = fids.compactMap { filesById[$0] }
            } else {
                groupFiles = groups[index].moduleIds.flatMap { filesByModule[$0] ?? [] }
            }
            groups[index].evidence = OrganismOrganGrouping.evidence(
                entryPoints: entries[groups[index].id] ?? [],
                files: groupFiles
            )
        }
    }
}
