import Foundation

// MARK: - The proposal

extension AuditLayers {
    private static let domainWords: Set<String> = ["domain", "model", "models", "entity", "entities", "core", "common", "shared", "types",
                                                   "util", "utils", "helpers"]
    private static let interfaceWords: Set<String> = ["ui", "view", "views", "component", "components", "page", "pages", "screen", "screens",
                                                      "widget", "widgets", "presentation", "frontend"]
    private static let infrastructureWords: Set<String> = ["infrastructure", "infra", "storage", "network", "networking", "api", "db",
                                                           "database", "persistence", "repository", "repositories", "bridge", "client",
                                                           "clients", "adapter", "adapters", "gateway", "gateways"]

    /// A layering to start from (REQ-004): the project's folders (three levels deep) sorted into Domain, Application,
    /// Infrastructure and UI by their names, and where the name says nothing, by what their files import. Folders of one
    /// parent that land in the same layer are named by the parent. The person accepts or edits it.
    public static func propose(files: [AuditFile], dependencies: AuditDependencies) -> AuditRules {
        let folders = FolderFacts(files: files, dependencies: dependencies)
        var tierOf: [String: Int] = [:]
        for folder in folders.fileCount.keys where !folder.isEmpty { tierOf[folder] = tier(of: folder, in: folders) }
        mergeIntoParents(&tierOf)
        let names = ["Domain", "Application", "Infrastructure", "UI"]
        let layers = names.enumerated().compactMap { tier, name -> AuditLayer? in
            let paths = tierOf.filter { $0.value == tier }.keys.sorted().map { $0 + "/**" }
            return paths.isEmpty ? nil : AuditLayer(name: name, paths: paths, pure: tier == 0 ? true : nil)
        }
        return AuditRules(layers: layers.isEmpty ? [AuditLayer(name: "Application", paths: ["**"])] : layers)
    }

    /// What is known about each folder of production source files.
    private struct FolderFacts {
        var fileCount: [String: Int] = [:]
        /// Files of the folder that use a UI framework.
        var interfaceFiles: [String: Set<String>] = [:]
        /// Files of the folder that use a storage, network or process framework.
        var outsideFiles: [String: Set<String>] = [:]
        var dependsOnOthers: Set<String> = []

        init(files: [AuditFile], dependencies: AuditDependencies) {
            func folder(of path: String) -> String { path.split(separator: "/").dropLast().prefix(3).joined(separator: "/") }
            let production = files.filter { !$0.isTest && AuditLayers.family(of: $0.path) != nil }
            let folderOf = Dictionary(uniqueKeysWithValues: production.map { ($0.path, folder(of: $0.path)) })
            for folder in folderOf.values { fileCount[folder, default: 0] += 1 }
            for use in dependencies.frameworks {
                guard let folder = folderOf[use.path] else { continue }
                if use.kind == "UI" { interfaceFiles[folder, default: []].insert(use.path) } else { outsideFiles[folder, default: []].insert(use.path) }
            }
            for use in dependencies.uses {
                if let from = folderOf[use.path], let to = folderOf[use.target], from != to { dependsOnOthers.insert(from) }
            }
        }
    }

    /// 0 Domain, 1 Application, 2 Infrastructure, 3 UI.
    private static func tier(of folder: String, in folders: FolderFacts) -> Int {
        let words = folder.lowercased().split(separator: "/").map(String.init)
        // `Views/Shared` is UI: a UI folder anywhere above decides.
        if !interfaceWords.isDisjoint(with: words) { return 3 }
        if let last = words.last, domainWords.contains(last) { return 0 }
        if !infrastructureWords.isDisjoint(with: words) { return 2 }
        let count = folders.fileCount[folder] ?? 1
        if (folders.interfaceFiles[folder]?.count ?? 0) * 10 >= count * 3 { return 3 }
        if (folders.outsideFiles[folder]?.count ?? 0) * 10 >= count * 3 { return 2 }
        // Nothing says what it is: a folder the others build on is inner, one that builds on others is application code.
        return folders.dependsOnOthers.contains(folder) ? 1 : 0
    }

    /// Several folders of one parent in the same layer are the parent; a parent with files of its own stays as it is.
    private static func mergeIntoParents(_ tierOf: inout [String: Int]) {
        var merged = true
        while merged {
            merged = false
            let nested = tierOf.keys.filter { $0.contains("/") }
            let byParent = Dictionary(grouping: nested) { $0.split(separator: "/").dropLast().joined(separator: "/") }
            for (parent, children) in byParent where children.count > 1 {
                let tiers = Set(children.compactMap { tierOf[$0] } + [tierOf[parent]].compactMap { $0 })
                guard tiers.count == 1, let tier = tiers.first else { continue }
                for child in children { tierOf[child] = nil }
                tierOf[parent] = tier
                merged = true
            }
        }
    }
}
