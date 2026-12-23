import CryptoKit
import XCTest
@testable import MarkViewCore

/// Systems, organs and the message bus of the Code Organism, on a small service repository that talks over NATS.
final class OrganismSystemsTests: XCTestCase {
    var files: [String: String] = [:]

    override func setUpWithError() throws {
        // SRC-003 is shared with the shipping editor test and can be opened as a project.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../Tests/Fixtures/OrganismOrders").standardizedFileURL
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path)
        where path.hasSuffix(".go") || path == "go.mod" {
            files[path] = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
    }

    func build() throws -> (model: OrganismProgramModel, anatomy: OrganismAnatomy, layout: OrganismLayoutSnapshot) {
        let base = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.liveWorkspaceId(),
            sourceKind: .liveWorkspace,
            gitRevision: String(repeating: "0", count: 40),
            files: files
        )
        let enriched = OrganismAnatomyAnalyzer.enrich(model: base, files: files)
        let arranged = OrganismAnatomyLayout.layoutAnatomy(model: enriched, anatomy: try XCTUnwrap(enriched.anatomy))
        return (enriched, arranged.anatomy, arranged.layout)
    }

    func execution() throws -> OrganismProgramModel {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../Tests/Fixtures/OrganismExecution").standardizedFileURL
        files.removeAll()
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path) where path.hasSuffix(".ts") || path.hasSuffix(".go") {
            files[path] = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
        return try build().model
    }

    func testSimulationBindingsRetainParameterOrderAndResponseDestinations() throws {
        let orders = try build().model
        let submit = try XCTUnwrap(orders.functions.first { $0.name == "submit" })
        let params = try XCTUnwrap(orders.anatomy?.sites?.scenario?.arguments?[submit.id])
        XCTAssertEqual(params.map(\.name), ["nc", "order"])
        XCTAssertEqual(params.map(\.type), ["Publisher", "types.Order"])
        let model = try execution()
        let source = try XCTUnwrap(model.anatomy?.sites?.scenario)
        let price = try XCTUnwrap(model.functions.first { $0.name == "price" })
        XCTAssertEqual(source.arguments?[price.id]?.first?.type, "QuoteRequest")
        let steps = try XCTUnwrap(source.bodies[price.id])
        XCTAssertEqual(steps.compactMap(\.binding), ["response", "quote"])
        XCTAssertFalse(steps.contains { $0.expression?.contains("quotes.example") == true })
        XCTAssertEqual(try JSONDecoder().decode(OrganismScenarioSource.self, from: JSONEncoder().encode(source)), source)
    }

    func testScenarioPredicatesRestoreOnlyTheConditionLiterals() throws {
        files = ["decision.go": """
            package service
            func Decide(status string) bool {
                if status == "approved" { // ignore this comment
                    return true
                }
                if "ø{}//" == status /* another comment */ { return false }
                return false
            }
            """, "client.ts": """
            async function client() {
                if (status === "open") { throw new Error("private") }
                await helper()
                return true
            }
            async function helper() {
                return true
            }
            """]
        let model = try build().model
        let sites = try XCTUnwrap(model.anatomy?.sites)
        let bodies = try XCTUnwrap(sites.scenario?.bodies)
        let decide = try XCTUnwrap(model.functions.first { $0.name == "Decide" })
        let conditions = try XCTUnwrap(bodies[decide.id]).filter { $0.kind == "Decision" }
        XCTAssertEqual(conditions.map(\.source.line), [3, 6])
        XCTAssertEqual(conditions.compactMap(\.expression), [#"status == "approved""#, #""ø{}//" == status"#])
        let client = try XCTUnwrap(model.functions.first { $0.name == "client" })
        let body = try XCTUnwrap(bodies[client.id])
        XCTAssertEqual(body.first?.expression, #"(status === "open")"#)
        XCTAssertFalse(body.contains { $0.expression?.contains("private") == true })
        let helper = try XCTUnwrap(model.functions.first { $0.name == "helper" })
        XCTAssertEqual(body.first { $0.source.line == 3 }?.target, helper.id)
        XCTAssertEqual(sites.behavior?.paths[client.id]?.filter { $0.source.line == 3 }.map(\.kind), ["Call", "Wait"])
    }

    func testScenarioRetainsBothGoHTTPBindingsOnInitialCallAndRetry() throws {
        files = ["client.go": """
            package service
            import "net/http"
            func Load(url string) int {
                resp, err := http.Get(url)
                if err != nil {
                    resp, err = http.Get(url)
                    if err != nil { return 0 }
                }
                return resp.StatusCode
            }
            """]
        let model = try build().model
        let sites = try XCTUnwrap(model.anatomy?.sites)
        let load = try XCTUnwrap(model.functions.first { $0.name == "Load" })
        let body = try XCTUnwrap(sites.scenario?.bodies[load.id])
        let calls = body.filter { $0.binding != nil }
        XCTAssertEqual(calls.compactMap(\.binding), ["resp, err", "resp, err"])
        XCTAssertEqual(calls.compactMap(\.expression), ["http.Get(url)", "http.Get(url)"])
        XCTAssertEqual(calls.map(\.source), sites.ports.filter { $0.mechanism == "HTTP" }.map(\.source))
        XCTAssertEqual(body.filter { $0.kind == "Decision" }.compactMap(\.expression), ["err != nil", "err != nil"])
    }

    func testScenarioSourcePreservesBranchRangesAndConservativeDispatchCandidates() throws {
        let model = try execution()
        let source = try XCTUnwrap(model.anatomy?.sites?.scenario)
        let price = try XCTUnwrap(model.functions.first { $0.name == "price" })
        let decisions = try XCTUnwrap(source.bodies[price.id])
        XCTAssertEqual(decisions.filter { $0.kind == "Decision" }.map(\.source.line), [10, 13, 16])
        XCTAssertEqual(decisions.filter { $0.kind == "End" }.map(\.source.line), [12, 15, 18])
        XCTAssertEqual(decisions.filter { $0.kind == "Decision" }.first?.expression, "(!validatePayload(input))")
        let check = try XCTUnwrap(model.functions.first { $0.name == "check" })
        XCTAssertEqual(source.bodies[check.id]?.first { $0.kind == "Else" }?.source.line, 6)

        let dispatch = try XCTUnwrap(model.functions.first { $0.name == "Run" })
        let call = try XCTUnwrap(source.bodies[dispatch.id]?.first { $0.dynamic == true })
        XCTAssertEqual(call.expression, "worker.Apply()")
        XCTAssertNil(call.target)
        let types = model.functions.filter { call.candidates?.contains($0.id) == true }.compactMap(\.enclosingType)
        XCTAssertEqual(Set(types), ["Local", "Remote"])
        XCTAssertEqual(call.source.line, 25)
    }

    func testExchangeGuardsBelongToOneHandlerAndNameBothSuccessors() throws {
        let model = try execution()
        let sites = try XCTUnwrap(model.anatomy?.sites)
        let price = try XCTUnwrap(model.functions.first { $0.name == "price" })
        let checks = try XCTUnwrap(sites.checks)
        XCTAssertEqual(checks.map(\.kind), ["Shape validation", "Authentication", "Authorization"])
        XCTAssertEqual(Set(checks.compactMap(\.functionId)), [price.id])
        XCTAssertEqual(checks.map(\.source.line), [10, 13, 16])
        XCTAssertEqual(checks.map(\.rejection.source.line), [11, 14, 17])
        XCTAssertEqual(checks.map(\.rejection.role), ["HTTP 400", "HTTP 401", "HTTP 403"])
        XCTAssertEqual(checks.compactMap(\.continuation?.source.line), [13, 16, 19])
        let quote = sites.ports.filter { $0.source.filePath.hasSuffix("/quote.ts") }
        XCTAssertEqual(quote.compactMap(\.handler), ["price", "preview"])
        XCTAssertEqual(quote.first?.inputType, "QuoteRequest")
        let send = try XCTUnwrap(quote.first { $0.destination == "https://quotes.example/price" })
        XCTAssertEqual(send.inputType, "QuoteRequest")
        XCTAssertEqual(send.request, "JSON.stringify(input)")
        XCTAssertEqual(send.binding, "response")
        XCTAssertEqual(quote.first { $0.source.line == 20 }?.response, "JSON · quote: Quote")
        XCTAssertEqual(quote.first { $0.source.line == 21 }?.response, "JSON · quote")
        XCTAssertEqual(try JSONDecoder().decode(OrganismSystemSites.self, from: JSONEncoder().encode(sites)), sites)
    }

    func testBoundaryOperationsUseCodeAndOmitPrivateArguments() throws {
        var sites = try XCTUnwrap(execution().anatomy?.sites)
        let input = sites.ports.filter { $0.source.filePath.hasSuffix("/input.ts") }
        XCTAssertEqual(input.map(\.direction), ["inbound", "inbound", "outbound", "outbound"])
        XCTAssertEqual(input.map(\.mechanism), ["UI", "CLI", "Process", "Stream"])
        XCTAssertEqual(input.first?.handler, "refreshQuote")
        XCTAssertEqual(input[2].destination, "quote")
        XCTAssertEqual(sites.ports.first { $0.operation == "fs.watch" }?.handler, "reload")
        files = ["client.ts": """
            function launch() {
                // fetch("https://bad.invalid")
                const pretend = "if (!authenticate(input)) { return false }"
                const response = await fetch("https://quotes.example/get?private=value", {headers: {Authorization: "private"}})
            }
            """]
        sites = try XCTUnwrap(build().anatomy.sites)
        XCTAssertEqual(sites.ports.map(\.destination), ["https://quotes.example/get"])
        XCTAssertEqual(sites.checks, [])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(sites), as: UTF8.self).contains("private"))
    }

    func testOnlyDirectTerminatingPredicatesProvideGuardEvidence() throws {
        files = ["handlers.go": """
            package service
            func Handle(req Request) {
                if !auth.VerifyToken(req) { return }
                accept(req)
            }
            func Preview(req Request) {
                authenticate(req)
                accept(req)
            }
            func Fallthrough(req Request) {
                if !authorize(req) { logFailure() }
                accept(req)
            }
            func Conditional(req Request) {
                if req.Debug {
                    if !authorize(req) { return }
                }
                accept(req)
            }
            """, "Bridge.swift": """
            func register() {
                messages.on(Message.self) { item in
                    guard validatePayload(item) else { return }
                    accept(item)
                }
            }
            """]
        let checks = try XCTUnwrap(build().anatomy.sites?.checks)
        XCTAssertEqual(Set(checks.map(\.rule)), ["validatePayload", "auth.VerifyToken"])
        XCTAssertEqual(checks.count, 2)
        XCTAssertEqual(checks.first { $0.functionId == nil }?.entry.line, 2)
        XCTAssertEqual(checks.first { $0.functionId != nil }?.continuation?.role, "accept")
    }

    func testInlineHandlerKeepsItsOwnExitAndResponseRange() throws {
        files = ["app.ts": """
            app.post("/quote", async (input, res) => {
                if (!validatePayload(input)) { return res.status(400).json(error) }
                const reply = await fetch("https://quotes.example/quote")
                const value = await reply.json()
                return res.json(value)
            })
            app.get("/preview", (input, res) => {
                return res.json(input)
            })
            """]
        let sites = try XCTUnwrap(build().anatomy.sites)
        XCTAssertEqual(sites.ports.compactMap(\.handlerEndLine), [6, 9])
        XCTAssertEqual(sites.ports.compactMap(\.binding), ["reply", "reply"])
        XCTAssertEqual(sites.ports.compactMap(\.response), ["HTTP 400 · JSON", "JSON · value", "JSON · value", "JSON · input"])
        XCTAssertEqual(sites.checks?.map(\.entry.line), [1])
        XCTAssertEqual(sites.checks?.first?.continuation?.source.line, 3)
    }
}
