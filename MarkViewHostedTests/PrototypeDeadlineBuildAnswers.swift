import Foundation
@testable import MarkView

/// The structured answers of a build: plan, foundation, screens and components.
extension PrototypeAssistantFixture {
    static func structuredAnswer(_ request: Request, variant: String) async throws -> [String: Any] {
        let label = request.label
        if label == "prototype:plan" { return try planAnswer(request, variant: variant) }
        if label.hasPrefix("prototype:foundation:") { return try foundationAnswer(label, variant: variant) }
        if label.hasPrefix("prototype:screen:") { return try await screenAnswer(label, variant: variant) }
        if label.hasPrefix("prototype:component:") { return try componentAnswer(label) }
        return try await reviseAnswer(request, variant: variant)
    }

    private static func planAnswer(_ request: Request, variant: String) throws -> [String: Any] {
        if variant == "failing" { throw try failure("fixture: the planner could not read the code") }
        if variant == "widgets" { return widgetsPlan() }
        if (request.systemPrompt ?? "").contains("reconstructs an EXISTING web interface") { return codePlan(variant: variant) }
        return requirementsPlan()
    }

    /// A window of docked widgets (BUG-050): a host, a widget and a modal, the last two with a source file each.
    private static func widgetsPlan() -> [String: Any] {
        func entry(_ id: String, _ name: String, _ route: String, sources: (evidence: [String], components: [String]),
                   embedded: Bool, hosts: [String] = []) -> [String: Any] {
            ["id": id, "name": name, "route": route, "purpose": name, "data": [], "actions": [], "states": [], "rules": [],
             "requirements": [], "evidence": sources.evidence, "components": sources.components, "embedded": embedded, "hosts": hosts]
        }
        return ["title": "Fixture Desk", "summary": "A window of widgets", "assumptions": [], "gaps": [], "roles": [], "entities": [],
                "styles": ["src/styles.css"],
                "screens": [entry("workspace", "Workspace", "/", sources: (["src/app.js", "src/index.html"], []),
                                  embedded: false, hosts: ["order-list", "settings", "ghost"]),
                            entry("order-list", "Order list", "/widgets/order-list", sources: (["src/index.html"], ["src/index.html"]), embedded: true),
                            entry("settings", "Settings", "/modals/settings", sources: (["src/toolbar.html"], ["src/toolbar.html"]), embedded: true)]]
    }

    private static func codePlan(variant: String) -> [String: Any] {
        return ["title": variant == "synced" ? "Fixture Orders (synced)" : "Fixture Orders",
                  "summary": "The orders screen of the fixture app", "assumptions": ["Prices are in EUR"],
                  "gaps": codeGaps, "roles": [], "entities": [], "styles": ["src/styles.css"],
                  "screens": [["id": "orders", "name": "Orders", "route": "/orders", "purpose": "The order list of src/index.html",
                               "data": [], "actions": [], "states": [], "rules": [], "requirements": ["Reproduces src/index.html"],
                               // src/ghost.vue is not in the fixture: the plan named it, the build must not link it.
                               "evidence": ["src/index.html", "src/app.js", "src/styles.css"], "components": ["src/index.html", "src/ghost.vue"]]]]
    }

    private static func requirementsPlan() -> [String: Any] {
        // The schema requires `gaps` and `components` in every mode; what the planner fills in here must not surface.
        return ["title": "Fixture", "summary": "One screen", "assumptions": [], "roles": ["Owner"], "entities": [],
                  "gaps": ["A gap that requirements mode must drop"],
                  "screens": [["id": "home", "name": "Home", "route": "/home", "purpose": "Overview",
                               "data": [], "actions": [], "states": [], "rules": [], "requirements": [], "components": ["src/x.vue"]]]]
    }

    private static func foundationAnswer(_ label: String, variant: String) throws -> [String: Any] {
        switch label {
        case "prototype:foundation:shell":
            return ["summary": "Shell", "files": [
                ["path": "index.html", "content": "<head><link rel=\"stylesheet\" href=\"styles.css\"></head>\n<h1>Fixture title</h1>\n<!--SCREENS-->\n"],
                ["path": "app.js", "content": "window.App = { register() {}, start() {} };"  ]]]
        case "prototype:foundation:styles":
            return ["summary": "Styles", "files": [["path": "styles.css", "content": "body { color: black; }"]]]
        case "prototype:foundation:seed" where variant == "broken-seed":
            // BUG-056: an unescaped quote in a string, as in the strikedesk data.js run.
            return ["summary": "Seed", "files": [["path": "seed.js", "content": "DB.seed({ \"Ticket\": [{ id: \"t-1\", title: \"Say \"hi\"\" }] });"]]]
        case "prototype:foundation:seed":
            return ["summary": "Seed", "files": [["path": "seed.js", "content": "DB.seed({ \"Ticket\": [{ id: \"t-1\", title: \"Printer\", opened: DB.days(-2) }] });"]]]
        case "prototype:foundation:data":
            return ["summary": "Data", "files": [["path": "data.js", "content": "window.DB = {};" ]]]
        default: throw try unexpectedRequest()
        }
    }

    private static func screenAnswer(_ label: String, variant: String) async throws -> [String: Any] {
        if variant == "widgets", let widget = widgetScreenAnswer(label) { return widget }
        switch label {
        case "prototype:screen:home":
            return await homeScreenAnswer(variant: variant)
        case "prototype:screen:orders" where variant == "orders-stub":
            // An incremental sync whose only changed screen comes back as a stub: nothing could be rebuilt.
            return ["summary": "Orders", "files": [["path": "screens/orders.js", "content": "// The orders screen is not implemented yet."]]]
        case "prototype:screen:orders":
            return ["summary": "Orders", "files": [["path": "screens/orders.js", "content": ordersScreen(variant: variant)]]]
        default: throw try unexpectedRequest()
        }
    }

    private static func widgetScreenAnswer(_ label: String) -> [String: Any]? {
        switch label {
        case "prototype:screen:workspace":
            return ["summary": "Host", "files": [["path": "screens/workspace.js", "content": "App.register({id: 'workspace', route: '/', render() { return App.renderScreen('order-list'); }});"]]]
        case "prototype:screen:order-list":
            return ["summary": "Widget", "files": [["path": "screens/order-list.js", "content":
                "App.register({id: 'order-list', route: '/widgets/order-list', embedded: true, render() { return '<div data-mv-component=\"src/index.html\">Orders</div>'; }});"]]]
        case "prototype:screen:settings":
            return ["summary": "Modal", "files": [["path": "screens/settings.js", "content":
                "App.register({id: 'settings', route: '/modals/settings', embedded: true, render() { return '<div data-mv-component=\"src/toolbar.html\">Settings</div>'; }});"]]]
        default: return nil
        }
    }

    private static func homeScreenAnswer(variant: String) async -> [String: Any] {
        if variant == "stub-once" || variant == "stub-always" {
            // BUG-053: the Settings screen of the strikedesk build was only a comment saying it is not implemented.
            let first = await audit.calls["prototype:screen:home"] == 1
            let stub = variant == "stub-always" || first
            return ["summary": "Home", "files": [["path": "screens/home.js", "content": stub
                ? "/* The home screen is not implemented: the forms and the rules must be studied first. */"
                : "App.register({id: 'home', render() { return 'Home'; }});"]]]
        }
        if variant == "loader-once" || variant == "loader-always" {
            // BUG-062: strikedesk's Trade screen cleared the element its loader sits in, so it was blank and threw nothing.
            let first = await audit.calls["prototype:screen:home"] == 1
            let broken = variant == "loader-always" || first
            return ["summary": "Home", "files": [["path": "screens/home.js", "content": broken
                ? "App.register({id: 'home', render() { const root = h('div'); function draw() { root.replaceChildren(h('p')); } root.append(App.load(() => { draw(); return root; })); return root; }});"
                : "App.register({id: 'home', render() { return App.load(() => h('p', {}, 'Home')); }});"]]]
        }
        return ["summary": "Home", "files": [["path": "screens/home.js", "content": "App.register({id: 'home', render() { return 'Home'; }});" ]]]
    }

    private static func componentAnswer(_ label: String) throws -> [String: Any] {
        switch label {
        case "prototype:component:src-index-html":
            return ["summary": "Orders list alone", "files": [["path": "components/src-index-html.html",
                "content": "<link rel=\"stylesheet\" href=\"../styles.css\"><main id=\"component\" data-mv-component=\"src/index.html\">Orders alone</main>"]]]
        case "prototype:component:src-toolbar-html":
            // A component the assistant cannot isolate: the build records a gap and goes on (REQ-007).
            throw try failure("the toolbar has no source file to read")
        default: throw try unexpectedRequest()
        }
    }
}
