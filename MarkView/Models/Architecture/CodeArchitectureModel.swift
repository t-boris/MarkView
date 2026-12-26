import Foundation

/// Separate from the document-oriented Logical view: inferred by reading code,
/// with nested responsibilities and a source citation for each component.
struct CodeArchitectureModel: Codable {
    struct Component: Codable {
        var id: String
        var name: String
        var purpose: String
        var parent: String
        var layer: String
        var paths: [String]
        var evidence: String
        /// Only these exact indexed symbols belong here when a source file is shared.
        var declarations: [String]? = nil
    }
    var name: String
    var purpose: String
    var components: [Component]
    struct Dependency: Codable {
        var source: String
        var target: String
        var label: String
        var evidence: String
    }
    var signature: String? = nil
    var projectionVersion: Int? = nil
    var analyzedAt: Date? = nil
    var dependencies: [Dependency]? = nil
}
