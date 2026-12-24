// REQ-016: the Electron preload bridge and the route map.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

/// An Electron renderer in a real session: its completed map of version 1 is extended with the preload bridge (only the
/// new endpoints are prepared), a bridge call the map did not list is prepared like an unknown request, and a callback the
/// page registered before its channel existed gets the record a later save writes.
@MainActor
func ipcSessionChecks() async {
    let run = StudioIPCSessionChecks()
    run.writeElectronProject()
    defer {
        studioAssistant.mapAnswer = nil
        studioAssistant.answer = run.previousAnswer
    }
    defer { try? run.fm.removeItem(at: run.root) }
    run.stubBridgeMap()
    await run.openElectronSession()
    await run.checkExtendedMap()
    await run.checkPreparedBridgeCalls()
    await run.checkBridgeSubscriptions()
}

@MainActor
final class StudioIPCSessionChecks {
    var fm: FileManager!
    var previousAnswer: UIStudioAssistantFixture.Handler!
    var root: URL!
    var web: URL!
    var preparesBefore: Int = 0
    var session: StudioSession!
    var groupCalls: [CLICompletion.Request] = []

    func text(_ script: String) async -> String { ((try? await session.call(script)) as? String) ?? "nil" }
}

extension StudioIPCSessionChecks {
    func writeElectronProject() {
        watchdog.reached("REQ-016 an older map of an Electron renderer is extended with its preload bridge")
        fm = FileManager.default
        previousAnswer = studioAssistant.answer
        root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-ipc-\(UUID().uuidString)").resolvingSymlinksInPath()
        web = root.appendingPathComponent("web")
        try? fm.createDirectory(at: web.appendingPathComponent("src"), withIntermediateDirectories: true)
        try? "<!doctype html><html><head><meta charset=\"utf-8\"><title>Desk</title></head><body><p id=\"desk\">Desk</p></body></html>\n"
            .write(to: web.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try? """
            import { contextBridge, ipcRenderer } from 'electron'
            contextBridge.exposeInMainWorld('desk', {
              settings: {
                getDocument: () => ipcRenderer.invoke('settings:get-document'),
                saveDocument: (doc) => ipcRenderer.invoke('settings:save-document', doc),
                getBrokers: () => ipcRenderer.invoke('settings:get-brokers'),
                onDocumentApplied: (cb) => { const h = (_e, d) => cb(d); ipcRenderer.on('settings:document-applied', h); return () => ipcRenderer.removeListener('settings:document-applied', h) },
              },
            })

            """.write(to: web.appendingPathComponent("src/preload.js"), atomically: true, encoding: .utf8)
        // The map made before REQ-016: complete, without a version, its group and rule kept.
        var spec = StudioEnvironmentSpec()
        spec.rules = [StudioRule(id: "session", method: "GET", path: "/api/session", operation: .respond,
                                 response: StudioFixedResponse(status: 200, body: .object(["user": .string("Dana")])))]
        spec.map = StudioEnvironmentMap(status: .complete, appFolder: "web", inventoried: true, inventoryAttempts: 1,
                                        services: [StudioMapService(name: "app", address: "")],
                                        groups: [StudioMapGroup(id: "app/session", service: "app", resource: "session",
                                                                endpoints: [StudioMapEndpoint(method: "GET", path: "/api/session", resource: "session")],
                                                                status: .done, rules: ["session"])],
                                        version: 1)
        try? StudioStore.saveEnvironment(spec, root: root)
    }

    func stubBridgeMap() {
        let brokers = #"[{"id":"b1","name":"Alpaca"},{"id":"b2","name":"Tastytrade"}]"#
        studioAssistant.mapAnswer = { request in
            let structured: [String: Any]
            switch request.label {
            case "ui-studio:map":
                structured = ["services": [["name": "app", "baseURL": "", "variable": "", "side": "browser"],
                                           ["name": "electron-ipc", "baseURL": "http://electron.ipc", "variable": "", "side": "browser"]],
                              "endpoints": [["service": "app", "resource": "session", "method": "GET", "path": "/api/session", "callSite": "web/app.js:1", "side": "browser"],
                                            ["service": "electron-ipc", "resource": "brokers", "method": "GET", "path": "/desk/settings/getBrokers",
                                             "callSite": "web/src/preload.js:6", "side": "browser"]],
                              "notes": ["onDocumentApplied(cb) is a subscription"], "userRoles": ["names": [], "ordinary": ""]]
            case "ui-studio:map-group":
                structured = ["entities": [["name": "brokers", "idField": "id", "fields": [["name": "name", "type": "string", "required": true,
                                                                                             "enumValues": [], "references": ""]]]],
                              "records": [["entity": "brokers", "json": brokers]],
                              "rules": [["id": "get-brokers", "method": "GET", "path": "http://electron.ipc/desk/settings/getBrokers", "operation": "list",
                                         "entity": "brokers", "envelope": "", "filters": [], "include": [], "responseStatus": 200, "responseBody": "",
                                         "evidence": [["kind": "contract", "detail": "ipcMain.handle('settings:get-brokers')"]]]],
                              "unsupported": false, "reason": "", "assumptions": []]
            default:
                structured = ["json": "[]", "assumptions": []]
            }
            return try CLICompletion.Result(text: "", structured: structured, inputTokens: 10, outputTokens: 5, costUSD: 0)
        }
        studioAssistant.answer = { request in
            var structured: [String: Any] = ["rules": [], "assumptions": [], "channels": "[]", "graphql": "[]"]
            if request.prompt.contains("seen by MarkView UI Studio: GET http://electron.ipc/desk/settings/getDocument") {
                structured["rules"] = [["id": "get-document", "method": "GET", "path": "http://electron.ipc/desk/settings/getDocument", "operation": "respond",
                                        "responseStatus": 200, "responseBody": #"{"theme":"dark"}"#,
                                        "evidence": [["kind": "contract", "detail": "ipcMain.handle('settings:get-document')"]]]]
            } else if request.prompt.contains("seen by MarkView UI Studio: PUT http://electron.ipc/desk/settings/saveDocument") {
                structured["entities"] = [["name": "documents", "idField": "id", "fields": [["name": "theme", "type": "string", "required": false,
                                                                                              "enumValues": [], "references": ""]]]]
                structured["rules"] = [["id": "save-document", "method": "PUT", "path": "http://electron.ipc/desk/settings/saveDocument", "operation": "create",
                                        "entity": "documents", "evidence": [["kind": "contract", "detail": "ipcMain.handle('settings:save-document')"]]]]
                structured["channels"] = #"[{"id":"document-applied","path":"http://electron.ipc/desk/settings/onDocumentApplied","protocol":"raw","links":[{"entity":"documents","on":["create"],"message":{"data":"{{record}}"}}],"evidence":[{"kind":"contract","detail":"webContents.send('settings:document-applied')"}]}]"#
            }
            return try CLICompletion.Result(text: "", structured: structured, inputTokens: 10, outputTokens: 5, costUSD: 0)
        }
    }

    func openElectronSession() async {
        let mapsBefore = studioAssistant.mapRequests.count
        preparesBefore = studioAssistant.requests.count
        session = StudioSession(root: root)
        let port = studioFreePort()
        session.start(WebAppTarget(folder: web, label: "desk (web only)", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port],
                                   isElectron: true))
        _ = await studioWaitUntil(90) { [.ready, .degraded, .failed].contains(session.state) && session.busy == nil }
        studioCheck("REQ-016 the Electron renderer's session opens", session.appURL != nil, "\(session.state) \(session.stateDetail)")
        _ = await studioWaitUntil(60) { session.mapping.map?.status == .complete && !session.mapping.isRunning }
        let maps = studioAssistant.mapRequests.dropFirst(mapsBefore)
        let inventory = maps.filter { $0.label == "ui-studio:map" }
        groupCalls = maps.filter { $0.label == "ui-studio:map-group" }
        studioCheck("REQ-016 a completed map of version 1 is inventoried again, asking for the preload bridge",
              inventory.count == 1 && inventory.first?.prompt.contains("This is an Electron renderer") == true
              && inventory.first?.systemPrompt?.contains("`electron-ipc`") == true, "\(inventory.count) inventories")
    }

    func checkExtendedMap() async {
        let map = session.mapping.map
        studioCheck("REQ-016 the extended map keeps its old group and prepares only the bridge's new endpoints",
              map?.version == StudioEnvironmentMap.currentVersion && map?.groups.map(\.id) == ["app/session", "electron-ipc/brokers"]
              && map?.groups.allSatisfy { $0.status == .done } == true && groupCalls.count == 1
              && groupCalls.first?.prompt.contains("http://electron.ipc/desk/settings/getBrokers") == true
              && session.spec.rules.contains { $0.id == "session" } && session.spec.rules.contains { $0.id == "get-brokers" },
              "\(map?.groups.map { "\($0.id) \($0.status)" } ?? []) \(groupCalls.count) group calls")
        _ = await studioWaitUntil(5) { StudioStore.loadEnvironment(root)?.map?.version == StudioEnvironmentMap.currentVersion }
        studioCheck("REQ-016 the extended map is saved with the current version", StudioStore.loadEnvironment(root)?.map?.version == StudioEnvironmentMap.currentVersion)
    }

    func checkPreparedBridgeCalls() async {
        watchdog.reached("REQ-016 bridge calls in the session")
        let listed = await text("return (await window.desk.settings.getBrokers()).map(b => b.name).join(',');")
        studioCheck("REQ-016 a bridge method the map prepared is answered by its rule without a preparation",
              listed == "Alpaca,Tastytrade" && studioAssistant.requests.dropFirst(preparesBefore).filter { $0.label == "ui-studio:prepare" }.isEmpty, listed)
        let document = await text("return JSON.stringify(await window.desk.settings.getDocument());")
        let prepares = studioAssistant.requests.dropFirst(preparesBefore).filter { $0.label == "ui-studio:prepare" }
        studioCheck("REQ-016 an unknown bridge call is prepared like an unknown request, then answered", document == #"{"theme":"dark"}"#
              && prepares.count == 1 && prepares.first?.prompt.contains("Unknown request seen by MarkView UI Studio: GET http://electron.ipc/desk/settings/getDocument") == true
              && prepares.first?.prompt.contains("A call of the Electron preload bridge") == true
              && prepares.first?.prompt.contains(StudioIPC.argumentsHeader + ": []") == true
              && prepares.first?.systemPrompt?.contains("ipcMain.handle") == true, document + " " + (prepares.first.map { String($0.prompt.prefix(400)) } ?? "no prompt"))
        let again = await text("return JSON.stringify(await window.desk.settings.getDocument());")
        studioCheck("REQ-016 the prepared bridge method serves later calls without the model", again == document
              && studioAssistant.requests.dropFirst(preparesBefore).filter { $0.label == "ui-studio:prepare" }.count == 1)
        studioCheck("REQ-016 the bridge's calls are in the request log", session.requests.contains { $0.url == "http://electron.ipc/desk/settings/getDocument"
              && $0.outcome == "simulated" && $0.status == 200 })
    }

    func checkBridgeSubscriptions() async {
        let subscribed = await text("""
            window.__applied = [];
            window.__off = window.desk.settings.onDocumentApplied(doc => window.__applied.push(doc.theme));
            return typeof window.__off;
            """)
        _ = await studioWaitUntil(5) { session.sessionLog.entries.contains { $0.text.contains("onDocumentApplied · page · listening") } }
        let applied = await text("""
            const saved = await window.desk.settings.saveDocument({ id: 'current', theme: 'light' });
            for (let i = 0; i < 40 && !window.__applied.length; i++) await new Promise(r => setTimeout(r, 100));
            return saved.theme + ' ' + window.__applied.join(',');
            """)
        studioCheck("REQ-016 a callback registered before its channel existed gets the record a later save writes",
              subscribed == "function" && applied == "light light", "\(subscribed) \(applied)")
        studioCheck("REQ-016 the Environment panel shows the bridge as simulated, with its methods",
              StudioIPC.summary(session.spec, globals: session.electronGlobals) == "simulated (4 methods) · window.desk"
              && session.disclosures.contains { $0.contains("simulated like any other API") },
              StudioIPC.summary(session.spec, globals: session.electronGlobals))
        await session.close()
    }
}

/// BUG-090: the application's own route handlers are read from its code, so the map has them when the assistant's inventory fails.
@MainActor
func routeMapChecks() async {
    watchdog.reached("BUG-090 the map is made of the route handlers read from the code when the assistant's inventory fails")
    let fm = FileManager.default
    let previousAnswer = studioAssistant.answer
    defer {
        studioAssistant.mapAnswer = nil
        studioAssistant.answer = previousAnswer
    }
    let assistant = MapAssistant()
    assistant.lock.withLock { assistant.inventoryFails = true }
    assistant.set([:], other: 0.1)
    studioAssistant.mapAnswer = { request in try await assistant.respond(request) }
    studioAssistant.answer = { _ in
        try await Task.sleep(nanoseconds: 100_000_000)
        return try CLICompletion.Result(text: "", structured: mapGroupAnswer("app/session"), inputTokens: 10, outputTokens: 5, costUSD: 0)
    }
    let root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-routes-\(UUID().uuidString)").resolvingSymlinksInPath()
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let web = mapFixture(root)
    func write(_ path: String, _ text: String) {
        let url = web.appendingPathComponent(path)
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
    write("app/api/admin/work/queue/route.ts", "export async function GET() { return Response.json([]) }\n")
    write("app/api/admin/users/[id]/route.ts", "export async function PATCH() {}\nexport async function DELETE() {}\n")
    write("app/api/v1/[...path]/route.ts", "export async function GET() {}\n")
    let session = StudioSession(root: root)
    session.mapping.limits.groupSize = 2
    let port = studioFreePort()
    session.start(WebAppTarget(folder: web, label: "routes", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
    let finished = await studioWaitUntil(90) { session.mapping.map?.status == .complete && !session.mapping.isRunning }
    let endpoints = (session.mapping.map?.groups ?? []).flatMap(\.endpoints).map { $0.method + " " + $0.path }
    studioCheck("BUG-090 the map is complete although the assistant's inventory failed", finished && session.mapping.map?.inventoried == true,
          "\(session.mapping.map?.status.rawValue ?? "nil") \(session.mapping.map?.message ?? "")")
    studioCheck("BUG-090 every route handler of the code is an endpoint of the map, the catch-all proxy is not",
          Set(endpoints) == ["GET /api/admin/work/queue", "PATCH /api/admin/users/:id", "DELETE /api/admin/users/:id"], endpoints.joined(separator: ", "))
    studioCheck("BUG-090 the log says the list was read from the code", session.sessionLog.entries.contains { $0.text.contains("route handlers from its code") }
          && session.sessionLog.entries.contains { $0.text.contains("endpoints read from the code") })
    await session.close()
}
