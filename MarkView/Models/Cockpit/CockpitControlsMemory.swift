import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The switches of the plan the person last approved in a project. A new plan starts with them, so what a run may do is set
/// once for a project and not again at every start. A production deployment still asks for its own confirmation at each start.
enum CockpitControlsMemory {
    private static let store = SchemaVersionedStore<CockpitControls>()

    /// The remembered switches; nil before the first approved plan, and when the file cannot be read (the reason is logged).
    static func read(_ root: URL) -> CockpitControls? {
        let loaded = store.load(from: ProjectPaths.cockpitControlsFile(root))
        loaded.logProblem("CockpitControlsMemory")
        return loaded.value
    }

    static func write(_ controls: CockpitControls, root: URL) throws {
        let file = ProjectPaths.cockpitControlsFile(root)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try store.save(controls, to: file)
    }
}
