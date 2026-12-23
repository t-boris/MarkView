// The application and the stand-in assistant of the application map checks.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

/// The map fixture's page: the application's own session at once, the catalog's categories a moment later (while their
/// group is being prepared), and the catalog's bundles on demand.
let mapPage = """
<!doctype html><html><head><meta charset="utf-8"><title>Map</title></head><body>
<p id="user"></p><p id="categories"></p>
<script src="app.js"></script>
</body></html>

"""

let mapAppJS = """
fetch('/api/session').then(r => r.json()).then(s => { document.getElementById('user').textContent = s.user; });
function loadCategories() { return fetch('http://catalog.example.test/v1/categories').then(r => r.json()).then(list => {
  document.getElementById('categories').textContent = list.map(c => c.name).join(',');
}); }
setTimeout(loadCategories, 1500);
function bundles(category) { return fetch('http://catalog.example.test/v1/bundles/search?categoryId=' + category).then(r => r.json()); }
function bundle(id) { return fetch('http://catalog.example.test/v1/bundles/' + id).then(r => r.json()); }
function orders() { return fetch('http://catalog.example.test/v1/orders').then(r => r.json()); }

"""
/// Server code of the fixture: read by the inventory, not run by the static server.

let mapServerJS = """
export async function cities() {
  const response = await fetch(`${process.env.CATALOG_URL}/cities`);
  return response.json();
}

"""

/// A project with browser and server call sites; returns its application folder.
func mapFixture(_ root: URL, manualCategories: Bool = false) -> URL {
    let web = root.appendingPathComponent("web")
    try? FileManager.default.createDirectory(at: web.appendingPathComponent("server"), withIntermediateDirectories: true)
    try? mapPage.write(to: web.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    let appJS = manualCategories ? mapAppJS.replacingOccurrences(of: "setTimeout(loadCategories, 1500);", with: "") : mapAppJS
    try? appJS.write(to: web.appendingPathComponent("app.js"), atomically: true, encoding: .utf8)
    try? mapServerJS.write(to: web.appendingPathComponent("server/catalog.js"), atomically: true, encoding: .utf8)
    return web
}

/// The inventory of the fixture: groups of two give catalog/bundles, catalog/categories+cities, catalog/orders and app/session.
let mapInventory: [String: Any] = [
    "services": [["name": "catalog", "baseURL": "http://catalog.example.test/v1", "variable": "CATALOG_URL", "side": "both"],
                 ["name": "app", "baseURL": "", "variable": "", "side": "browser"]],
    "endpoints": [
        ["service": "catalog", "resource": "categories", "method": "GET", "path": "/categories", "callSite": "web/app.js:2", "side": "browser"],
        ["service": "catalog", "resource": "cities", "method": "GET", "path": "${process.env.CATALOG_URL}/cities", "callSite": "web/server/catalog.js:2",
         "side": "server"],
        ["service": "catalog", "resource": "bundles", "method": "GET", "path": "/bundles/search?categoryId=${category}", "callSite": "web/app.js:5",
         "side": "browser"],
        ["service": "catalog", "resource": "bundles", "method": "GET", "path": "/bundles/${id}", "callSite": "web/app.js:6", "side": "browser"],
        ["service": "catalog", "resource": "orders", "method": "GET", "path": "/orders", "callSite": "web/app.js:7", "side": "browser"],
        ["service": "app", "resource": "session", "method": "GET", "path": "/api/session", "callSite": "web/app.js:1", "side": "browser"]],
    "notes": ["The server reads CATALOG_URL from the environment."],
    // Like vivaa's backend for frontend, which accepts only its own roles, not the default test user's `member`.
    "userRoles": ["names": ["customer", "master", "admin"], "ordinary": "customer"]]

/// A group's answer in the preparation schema. The bundles all fall in one category and one is in a city that does not
/// exist, like vivaa's first seed: the coherence check finds both.
func mapGroupAnswer(_ id: String) -> [String: Any] {
    let base = "http://catalog.example.test/v1"
    func entity(_ name: String, _ fields: [[String: Any]]) -> [String: Any] { ["name": name, "idField": "id", "fields": fields] }
    func field(_ name: String, references: String = "") -> [String: Any] {
        ["name": name, "type": "string", "required": false, "enumValues": [], "references": references]
    }
    func rule(_ id: String, _ path: String, _ operation: String, entity: String = "", filters: [String] = [], body: String = "") -> [String: Any] {
        ["id": id, "method": "GET", "path": path, "operation": operation, "entity": entity, "envelope": "", "filters": filters, "include": [],
         "responseStatus": 200, "responseBody": body, "evidence": [["kind": "observation", "detail": "Called by the fixture"]]]
    }
    switch id {
    case "catalog/categories+cities":
        return ["entities": [entity("categories", [field("name")]), entity("cities", [field("name")])],
                "records": [["entity": "categories", "json": #"[{"id":"c1","name":"Spa"},{"id":"c2","name":"Food"},{"id":"c3","name":"Tours"}]"#],
                            ["entity": "cities", "json": #"[{"id":"tlv","name":"Tel Aviv"},{"id":"jlm","name":"Jerusalem"}]"#]],
                "rules": [rule("list-categories", base + "/categories", "list", entity: "categories"),
                          rule("list-cities", base + "/cities", "list", entity: "cities")],
                "unsupported": false, "reason": "", "assumptions": []]
    case "catalog/bundles":
        let bundles = (1...4).map { #"{"id":"b\#($0)","name":"Bundle \#($0)","categoryId":"c1","cityId":"\#($0 == 4 ? "haifa" : "tlv")"}"# }
        return ["entities": [entity("bundles", [field("name"), field("categoryId", references: "categories"), field("cityId")]),
                             entity("categories", [field("name")])],
                "records": [["entity": "categories", "json": #"[{"id":"c1","name":"Spa"}]"#],
                            ["entity": "bundles", "json": "[" + bundles.joined(separator: ",") + "]"]],
                "rules": [rule("search-bundles", base + "/bundles/search", "list", entity: "bundles", filters: ["categoryId", "limit"]),
                          rule("get-bundle", base + "/bundles/:id", "get", entity: "bundles")],
                "unsupported": false, "reason": "", "assumptions": []]
    case "catalog/orders":
        return ["entities": [entity("orders", [field("cityId", references: "cities")])],
                "records": [["entity": "orders", "json": #"[{"id":"o1","cityId":"tlv"},{"id":"o2","cityId":"jlm"}]"#]],
                "rules": [rule("list-orders", base + "/orders", "list", entity: "orders")],
                "unsupported": false, "reason": "", "assumptions": []]
    default:
        return ["entities": [], "records": [], "rules": [rule("session", "/api/session", "respond", body: #"{"user":"Dana"}"#)],
                "unsupported": false, "reason": "", "assumptions": []]
    }
}

/// New records of the entity a refill asks for: the bundles spread over every category and existing cities.
func mapRefillAnswer(_ prompt: String) -> [String: Any] {
    var json = "[]"
    if prompt.contains("entity `bundles`") {
        json = "[" + ["c1", "c1", "c2", "c2", "c3", "c3"].enumerated().map { index, category in
            #"{"id":"b\#(index + 1)","name":"Bundle \#(index + 1)","categoryId":"\#(category)","cityId":"\#(index % 2 == 0 ? "tlv" : "jlm")"}"#
        }.joined(separator: ",") + "]"
    } else if prompt.contains("entity `categories`") {
        json = #"[{"id":"c1","name":"Spa days"},{"id":"c2","name":"Food tours"},{"id":"c3","name":"City tours"}]"#
    } else if prompt.contains("entity `cities`") {
        json = #"[{"id":"tlv","name":"Tel Aviv"},{"id":"jlm","name":"Jerusalem"}]"#
    } else if prompt.contains("entity `orders`") {
        json = #"[{"id":"o1","cityId":"tlv"},{"id":"o2","cityId":"jlm"},{"id":"o3","cityId":"tlv"}]"#
    }
    return ["json": json, "assumptions": ["Realistic catalog data."]]
}

/// The application map's stand-in assistant: the inventory, each group by the id its prompt names, and refills.
final class MapAssistant: @unchecked Sendable {
    let lock = NSLock()
    /// Seconds a group takes, by id; others take `groupDelay`.
    var delays: [String: Double] = [:]
    var groupDelay = 0.2
    private(set) var groupCalls: [String] = []
    private(set) var groupPrompts: [String: String] = [:]
    private var heldGroups: Set<String> = []
    /// The inventory call fails, as when the assistant does not finish within its deadline.
    var inventoryFails = false

    static func groupID(_ prompt: String) -> String {
        prompt.components(separatedBy: "\n").first { $0.hasPrefix("Group: ") }.map { String($0.dropFirst(7)) } ?? ""
    }

    func respond(_ request: CLICompletion.Request) async throws -> CLICompletion.Result {
        var structured: [String: Any]
        switch request.label {
        case "ui-studio:map":
            if lock.withLock({ inventoryFails }) { throw NSError(domain: "map", code: 1, userInfo: [NSLocalizedDescriptionKey: "no inventory"]) }
            structured = mapInventory
        case "ui-studio:map-group":
            let id = Self.groupID(request.prompt)
            let delay = lock.withLock { () -> Double in
                groupCalls.append(id)
                groupPrompts[id] = request.prompt
                return delays[id] ?? groupDelay
            }
            while lock.withLock({ heldGroups.contains(id) }) {
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            structured = mapGroupAnswer(id)
        case "ui-studio:review":
            // DEC-015: the one-time review of a mapped environment has nothing to correct here.
            structured = Assistant.nothingToReview
        default:
            structured = mapRefillAnswer(request.prompt)
        }
        return try CLICompletion.Result(text: "", structured: structured, inputTokens: 10, outputTokens: 5, costUSD: 0)
    }

    func calls() -> [String] { lock.withLock { groupCalls } }
    func prompt(_ id: String) -> String { lock.withLock { groupPrompts[id] ?? "" } }
    func set(_ delays: [String: Double], other: Double = 0.2) { lock.withLock { self.delays = delays; groupDelay = other } }
    func hold(_ groups: Set<String>) { lock.withLock { heldGroups = groups } }
    func releaseGroups() { lock.withLock { heldGroups.removeAll() } }
}
