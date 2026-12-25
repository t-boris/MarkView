import Foundation

/// One proposed source component, with exact membership in current runs and legacy folder membership in saved runs.
public struct AuditComponent: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    /// The folders whose files belong to the component, project-relative; "" is the project's root.
    public let folders: [String]
    public let filePaths: [String]?
    public let evidence: [OrganismSourceLocation]?

    /// A component as inferred or as read back from a saved run.
    public init(id: String, name: String, folders: [String]) {
        self.id = id
        self.name = name
        self.folders = folders
        filePaths = nil
        evidence = nil
    }

    init(id: String, name: String, paths: [String], evidence: [OrganismSourceLocation]) {
        self.id = id
        self.name = name
        filePaths = paths
        folders = Set(paths.map { ($0 as NSString).deletingLastPathComponent }).sorted()
        self.evidence = evidence
    }
}

/// How the audit finds a project's components and which one a file belongs to.
public enum AuditComponents {
    /// Source declarations and references supply membership. Every other file has unresolved ownership.
    public static func infer(texts: [String: String]) -> [AuditComponent] {
        from(SourceCodeIndex.analyze(texts: texts).groups, paths: texts.keys)
    }

    static func from(_ groups: [IndexedSourceGroup], paths: some Sequence<String>) -> [AuditComponent] {
        var found = groups.map { AuditComponent(id: $0.id, name: $0.name, paths: $0.paths, evidence: $0.evidence) }
        let unknown = Set(paths).subtracting(groups.flatMap(\.paths))
        if !unknown.isEmpty { found.append(.init(id: "unassigned", name: "Unassigned code", paths: unknown.sorted(), evidence: [])) }
        return found.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    /// Finds the component of each path: the one that owns the deepest folder above the file.
    public struct Index: Sendable {
        private let owners: [String: String]
        private let fileOwners: [String: String]
        private let byID: [String: AuditComponent]
        public let components: [AuditComponent]

        /// Indexes the folders; a folder two components claim goes to the first of them.
        public init(_ components: [AuditComponent]) {
            self.components = components
            byID = Dictionary(components.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var owners: [String: String] = [:]
            var files: [String: String] = [:]
            for component in components {
                if let paths = component.filePaths {
                    for path in paths where files[path] == nil { files[path] = component.id }
                } else {
                    for folder in component.folders where owners[folder] == nil { owners[folder] = component.id }
                }
            }
            self.owners = owners
            fileOwners = files
        }

        /// The id of the component a file belongs to, or nil when no component covers it.
        public func component(of path: String) -> String? {
            if let owner = fileOwners[path] { return owner }
            var folder = (path as NSString).deletingLastPathComponent
            while true {
                if let owner = owners[folder] { return owner }
                if folder.isEmpty { return nil }
                folder = (folder as NSString).deletingLastPathComponent
            }
        }

        /// Source sites supporting the component's name or membership.
        public func evidence(of id: String) -> [OrganismSourceLocation] {
            byID[id]?.evidence ?? []
        }

        /// The component's name, or "No component" for an unknown or missing id.
        public func name(of id: String?) -> String {
            id.flatMap { byID[$0]?.name } ?? "No component"
        }
    }
}
