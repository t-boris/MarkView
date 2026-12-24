import Foundation
import XCTest
@testable import MarkView

/// The project, requests and stand-in preparer shared by the simulation and preparation checks.
let studioFixtureApp = "http://localhost:5173"

/// Projects and their tasks, with the rules that serve them and the signed-in user.
func studioProjectSpec() -> StudioEnvironmentSpec {
    func project(_ id: Int, _ name: String, _ status: String = "active") -> StudioJSON {
        .object(["id": .number(Double(id)), "name": .string(name), "status": .string(status)])
    }
    var spec = StudioEnvironmentSpec()
    spec.entities = [
        StudioEntity(name: "projects", fields: [StudioField(name: "name", type: "string", required: true),
                                                 StudioField(name: "status", type: "string", required: true, enumValues: ["active", "archived"])]),
        StudioEntity(name: "tasks", fields: [StudioField(name: "title", type: "string", required: true),
                                              StudioField(name: "projectId", type: "integer", required: true, references: "projects")]),
    ]
    spec.seed = [
        "projects": [project(1, "Apollo"), project(2, "Gemini"), project(3, "Mercury", "archived")],
        "tasks": [.object(["id": .number(10), "title": .string("Design"), "projectId": .number(1)]),
                  .object(["id": .number(11), "title": .string("Build"), "projectId": .number(1)])],
    ]
    spec.rules = [
        StudioRule(id: "list-projects", method: "GET", path: "/api/projects", operation: .list, entity: "projects", filters: ["status"]),
        StudioRule(id: "get-project", method: "GET", path: "/api/projects/:id", operation: .get, entity: "projects",
                   include: [StudioInclude(field: "tasks", entity: "tasks", foreignKey: "projectId")]),
        StudioRule(id: "create-project", method: "POST", path: "/api/projects", operation: .create, entity: "projects"),
        StudioRule(id: "rename-project", method: "PATCH", path: "/api/projects/:id", operation: .update, entity: "projects"),
        StudioRule(id: "delete-project", method: "DELETE", path: "/api/projects/:id", operation: .delete, entity: "projects"),
        StudioRule(id: "me", method: "GET", path: "/api/me", operation: .session),
    ]
    return spec
}

func studioResponse(_ outcome: StudioSimOutcome) -> (Int, StudioJSON?) {
    guard case .respond(let response, _) = outcome else { return (-1, nil) }
    return (response.status, response.body.flatMap { StudioJSON(text: $0) })
}

/// Requests of the fixture application, numbered so that each has its own id.
struct StudioRequestFactory {
    private var requestCounter = 0

    mutating func request(_ method: String, _ path: String, body: String? = nil, headers: [String: String] = [:], id: String? = nil) -> StudioHTTPRequest {
        requestCounter += 1
        return StudioHTTPRequest(method: method, url: URL(string: studioFixtureApp + path)!, headers: headers, body: body, requestId: id ?? "r\(requestCounter)")
    }
}

func studioLabelsContext(_ contract: String) -> StudioPreparationContext {
    StudioPreparationContext(contract: contract, method: "GET", url: studioFixtureApp + "/api/labels", headers: [:], body: nil, attempt: 1, problems: [])
}

let studioLabelsProposal: @Sendable (StudioPreparationContext) -> StudioProposal = { _ in
    var p = StudioProposal()
    p.entities = [StudioEntity(name: "labels", fields: [StudioField(name: "name", type: "string", required: true)])]
    p.records = ["labels": [.object(["id": .number(1), "name": .string("urgent")])]]
    p.rules = [StudioRule(id: "list-labels", method: "GET", path: "/api/labels", operation: .list, entity: "labels")]
    return p
}

final class StubPreparer: StudioRulePreparing, @unchecked Sendable {
    let lock = NSLock()
    var calls = 0
    let delay: UInt64
    let make: @Sendable (StudioPreparationContext) -> StudioProposal
    init(delay: UInt64 = 50_000_000, make: @escaping @Sendable (StudioPreparationContext) -> StudioProposal) { self.delay = delay; self.make = make }
    func prepare(_ context: StudioPreparationContext) async throws -> StudioProposal {
        lock.withLock { calls += 1 }
        try await Task.sleep(nanoseconds: delay)
        return make(context)
    }
}
