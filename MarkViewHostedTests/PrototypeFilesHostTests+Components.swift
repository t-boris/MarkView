import CryptoKit
import Foundation
import XCTest
import MarkViewCore
@testable import MarkView

@MainActor extension PrototypeFilesHostTests {
    func checkComponents() throws {
        checkComponentPaths()
        try checkComponentSourceFiles()
        checkComponentMarkers()
        try checkComponentScan()
        try checkComponentManifest()
        checkExportArchivePath()
        checkCodeScopeMapping()
        try checkPlanComponents()
    }

    func checkComponentPaths() {
        check(PrototypeFiles.componentPath(" ./src/components/OrderList.vue ") == "src/components/OrderList.vue", "component path is trimmed and loses ./")
        check(PrototypeFiles.componentPath("src//a.tsx") == "src/a.tsx", "component path loses a doubled slash")
        for bad in ["", "   ", "/abs/x.vue", "../x.vue", "src/../x.vue", "src/./x.vue", "src/${name}.vue", "src/a b.vue", "a\\b.vue"] {
            check(PrototypeFiles.componentPath(bad) == nil, "component path rejects \(bad.debugDescription)")
        }
        check(PrototypeFiles.componentLabel("src/components/OrderList.vue") == "OrderList", "component label is the file name without extension")
        check(PrototypeFiles.componentLabel("templates/index.html") == "index" && PrototypeFiles.componentLabel("Makefile") == "Makefile", "label without extension")
        check(PrototypeFiles.componentPage(for: "src/components/OrderList.vue") == "components/src-components-orderlist-vue.html", "isolated page name")
        check(PrototypeFiles.componentPage(for: "Äpp/Главная.svelte") == "components/pp-svelte.html", "isolated page name is ASCII only")
        check((try? PrototypeFiles.validate(path: PrototypeFiles.componentPage(for: "src/A.tsx"))) != nil, "isolated page is a valid site path")
        check(PrototypeFiles.componentMarker == "data-mv-component", "the marker attribute")

        // A component link must name a regular file of the sources (REQ-007: no link is invented).
    }

    func checkComponentSourceFiles() throws {
        let proj = FileManager.default.temporaryDirectory.appendingPathComponent("src-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: proj) }
        let file = proj.appendingPathComponent("src/components/OrderList.vue")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "<template/>".write(to: file, atomically: true, encoding: .utf8)
        check(PrototypeFiles.isSourceFile(root: proj, path: "src/components/OrderList.vue"), "an existing file")
        check(PrototypeFiles.isSourceFile(root: proj, path: "./src/components/OrderList.vue"), "the path is normalised first")
        check(!PrototypeFiles.isSourceFile(root: proj, path: "src/components/Missing.vue"), "a missing file")
        check(!PrototypeFiles.isSourceFile(root: proj, path: "src/components"), "a folder is not a component file")
        check(!PrototypeFiles.isSourceFile(root: proj, path: "../\(proj.lastPathComponent)/src/components/OrderList.vue")
              && !PrototypeFiles.isSourceFile(root: proj, path: file.path), "paths that climb out or are absolute")

        // Markers are read from HTML and from the scripts that build it, in every form the screen writers use.
    }

    func checkComponentMarkers() {
        let text = """
        <div data-mv-component="src/Header.vue"><span data-mv-component='src/Logo.vue'></span></div>
        App.h('section', {'data-mv-component': 'src/OrderList.vue'}, rows)
        el.setAttribute("data-mv-component", "src/Footer.vue"); x.setAttribute('data-mv-component', `src/${name}.vue`)
        <p data-mv-component="src/Header.vue">again</p> <b data-mv-component="../etc/passwd">bad</b>
        """
        check(PrototypeFiles.componentMarkers(in: text) == ["src/Header.vue", "src/Logo.vue", "src/OrderList.vue", "src/Footer.vue"],
              "markers: attribute, single quotes, attribute object, setAttribute; duplicates once; template and escapes skipped")
        check(PrototypeFiles.componentMarkers(in: "<div class=\"x\">no markers</div>").isEmpty, "no markers")

        // The component scan: plan and markup together, screens attributed by file, pages linked only when they exist.
    }

    func checkComponentScan() throws {
        let proj = FileManager.default.temporaryDirectory.appendingPathComponent("comp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: proj) }
        let site = PrototypeFiles.site(of: PrototypeFiles.folder(root: proj, slug: "shop"))
        try PrototypeFiles.apply(.init(files: [
            .init(path: "index.html", content: "<header data-mv-component=\"src/Shell.vue\"></header>\n<!--SCREENS-->"),
            .init(path: "app.js", content: "window.App = {};"),
            .init(path: "screens/orders.js", content: "App.register({render(){ return '<div data-mv-component=\"src/OrderList.vue\"><i data-mv-component=\"src/Badge.vue\"></i></div>'; }})"),
            .init(path: "screens/cart.js", content: "App.h('div', {'data-mv-component': 'src/Badge.vue'})"),
            .init(path: "components/src-orderlist-vue.html", content: "<main data-mv-component=\"src/OrderList.vue\"></main>"),
            .init(path: "components/src-stray-vue.html", content: "<main data-mv-component=\"src/Stray.vue\"></main>"),
        ]), to: site)
        let screens = [PrototypeFiles.ScreenRef(id: "orders", name: "Orders", components: ["src/OrderList.vue", "src/Planned.vue"]),
                       PrototypeFiles.ScreenRef(id: "cart", name: "Cart", components: ["./src/Planned.vue"])]
        let found = PrototypeFiles.components(in: site, screens: screens)
        check(found.map(\.path) == ["src/OrderList.vue", "src/Planned.vue", "src/Shell.vue", "src/Badge.vue"],
              "components: plan first in plan order, then markers in file order, each once: \(found.map(\.path))")
        check(found[0] == .init(path: "src/OrderList.vue", label: "OrderList", screens: ["Orders"], page: "components/src-orderlist-vue.html"),
              "a planned component gets its screens and its isolated page")
        check(found[1] == .init(path: "src/Planned.vue", label: "Planned", screens: ["Orders", "Cart"], page: nil),
              "a planned component without markup keeps both screens and has no page")
        check(found[2] == .init(path: "src/Shell.vue", label: "Shell", screens: [], page: nil), "a shell marker counts for no screen")
        check(found[3] == .init(path: "src/Badge.vue", label: "Badge", screens: ["Cart", "Orders"], page: nil),
              "a marker in two screen scripts lists both screens (file order)")
        check(!found.contains { $0.path == "src/Stray.vue" }, "a marker only in an isolated page is not a component")
        check(PrototypeFiles.components(in: site.appendingPathComponent("missing"), screens: []).isEmpty, "no site, no components")
        check(PrototypeFiles.components(in: site, screens: [.init(id: "x", name: "X", components: ["../out.vue", " "])]).map(\.path)
                == ["src/Shell.vue", "src/Badge.vue", "src/OrderList.vue"], "bad plan paths are dropped; markers stay in file order")

        // A restored version is scanned again: the manifest's screens and order are kept for what the files still mark,
        // a component the files no longer mention goes unless its isolated page is there, a new marker joins with no screens.
        let known: [PrototypeFiles.Component] = [
            .init(path: "src/Badge.vue", label: "Badge", screens: ["Cart", "Orders"]),
            .init(path: "src/Gone.vue", label: "Gone", screens: ["Orders"]),
            .init(path: "src/OrderList.vue", label: "OrderList", screens: ["Orders"], page: "components/src-orderlist-vue.html"),
            .init(path: "src/Planned.vue", label: "Planned", screens: ["Orders", "Cart"]),
        ]
        _ = try PrototypeFiles.apply(.init(files: [.init(path: "components/src-planned-vue.html", content: "<main data-mv-component=\"src/Planned.vue\"></main>")]), to: site)
        let rescanned = PrototypeFiles.rescanComponents(in: site, known: known)
        check(rescanned == [
            .init(path: "src/Badge.vue", label: "Badge", screens: ["Cart", "Orders"]),
            .init(path: "src/OrderList.vue", label: "OrderList", screens: ["Orders"], page: "components/src-orderlist-vue.html"),
            .init(path: "src/Planned.vue", label: "Planned", screens: ["Orders", "Cart"], page: "components/src-planned-vue.html"),
            .init(path: "src/Shell.vue", label: "Shell", screens: []),
        ], "rescan after a restore: \(rescanned)")
        check(PrototypeFiles.rescanComponents(in: site.appendingPathComponent("missing"), known: known).isEmpty, "no files, no components, whatever was known")

        // The manifest carries the components; an older prototype.json decodes with none.
    }

    func checkComponentManifest() throws {
        let proj = FileManager.default.temporaryDirectory.appendingPathComponent("cman-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: proj) }
        let folder = PrototypeFiles.folder(root: proj, slug: "shop")
        var m = PrototypeFiles.Manifest(title: "Shop", slug: "shop", brief: "", sources: ["web"], mode: .code)
        m.components = [.init(path: "web/src/A.vue", label: "A", screens: ["Home"], page: "components/web-src-a-vue.html"),
                        .init(path: "web/src/B.vue", label: "B")]
        try PrototypeFiles.saveManifest(m, in: folder)
        let loaded = PrototypeFiles.loadManifest(folder)
        check(loaded == m && loaded?.components.count == 2 && loaded?.components[1].page == nil, "manifest round trip keeps the components")
        let text = String(decoding: try Data(contentsOf: PrototypeFiles.manifestURL(of: folder)), as: UTF8.self)
        check(text.contains("\"components\"") && text.contains("\"page\" : \"components\\/web-src-a-vue.html\""), "components are stored under their key")
        try "{\"title\":\"Old\",\"slug\":\"shop\",\"mode\":\"code\",\"gaps\":[\"g\"]}".write(to: PrototypeFiles.manifestURL(of: folder), atomically: true, encoding: .utf8)
        let old = PrototypeFiles.loadManifest(folder)
        check(old?.components == [] && old?.gaps == ["g"] && old?.mode == .code, "a manifest without components decodes with none")

        // The implementation ZIP lives outside the committed prototype folder (DEC-006).
    }

    func checkExportArchivePath() {
        let root = URL(fileURLWithPath: "/proj")
        check(PrototypeFiles.exportsFolder == ".dde/exports/prototypes", "exports folder")
        check(PrototypeFiles.exportArchive(root: root, slug: "shop", version: 3).path == "/proj/.dde/exports/prototypes/shop-v3.zip", "export archive path")
        check(!PrototypeFiles.exportArchive(root: root, slug: "shop", version: 3).path.hasPrefix(PrototypeFiles.storage(root: root).path), "the archive is not under docs/prototypes")

        // The scope mapping the creator sheet and "Sync from code" share (REQ-006).
    }

    func checkCodeScopeMapping() {
        let root = URL(fileURLWithPath: "/proj")
        let detected: [PrototypeAI.CodeScope.Detected] = [
            (URL(fileURLWithPath: "/proj"), "proj", false),
            (URL(fileURLWithPath: "/proj/web/"), "web", false),
            (URL(fileURLWithPath: "/proj/apps/desktop"), "desktop", true),
            (URL(fileURLWithPath: "/elsewhere/app"), "stray", false),
        ]
        let whole = PrototypeAI.CodeScope(root: root, sources: [], detected: detected)
        check(whole.apps == [.init(path: "", label: "proj", isElectron: false), .init(path: "web", label: "web", isElectron: false),
                             .init(path: "apps/desktop", label: "desktop", isElectron: true)], "whole project: every app inside the root, relative paths: \(whole.apps)")
        let scoped = PrototypeAI.CodeScope(root: root, sources: ["apps"], detected: detected)
        check(scoped.apps.map(\.path) == ["", "apps/desktop"], "sources keep the root app and the apps inside them: \(scoped.apps.map(\.path))")
        check(PrototypeAI.CodeScope(root: root, sources: ["server"], detected: detected).apps.map(\.path) == [""], "only the root app holds an unrelated source")
        check(PrototypeAI.CodeScope(apps: []).apps.isEmpty && PrototypeAI.CodeScope().apps.isEmpty, "the plain initialisers stay")

        // The plan schema and parsing carry the components of each screen.
    }

    func checkPlanComponents() throws {
        let props = PrototypeSchemas.planSchema["properties"] as? [String: Any] ?? [:]
        let screenItem = (props["screens"] as? [String: Any])?["items"] as? [String: Any] ?? [:]
        let screenProps = screenItem["properties"] as? [String: Any] ?? [:]
        check(screenProps["components"] != nil && (screenItem["required"] as? [String] ?? []).contains("components"), "plan schema has components per screen")
        let answer: [String: Any] = ["screens": [["id": "orders", "name": "Orders", "components": [" ./src/OrderList.vue", "src/OrderList.vue", "../x.vue", ""]],
                                                 ["id": "home", "name": "Home"]]]
        let plan = try PrototypePlan(structured: answer, mode: .code)
        check(plan.screens[0].components == ["src/OrderList.vue"] && plan.screens[1].components.isEmpty, "plan components are normalised and unique")
        check(plan.json.contains("\"components\"") && plan.json.contains("OrderList.vue") && !plan.json.contains("x.vue"), "plan json carries the normalised components")
        check(try PrototypePlan(structured: answer).screens[0].components.isEmpty, "requirements mode has no components to link")

        // A plan component without a source file is not linked: it is a gap, once, and the writers never see it (REQ-007).
        let ghosts: [String: Any] = ["gaps": ["Posts to /api"], "screens": [
            ["id": "orders", "name": "Orders", "components": ["src/OrderList.vue", "src/Ghost.vue"]],
            ["id": "cart", "name": "Cart", "components": ["src/Ghost.vue", "src/Cart.vue"]]]]
        let checked = try PrototypePlan(structured: ghosts, mode: .code, sourceExists: { $0 != "src/Ghost.vue" })
        check(checked.screens.map(\.components) == [["src/OrderList.vue"], ["src/Cart.vue"]], "components without a file are dropped from every screen")
        check(checked.gaps == ["Posts to /api", "Component src/Ghost.vue named by the plan was not found in the sources"], "one gap per missing component: \(checked.gaps)")
        check(!checked.json.contains("Ghost"), "the plan json the writers see does not name it")

        // BUG-049: the shell is written in two parts, so no single answer has to carry index.html, app.js
        // and styles.css at once. Each part must know the other's contract and stay out of its files.
    }
}
