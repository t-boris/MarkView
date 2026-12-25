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
    /// A scenario the analysis chose from the entry points for an automatic trace.
    struct Scenario: Codable, Equatable {
        var title: String
        var question: String
        /// Project-relative source file or directory where the scenario starts.
        var scope: String
    }
    var signature: String? = nil
    var projectionVersion: Int? = nil
    var analyzedAt: Date? = nil
    var dependencies: [Dependency]? = nil
    /// Accepted by `CodeArchitecture.withAcceptedScenarios`; nil for models saved before
    /// scenarios existed.
    var scenarios: [Scenario]? = nil
    /// Why suggested scenarios were dropped, or that too few were suggested.
    var scenarioNotes: [String]? = nil
    /// Root signature of the Modules view when the automatic run last traced `scenarios`,
    /// whether or not any trace succeeded; nil before the first automatic trace. A run
    /// whose traces all failed is not repeated until the source changes or Refresh runs.
    var tracedSignature: String? = nil
    /// Why automatic scenarios could not be traced in that run; the coverage report repeats them.
    var traceNotes: [String]? = nil
}
