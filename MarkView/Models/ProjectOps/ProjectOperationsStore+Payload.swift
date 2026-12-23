import Foundation

extension ProjectOperationsStore {
    func payloadJSON() -> String {
        struct State: Encodable {
            var state: String
            var exitCode: Int32?
            var ended: Date?
            var definitionNotice: String?
        }
        struct Payload: Encodable {
            var operations: [ProjectOperation]
            var primary: [String]
            var states: [String: State]
            var unavailable: [String: String]
            var error: String?
            var hasFile: Bool
            var discoveryPhase: String?
            var discoveryReport: ProjectOperationDiscoveryReport?
            var sourcesChanged: Bool
            var message: String?
            var readOnly: Bool
        }
        var states: [String: State] = [:]
        for (id, record) in lastRuns {
            states[id] = State(state: record.state, exitCode: record.exitCode, ended: record.ended, definitionNotice: nil)
        }
        for (id, run) in runs {
            states[id] = State(state: run.state, exitCode: run.exitCode, ended: run.ended,
                               definitionNotice: run.definitionNotice)
        }
        var unavailable: [String: String] = [:]
        for operation in operations {
            unavailable[operation.id] = unavailability(for: operation)
        }
        let payload = Payload(operations: operations, primary: primaryOperations.map(\.id),
                              states: states, unavailable: unavailable,
                              error: fileError, hasFile: hasFile, discoveryPhase: discoveryPhase,
                              discoveryReport: discoveryReport, sourcesChanged: sourcesChanged, message: message,
                              readOnly: readOnly)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(payload)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}
