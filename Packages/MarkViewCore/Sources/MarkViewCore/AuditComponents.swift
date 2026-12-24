import Foundation

/// One logical component of a project: an organ as Code Organism groups them (the layers of one feature, a service, a
/// package), not a folder. The Audit shows and filters problems by these (REQ-013).
public struct AuditComponent: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    /// The folders whose files belong to the component, project-relative; "" is the project's root.
    public let folders: [String]

    /// A component as inferred or as read back from a saved run.
    public init(id: String, name: String, folders: [String]) {
        self.id = id
        self.name = name
        self.folders = folders
    }
}

/// How the audit finds a project's components and which one a file belongs to.
public enum AuditComponents {
    /// The components of a project, from the grouping Code Organism uses for its organs. Reads nothing but `texts`.
    public static func infer(texts: [String: String]) -> [AuditComponent] {
        let model = OrganismModelBuilder.buildFromFiles(snapshotId: OrganismSnapshotIdentity.liveWorkspaceId(), sourceKind: .liveWorkspace,
                                                        gitRevision: "", files: texts)
        let folders = Dictionary(model.modules.map { ($0.id, $0.modulePath == "." ? "" : $0.modulePath) }, uniquingKeysWith: { first, _ in first })
        return OrganismOrganGrouping.group(modules: model.modules, files: model.files).map { group in
            AuditComponent(id: group.id, name: group.name, folders: group.moduleIds.compactMap { folders[$0] }.sorted())
        }
        .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    /// Finds the component of each path: the one that owns the deepest folder above the file.
    public struct Index: Sendable {
        private let owners: [String: String]
        public let components: [AuditComponent]

        /// Indexes the folders; a folder two components claim goes to the first of them.
        public init(_ components: [AuditComponent]) {
            self.components = components
            var owners: [String: String] = [:]
            for component in components {
                for folder in component.folders where owners[folder] == nil { owners[folder] = component.id }
            }
            self.owners = owners
        }

        /// The id of the component a file belongs to, or nil when no component covers it.
        public func component(of path: String) -> String? {
            var folder = (path as NSString).deletingLastPathComponent
            while true {
                if let owner = owners[folder] { return owner }
                if folder.isEmpty { return nil }
                folder = (folder as NSString).deletingLastPathComponent
            }
        }

        /// The component's name, or "No component" for an unknown or missing id.
        public func name(of id: String?) -> String {
            components.first { $0.id == id }?.name ?? "No component"
        }
    }
}
