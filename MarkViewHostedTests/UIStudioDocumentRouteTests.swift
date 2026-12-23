import XCTest
@testable import MarkView

/// Document rules of the simulator, and the scan of a project's route handlers.
extension UIStudioLifetimeHostTests {
    @MainActor func testDocumentSimulation() {
        let checks = DocumentSimulationChecks()
        checks.validProposal()
        checks.readsAndWrites()
        checks.resets()
        checks.profiles()
        checks.preparedRules()
    }

    @MainActor func testRouteScanner() {
        let checks = RouteScannerChecks()
        defer { checks.cleanUp() }
        checks.writeFiles()
        checks.discovery()
        checks.requestHandlers()
        checks.inventory()
        checks.merging()
        checks.handlerHint()
    }
}

@MainActor
private final class DocumentSimulationChecks: StudioFailureChecking {
    let app = "http://localhost:5173"
    let ipc = "http://electron.ipc/desk/settings"
    var requestCounter = 0
    var dspec = StudioEnvironmentSpec()
    lazy var dsim: StudioSimulator = makeSimulator()

    private func answer(_ outcome: StudioSimOutcome) -> (Int, StudioJSON?) {
        guard case .respond(let response, _) = outcome else { return (-1, nil) }
        return (response.status, response.body.flatMap { StudioJSON(text: $0) })
    }

    private func call(_ method: String, _ url: String, _ body: String? = nil) -> (Int, StudioJSON?) {
        requestCounter += 1
        let request = StudioHTTPRequest(method: method, url: URL(string: url.hasPrefix("/") ? app + url : url)!, headers: [:], body: body,
                                        requestId: "d\(requestCounter)")
        return answer(dsim.handle(request))
    }

    init() {
        let ipc = "http://electron.ipc/desk/settings"
        dspec.entities = [StudioEntity(name: "settings"), StudioEntity(name: "profiles")]
        dspec.seed = [
            "settings": [.object(["id": .string("default"), "value": StudioJSON(text: #"{"theme":"dark","layout":{"cols":2,"dense":true},"lang":"en"}"#)!])],
            // A seed record without `value` is the document itself.
            "profiles": [.object(["id": .string("ann"), "name": .string("Ann"), "plan": .string("pro")])],
        ]
        dspec.rules = [
            StudioRule(id: "get-doc", method: "GET", path: ipc + "/getDocument", operation: .document, entity: "settings"),
            // The expected revision is a path parameter, not the document's key.
            StudioRule(id: "save-doc", method: "PUT", path: ipc + "/saveDocument/:expectedRevision", operation: .document, entity: "settings"),
            StudioRule(id: "patch-doc", method: "PATCH", path: ipc + "/patchDocument/:expectedRevision", operation: .document, entity: "settings"),
            StudioRule(id: "reset-doc", method: "PUT", path: ipc + "/resetDocument/:expectedRevision", operation: .document, entity: "settings",
                       documentAction: .reset),
            StudioRule(id: "reload-doc", method: "POST", path: ipc + "/reloadDocument", operation: .document, entity: "settings",
                       response: StudioFixedResponse(status: 200, body: StudioJSON(text: #"{"document":"{{studio.document}}","revision":"{{studio.revision}}","note":"r{{studio.revision}}"}"#)),
                       documentAction: .read),
            StudioRule(id: "clear-doc", method: "DELETE", path: ipc + "/clearDocument", operation: .document, entity: "settings"),
            StudioRule(id: "get-profile", method: "GET", path: "/api/profiles/:id", operation: .document, entity: "profiles"),
            StudioRule(id: "put-profile", method: "PUT", path: "/api/profiles/:id", operation: .document, entity: "profiles"),
        ]
    }

    private func makeSimulator() -> StudioSimulator {
        var dsim = StudioSimulator(spec: dspec, scenario: StudioScenario(id: "populated", name: "Populated", kind: .populated), appOrigin: app)
        return dsim
    }

    func validProposal() {
        var whole = StudioProposal()
        whole.entities = dspec.entities
        whole.records = dspec.seed
        whole.rules = dspec.rules
        let wholeProblems = StudioValidator.problems(proposal: whole, spec: StudioEnvironmentSpec(), state: [:])
        check("DOC a document rule set is a valid proposal", wholeProblems.isEmpty, wholeProblems.joined(separator: "; "))
    }

    func readsAndWrites() {
        let first = call("GET", ipc + "/getDocument")
        check("DOC a read answers the seeded document itself", first.0 == 200 && first.1?["theme"]?.stringValue == "dark" && first.1?["id"] == nil,
              "\(first)")
        let saved = call("PUT", ipc + "/saveDocument/rev-7", #"{"theme":"light","layout":{"cols":3},"lang":"en"}"#)
        check("DOC a save replaces the document and answers it", saved.0 == 200 && saved.1?["theme"]?.stringValue == "light", "\(saved)")
        let afterSave = call("GET", ipc + "/getDocument").1
        check("DOC the next read returns what was saved (the revision segment is not a key)",
              afterSave?["theme"]?.stringValue == "light" && afterSave?["layout"]?["dense"] == nil, "\(afterSave?.text ?? "nil")")
        _ = call("PATCH", ipc + "/patchDocument/rev-8", #"{"layout":{"dense":false},"lang":null,"accent":"teal"}"#)
        let patched = call("GET", ipc + "/getDocument").1
        check("DOC a patch merges nested keys, and null removes a key",
              patched?["layout"]?["cols"]?.numberValue == 3 && patched?["layout"]?["dense"] == .bool(false) && patched?["lang"] == nil
                && patched?["accent"]?.stringValue == "teal", "\(patched?.text ?? "nil")")
    }

    func resets() {
        _ = call("PUT", ipc + "/resetDocument/rev-9", #"["theme","lang"]"#)
        let partly = call("GET", ipc + "/getDocument").1
        check("DOC a reset of named keys restores only them from the seed",
              partly?["theme"]?.stringValue == "dark" && partly?["lang"]?.stringValue == "en" && partly?["accent"]?.stringValue == "teal",
              "\(partly?.text ?? "nil")")
        let wrapped = call("POST", ipc + "/reloadDocument").1
        check("DOC a template answer carries the document and its revision",
              wrapped?["document"]?["accent"]?.stringValue == "teal" && wrapped?["revision"]?.stringValue == "3" && wrapped?["note"]?.stringValue == "r3",
              "\(wrapped?.text ?? "nil")")
        _ = call("DELETE", ipc + "/clearDocument")
        let cleared = call("GET", ipc + "/getDocument").1
        check("DOC a delete resets the whole document to the seed", cleared?["accent"] == nil && cleared?["layout"]?["dense"] == .bool(true),
              "\(cleared?.text ?? "nil")")
    }

    func profiles() {
        let ann = call("GET", "/api/profiles/ann")
        check("DOC a seed record without value is the document, keyed by the path parameter",
              ann.0 == 200 && ann.1?["plan"]?.stringValue == "pro" && ann.1?["id"] == nil, "\(ann)")
        _ = call("PUT", "/api/profiles/bob", #"{"name":"Bob"}"#)
        check("DOC documents of different keys are separate",
              call("GET", "/api/profiles/bob").1?["name"]?.stringValue == "Bob" && call("GET", "/api/profiles/ann").1?["name"]?.stringValue == "Ann")
        check("DOC an unknown key is not found", call("GET", "/api/profiles/zoe").0 == 404)
        _ = call("PUT", ipc + "/saveDocument/r", #"{"theme":"solar"}"#)
        dsim.reset()
        check("DOC Reset returns to the seeded document", call("GET", ipc + "/getDocument").1?["theme"]?.stringValue == "dark")
    }

    func preparedRules() {
        let parsed = StudioPrompts.proposal(from: [
            "unsupported": false, "reason": "", "assumptions": [], "entities": [["name": "settings", "idField": "id", "fields": []]],
            "records": [["entity": "settings", "json": #"[{"id":"default","value":{"theme":"dark"}}]"#]],
            "rules": [["id": "reset", "method": "PUT", "path": "/api/settings/reset", "operation": "document", "entity": "settings",
                       "envelope": "", "documentAction": "reset", "filters": [], "include": [], "responseStatus": 0,
                       "responseBody": #"{"ok":true,"document":"{{studio.document}}"}"#, "evidence": []]]])
        let rule = parsed?.rules.first
        check("DOC a prepared document rule keeps its action and its template",
              rule?.operation == .document && rule?.documentAction == .reset && rule?.response?.status == 200
                && rule?.response?.body?["document"]?.stringValue == "{{studio.document}}", "\(String(describing: rule))")
        check("DOC the preparation prompt explains documents", StudioPrompts.preparationSystem.contains("Use `document` for one JSON document"))
        var noEntity = StudioProposal()
        noEntity.rules = [StudioRule(id: "orphan", method: "GET", path: "/api/prefs", operation: .document)]
        check("DOC a document rule needs a defined entity",
              StudioValidator.problems(proposal: noEntity, spec: StudioEnvironmentSpec(), state: [:]).contains { $0.contains("needs a defined entity") })
    }
}

@MainActor
private final class RouteScannerChecks: StudioFailureChecking {
    let fm = FileManager.default
    let project = FileManager.default.temporaryDirectory.appendingPathComponent("markview-routes-\(UUID().uuidString)").resolvingSymlinksInPath()
    let app = "apps/admin-panel"
    var found: [StudioRouteHandler] = []
    var codeEntries: [String] = []
    var fromCode: StudioMapInventory?

    func cleanUp() {
        try? fm.removeItem(at: project)
    }

    private func write(_ path: String, _ text: String) {
        let url = project.appendingPathComponent(path)
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
    private func entry(_ path: String) -> StudioRouteHandler? { found.first { $0.path == path } }
    private func serves(_ method: String, _ path: String) -> String? { StudioRouteScanner.handler(for: method, path: path, in: found)?.path }

    func writeFiles() {
        write("\(app)/app/api/admin/work/queue/route.ts", "import x from 'y'\nexport async function GET(req: Request) { return Response.json([]) }\n")
        write("\(app)/app/api/admin/users/[id]/route.ts", "export const PATCH = async () => new Response()\nexport async function DELETE() {}\n")
        write("\(app)/app/api/v1/[...path]/route.ts", "async function handler() {}\nexport { handler as GET, handler as POST }\n")
        write("\(app)/app/(dashboard)/api/health/route.ts", "export function GET() { return new Response('ok') }\n")
        write("\(app)/app/@modal/api/slot/route.ts", "export function GET() {}\n")
        write("\(app)/app/work/page.tsx", "export default function Page() { return null }\n")
        write("\(app)/app/api/admin/node_modules/x/route.ts", "export function GET() {}\n")
        write("\(app)/src/app/api/hello/route.js", "export function POST() {}\n")
        write("\(app)/pages/api/legacy/[id].ts", "export default function handler() {}\n")
        write("\(app)/pages/api/index.ts", "export default function handler() {}\n")
        write("\(app)/pages/api/legacy/[id].test.ts", "test()\n")
        found = StudioRouteScanner.scan(project: project, appFolder: project.appendingPathComponent(app))
    }

    func discovery() {
        check("BUG-090 every route file of the application is found, none that is not a route",
              Set(found.map(\.path)) == ["/api/admin/work/queue", "/api/admin/users/:id", "/api/v1/:path*", "/api/health", "/api/hello", "/api/legacy/:id", "/api"],
              found.map(\.path).joined(separator: ", "))
        check("BUG-090 the exported methods are read: functions, constants and re-exports",
              entry("/api/admin/work/queue")?.methods == ["GET"] && entry("/api/admin/users/:id")?.methods == ["PATCH", "DELETE"]
              && entry("/api/v1/:path*")?.methods == ["GET", "POST"] && entry("/api/hello")?.methods == ["POST"])
        check("BUG-090 a pages-router API route takes any method, and the file is given from the project folder",
              entry("/api/legacy/:id")?.methods == [] && entry("/api")?.file == "\(app)/pages/api/index.ts"
              && entry("/api/admin/work/queue")?.file == "\(app)/app/api/admin/work/queue/route.ts")
    }

    func requestHandlers() {
        check("BUG-088 sign-in cookies are told from consent and preference cookies",
              ["sb-abc-auth-token", "session", "__Secure-next-auth.session-token", "access_token", "XSRF-TOKEN", "JSESSIONID"].allSatisfy(StudioSignInCookies.isSignIn(name:))
              && ["cookie_consent", "_ga", "NEXT_LOCALE", "theme", "gdpr-accepted", "analytics_id"].allSatisfy { !StudioSignInCookies.isSignIn(name: $0) })
        check("BUG-089 the handler of a request is found from its method and path",
              serves("GET", "/api/admin/work/queue") == "/api/admin/work/queue" && serves("PATCH", "/api/admin/users/42") == "/api/admin/users/:id"
              && serves("GET", "/api/health") == "/api/health")
        check("BUG-089 a static route beats a catch-all, and a method the file does not export is not served by it",
              serves("GET", "/api/v1/core/orders/7") == "/api/v1/:path*" && serves("GET", "/api/admin/users/42") == nil
              && serves("POST", "/api/admin/work/queue") == nil && serves("GET", "/nothing/here") == nil)
    }

    func inventory() {
        // The inventory the code gives, and how it joins the assistant's.
        fromCode = StudioMapParsing.inventory(routes: found)
        codeEntries = (fromCode?.entries ?? []).map { $0.endpoint.method + " " + $0.endpoint.path }
        check("BUG-090 the routes become endpoints of the application's server, one per method; a catch-all proxy is none",
              Set(codeEntries) == ["GET /api/admin/work/queue", "PATCH /api/admin/users/:id", "DELETE /api/admin/users/:id", "GET /api/health", "POST /api/hello",
                                   "GET /api/legacy/:id", "GET /api"]
              && fromCode?.services.map(\.name) == [StudioMapService.application]
              && fromCode?.entries.first { $0.endpoint.path == "/api/admin/work/queue" }?.endpoint.callSite == "\(app)/app/api/admin/work/queue/route.ts",
              codeEntries.joined(separator: ", "))
        check("BUG-090 an endpoint's group is named from its first plain path segments",
              StudioMapParsing.resource(of: "/api/admin/work/queue") == "admin-work" && StudioMapParsing.resource(of: "/api/v1/core/orders/:id") == "core-orders"
              && StudioMapParsing.resource(of: "/api/:id") == "")
    }

    func merging() {
        var assistantInventory = StudioMapInventory()
        assistantInventory.services = [StudioMapService(name: StudioMapService.application, side: .browser)]
        assistantInventory.entries = [.init(service: StudioMapService.application,
                                            endpoint: StudioMapEndpoint(method: "PATCH", path: "/api/admin/users/:userId", resource: "users"))]
        let combined = StudioMapParsing.merged(assistantInventory, with: fromCode ?? StudioMapInventory())
        check("BUG-090 the code's endpoints complete the assistant's list without repeating one it has",
              combined.added == codeEntries.count - 1 && combined.inventory.entries.count == codeEntries.count
              && combined.inventory.entries.first?.endpoint.path == "/api/admin/users/:userId" && combined.inventory.notes.count == 1)
        check("BUG-090 a project with no route handler adds nothing", StudioMapParsing.inventory(routes: []) == nil
              && StudioMapParsing.merged(assistantInventory, with: StudioMapInventory()).added == 0)
    }

    func handlerHint() {
        var context = StudioPreparationContext(contract: "GET /api/admin/work/queue", method: "GET", url: "http://localhost:3301/api/admin/work/queue?limit=5",
                                               headers: [:], body: nil, attempt: 1, problems: [])
        let plain = StudioPrompts.preparationPrompt(context, spec: StudioEnvironmentSpec(), appFolder: app)
        context.handlerFile = "\(app)/app/api/admin/work/queue/route.ts"
        context.handlerText = "export async function GET() {}"
        let hinted = StudioPrompts.preparationPrompt(context, spec: StudioEnvironmentSpec(), appFolder: app)
        check("BUG-089 the preparation prompt names the handler and shows its start, so the agent does not search for it",
              !plain.contains("handles this request in") && hinted.contains("handles this request in `\(app)/app/api/admin/work/queue/route.ts`")
              && hinted.contains("export async function GET() {}") && hinted.contains("do not search the project"))
    }
}
