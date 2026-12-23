import Foundation

/// What a map is made for: the application folder, its origin and the simulated connections of its server.
struct StudioMapContext: Equatable, Sendable {
    /// Relative to the project root ("" for the root).
    var appFolder: String
    var appOrigin: String?
    /// The development server's simulated connections (REQ-007): their addresses are the services' addresses.
    var connections: [StudioServerConnection]
    /// An Electron renderer: its preload bridge is part of the API (REQ-016).
    var electron = false

    var connectionLines: [String] {
        connections.map { "\($0.variable) → \($0.origin)\($0.basePath)" + ($0.foundIn.isEmpty ? "" : " (read at \($0.foundIn))") }
    }
}

/// One call to the assistant for the map.
struct StudioMapRequest: Equatable, Sendable {
    var prompt: String
    var timeout: TimeInterval
    /// `ui-studio:map`, `ui-studio:map-group` or `ui-studio:map-refill`, as the AI call log shows it.
    var label: String
}

/// New seed records for one entity, as the assistant answered them (not validated yet).
struct StudioMapRefill: Equatable, Sendable {
    var records: [StudioJSON]
    var assumptions: [String]
}

/// The assistant of the map: the app's implementation asks the project's CLI read-only (`StudioCLIMapAssistant`); tests use
/// stand-ins. Answers are parsed here and validated by the mapper before anything is registered.
protocol StudioMapAssistant: Sendable {
    func inventory(_ request: StudioMapRequest) async throws -> StudioMapInventory
    func prepareGroup(_ request: StudioMapRequest) async throws -> StudioProposal
    func refill(_ request: StudioMapRequest) async throws -> StudioMapRefill
}

/// An answer that does not have the shape of its schema.
struct StudioMapUnreadable: LocalizedError {
    var what: String
    var errorDescription: String? { "The assistant's answer was not \(what)." }
}

/// A group's preparation for the queue: its prompt is written when an attempt starts, from the environment as it is then
/// (other groups may have registered entities meanwhile) and with the previous attempt's problems.
struct StudioMapGroupPreparer: StudioRulePreparing {
    let assistant: StudioMapAssistant
    let timeout: TimeInterval
    let prompt: @Sendable (_ problems: [String]) async -> String

    func prepare(_ context: StudioPreparationContext) async throws -> StudioProposal {
        let text = await prompt(context.problems)
        return try await assistant.prepareGroup(StudioMapRequest(prompt: text, timeout: timeout, label: "ui-studio:map-group"))
    }
}
