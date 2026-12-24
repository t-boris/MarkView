import Foundation
import JavaScriptCore
import XCTest
import MarkViewCore
@testable import MarkView

final class PrototypeStaticHostTests: XCTestCase {
    /// The source files a planned screen of these tests points at.
    struct ScreenSources {
        var evidence: [String] = []
        var components: [String] = []
    }

    @MainActor func testEmbedded() throws {
        checkShellAndStyleContracts()
        checkScreenPromptsAndEffort()
        try checkIsolatedPage()
        checkCoverage()
        checkUncoveredListing()
        checkReadLog()
        print("PrototypeEmbeddedTests hosted checks: \(checks)")
        XCTAssertEqual(failures, 0)
    }

    var failures = 0
    var checks = 0

    func check(_ ok: Bool, _ name: String) {
        print((ok ? "ok   " : "FAIL ") + name)
        checks += 1
        if !ok { failures += 1 }
    }

    func screen(_ id: String, route: String? = nil, embedded: Bool = false, hosts: [String] = [],
                sources: ScreenSources = .init()) -> PrototypeAI.PlannedScreen {
        PrototypeAI.PlannedScreen(id: id, name: id.capitalized, route: route ?? "/" + id, purpose: "", evidence: sources.evidence,
                                  components: sources.components, embedded: embedded, hosts: hosts)
    }

    func inventoryEntry(_ path: String, _ bytes: Int) -> PrototypeFiles.InventoryEntry { .init(path: path, bytes: bytes) }

    func checkShellAndStyleContracts() {
        // MARK: - Shell and styles contracts

        let plain = PrototypePrompts.shellSystem(language: "")
        let widgets = PrototypePrompts.shellSystem(language: "", widgets: true)
        check(!plain.contains("renderScreen") && !plain.contains("embedded"), "a plan without widgets gets the shell prompt it always had")
        for phrase in ["`App.renderScreen(id, extra)`", "`embedded: true`", "`hosts`", "exactly one such screen exists", "no navigation list",
                       "never throws", "without `App.start()`", "accepts an element or an HTML string as `body`", "Visiting the route of an embedded screen"] {
            check(widgets.contains(phrase), "the widget shell prompt says: \(phrase)")
        }
        check(widgets.hasPrefix(plain.components(separatedBy: "Keep app.js under 60 KB").first ?? "?"), "the widget paragraph is added, nothing else changes before it")

        let design = PrototypePrompts.stylesSystem(language: "")
        let bridge = PrototypePrompts.stylesSystem(language: "", originals: true)
        check(design.contains("design tokens as CSS variables") && !design.contains("small bridge"), "without original styles styles.css is still a design system")
        for phrase in ["small bridge", "already copied into the prototype", "Do not write a design system", "`var(--…)`", "under 8 KB", "`app-header`"] {
            check(bridge.contains(phrase), "the bridge prompt says: \(phrase)")
        }
    }

    func checkScreenPromptsAndEffort() {
        // MARK: - Screen prompts and effort

        let host = screen("workspace", hosts: ["order-list", "settings"], sources: .init(evidence: ["src/Shell.tsx"]))
        let widget = screen("order-list", route: "/widgets/order-list", embedded: true, sources: .init(evidence: ["src/OrderList.tsx"], components: ["src/OrderList.tsx"]))
        let modal = screen("settings", route: "/modals/settings", embedded: true, sources: .init(evidence: ["src/Settings.tsx"]))
        let page = screen("about", sources: .init(evidence: ["src/About.tsx"]))
        check([host, widget, modal].allSatisfy { PrototypePrompts.screenEffort($0) == "medium" } && PrototypePrompts.screenEffort(page) == "low",
              "hosts, widgets and modals run at medium effort, an ordinary page at low")
        let large = PrototypePrompts.largeSourceBytes
        check([host, widget, modal].allSatisfy { PrototypePrompts.screenEffort($0, sourceBytes: large - 1) == "medium" && PrototypePrompts.screenEffort($0, sourceBytes: large) == "high" },
              "a host, widget or modal whose evidence is \(large) bytes or more runs at high effort (BUG-059)")
        check(PrototypePrompts.screenEffort(page, sourceBytes: 10 * large) == "low", "an ordinary page stays at low effort however large its source is")
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("effort-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: folder.appendingPathComponent("src"), withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            try? Data(count: 30_000).write(to: folder.appendingPathComponent("src/OrderList.tsx"))
            try? Data(count: 15_000).write(to: folder.appendingPathComponent("src/Extra.tsx"))
            let sized = screen("order-list", embedded: true, sources: .init(evidence: ["src/OrderList.tsx", "src/Extra.tsx", "src/Gone.tsx"]))
            check(PrototypePrompts.evidenceBytes(sized, root: folder) == 45_000, "the evidence size adds up the files that exist and counts a missing one as nothing")
            check(PrototypePrompts.evidenceBytes(screen("about"), root: folder) == 0, "a screen without evidence has no size")
        }
        check(PrototypePrompts.isModal(modal) && !PrototypePrompts.isModal(widget) && !PrototypePrompts.isModal(host), "a modal is told by its route")

        func prompt(_ s: PrototypeAI.PlannedScreen, hosted: [PrototypeAI.PlannedScreen] = [], mode: PrototypeFiles.Mode = .code) -> String {
            PrototypePrompts.screenPrompt(plan: "{}", screen: s, foundation: [], failure: nil,
                                          options: .init(mode: mode, originalStyles: ["a.css"], hosted: hosted))
        }
        let widgetPrompt = prompt(widget)
        for phrase in ["a widget rendered inside another screen", "`App.renderScreen('order-list')` in the host's panel", "register it with `embedded: true`",
                       "no page header", "Read the whole source file with your tools, not an excerpt", "every file of the same widget that it imports",
                       "- src/OrderList.tsx"] {
            check(widgetPrompt.contains(phrase), "the widget prompt says: \(phrase)")
        }
        check(!widgetPrompt.contains("HOST of the window"), "a widget is not told it is a host")
        check(prompt(modal).contains("a modal rendered inside another screen") && prompt(modal).contains("in the host's dialog"), "the modal prompt says dialog")
        let hostPrompt = prompt(host, hosted: [widget, modal])
        for phrase in ["HOST of the window", "- order-list — Order-List (/widgets/order-list)", "- settings — Settings (/modals/settings)",
                       "`App.renderScreen(id)` for each", "A docking library of the original is not available", "Do not re-implement a widget",
                       "`App.modal({title, body: App.renderScreen(id)})`", "registers with `embedded: false`"] {
            check(hostPrompt.contains(phrase), "the host prompt says: \(phrase)")
        }
        check(!prompt(page).contains("rendered inside another screen") && !prompt(page).contains("HOST of the window"), "an ordinary page gets neither")
        check(!prompt(widget, mode: .requirements).contains("rendered inside another screen"), "requirements mode never does")
    }

    func checkIsolatedPage() throws {
        // MARK: - The isolated page

        let html = PrototypeEmbedded.page(screenID: "order-list", name: "Order <list> & \"co\"", componentPath: "src/Order \"List\".tsx",
                                          links: ["original/theme/vars.css", "original/my styles/a.css"])
        check(html.hasPrefix("<!doctype html>") && html.contains("<meta charset=\"utf-8\">") && html.contains("name=\"viewport\""), "a complete document")
        check(html.contains("<link rel=\"stylesheet\" href=\"../original/theme/vars.css\">\n<link rel=\"stylesheet\" href=\"../original/my%20styles/a.css\">\n<link rel=\"stylesheet\" href=\"../styles.css\">"),
              "the original stylesheets come first, one level up, before styles.css")
        let order = ["../data.js", "../app.js", "../screens/order-list.js", "App.renderScreen(\"order-list\")"].compactMap { html.range(of: $0)?.lowerBound }
        check(order.count == 4 && order == order.sorted(), "data, shell, the screen, then the mount")
        check(html.contains("<title>Order &lt;list&gt; &amp; &quot;co&quot; · src/Order &quot;List&quot;.tsx</title>")
              && html.contains("data-mv-component=\"src/Order &quot;List&quot;.tsx\""), "name and path are escaped")
        check(!html.contains("App.start()"), "the page never starts the shell")
        let hostile = PrototypeEmbedded.page(screenID: "x\"</script><b>", name: "n", componentPath: "p.tsx", links: [])
        check(hostile.contains("App.renderScreen(\"x\\\"<\\/script><b>\")") && !hostile.contains("</script><b>"), "an odd id cannot close the script")
        check(PrototypeEmbedded.page(screenID: "a", name: "n", componentPath: "p.tsx", links: []).contains("<link rel=\"stylesheet\" href=\"../styles.css\">\n</head>"),
              "no original styles, only styles.css")

        // It lands where the component scan expects an isolated page and is a path the writer may use.
        let site = FileManager.default.temporaryDirectory.appendingPathComponent("mv-embedded-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: site) }
        try FileManager.default.createDirectory(at: site.appendingPathComponent("screens"), withIntermediateDirectories: true)
        try "App.register({id:'a', render(){ return '<div data-mv-component=\"src/A.tsx\"></div>'; }});".write(to: site.appendingPathComponent("screens/a.js"), atomically: true, encoding: .utf8)
        let wanted = PrototypeFiles.componentPage(for: "src/A.tsx")
        _ = try PrototypeFiles.apply(PrototypeFiles.Change(files: [PrototypeFiles.File(path: wanted, content: PrototypeEmbedded.page(screenID: "a", name: "A", componentPath: "src/A.tsx", links: []))]), to: site)
        let found = PrototypeFiles.components(in: site, screens: [PrototypeFiles.ScreenRef(id: "a", name: "A")])
        check(found.count == 1 && found[0].path == "src/A.tsx" && found[0].page == wanted && found[0].screens == ["A"], "the component scan links the page: \(found)")
    }

    func checkCoverage() {
        // MARK: - Coverage

        let inventory = PrototypeFiles.Inventory(entries: [
            inventoryEntry("src/Big.tsx", 14_000), inventoryEntry("src/Mid.tsx", 6_000), inventoryEntry("src/Small.ts", 2_048), inventoryEntry("src/Tiny.tsx", 2_047),
            inventoryEntry("src/a.css", 90_000), inventoryEntry("src/data.json", 50_000), inventoryEntry("src/page.html", 3_000), inventoryEntry("src/util.js", 9_000),
        ])
        let screens = [screen("one", sources: .init(evidence: ["./src/Big.tsx", " src/page.html "], components: ["src/Mid.tsx"])), screen("two", sources: .init(evidence: ["src/missing.tsx"]))]
        let cov = PrototypeEmbedded.coverage(inventory: inventory, screens: screens, read: ["src/util.js", "node_modules/x/index.js"])
        check(cov?.total == 5 && cov?.covered == 4, "UI source files of 2 KB or more only (css, json and tiny files are not counted): \(String(describing: cov))")
        check(cov?.uncovered.map(\.path) == ["src/Small.ts"] && cov?.coveredBytes == 32_000 && cov?.totalBytes == 34_048,
              "evidence, components and reads count, './' and spaces are ignored")
        check(cov?.percent == 80, "percent")
        check(cov?.sentence == "Coverage: the build named or read 4 of 5 UI source files of 2 KB or more (80%, 32 KB of 34 KB). Not covered, largest first: src/Small.ts (2 KB).",
              "the sentence: \(cov?.sentence ?? "nil")")
    }

    func checkUncoveredListing() {
        var many: [PrototypeFiles.InventoryEntry] = []
        for n in 0..<12 { many.append(inventoryEntry(String(format: "src/F%02d.tsx", n), 3_000 + n * 100)) }
        many.append(inventoryEntry("src/Same.tsx", 3_000))
        let none = PrototypeEmbedded.coverage(inventory: PrototypeFiles.Inventory(entries: many), screens: [], read: [])
        check(none?.covered == 0 && none?.uncovered.first?.path == "src/F11.tsx" && none?.uncovered.last?.path == "src/Same.tsx"
              && none?.uncovered.dropLast().last?.path == "src/F00.tsx", "uncovered files are listed largest first, equal sizes by path")
        check(none?.sentence.contains("(src/F11.tsx (4 KB)") == false && none?.sentence.hasSuffix(", and 5 more.") == true
              && none?.sentence.contains("src/F04.tsx") == true && none?.sentence.contains("src/F03.tsx") == false, "eight files are named, the rest counted: \(none?.sentence ?? "nil")")
        check(PrototypeEmbedded.coverage(inventory: PrototypeFiles.Inventory(entries: [inventoryEntry("a.css", 9_999), inventoryEntry("b.tsx", 100)]), screens: [], read: []) == nil,
              "nothing to measure, no figure")
        check(PrototypeEmbedded.normalised("/proj/src/a.tsx", root: "/proj") == "src/a.tsx" && PrototypeEmbedded.normalised(" ./src/a.tsx ") == "src/a.tsx",
              "paths are normalised")
    }

    func checkReadLog() {
        // MARK: - The read log

        let log = PrototypeEmbedded.ReadLog()
        DispatchQueue.concurrentPerform(iterations: 400) { n in log.add("src/f\(n % 100).tsx") }
        check(log.all.count == 100, "the log is safe to share between side-by-side runs")

        let seen = PrototypeEmbedded.ReadLog()
        let tracker = PrototypeProgressTracker(root: URL(fileURLWithPath: "/proj"), reading: "the code", onRead: { seen.add($0) }, emit: { _ in })
        tracker.handle(.read("/proj/src/Widget.tsx"))
        tracker.handle(.read("/elsewhere/x.ts"))
        tracker.handle(.search("q"))
        check(seen.all == ["src/Widget.tsx", "/elsewhere/x.ts"], "the tracker reports what the assistant read, relative to the project: \(seen.all.sorted())")
    }
    @MainActor func testShellStructure() throws {
        let work = fm.temporaryDirectory.appendingPathComponent("mv-structure-tests-" + UUID().uuidString)
        defer { try? fm.removeItem(at: work) }
        checkStructureStylesheet()
        checkStructureLink()
        try checkApplyingStructure(work: work)
        try checkStructureOwnership(work: work)
        checkStructureContract()
        print("PrototypeShellStructureTests hosted checks: \(checks)")
        XCTAssertEqual(failures, 0)
    }

    let fm = FileManager.default

    func put(_ root: URL, _ path: String, _ content: String) throws {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    func text(_ root: URL, _ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }

    let structureShell = """
    <!DOCTYPE html>
    <html lang="en">
    <head>
      <meta charset="UTF-8">
      <link rel="stylesheet" href="original/theme/variables.css">
      <link rel="stylesheet" href="styles.css">
    </head>
    <body>
      <div id="app"></div>
      <script src="app.js"></script>
    </body>
    </html>
    """

    func checkStructureStylesheet() {
        // MARK: - The stylesheet

        let rules = PrototypeShellStructure.css
            .replacingOccurrences(of: "/\\*[\\s\\S]*?\\*/", with: "", options: .regularExpression)
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        check(!rules.isEmpty && rules.allSatisfy { $0.hasPrefix(":where(") }, "every rule has zero specificity (:where), so any stylesheet overrides it")
        for selector in ["html, body", "body", "#app", ".app-main", ".app-main-single", ".app-screen-fill", ".app-load"] {
            check(rules.contains { $0.hasPrefix(":where(\(selector))") }, "a rule for \(selector)")
        }
        check(rules.contains { $0.hasPrefix(":where(html, body)") && $0.contains("height: 100%") }, "the page has a definite height")
        check(rules.contains { $0.hasPrefix(":where(#app)") && $0.contains("flex-direction: column") && $0.contains("height: 100%") }, "#app is a flex column as tall as the page")
        check(rules.contains { $0.hasPrefix(":where(.app-main)") && $0.contains("flex: 1 1 auto") && $0.contains("min-height: 0") }, "app-main takes the rest, with min-height 0")
        check(PrototypeShellStructure.href == "markview/structure.css", "the stylesheet lives in the folder MarkView owns")
    }

    func checkStructureLink() {
        // MARK: - The link

        check(!PrototypeShellStructure.isLinked(structureShell), "a shell without the link is not linked")
        let linked = PrototypeShellStructure.linked(structureShell)
        check(linked != nil && PrototypeShellStructure.isLinked(linked!), "linked() links it")
        check(linked.map { $0.contains("<link rel=\"stylesheet\" href=\"markview/structure.css\">\n<link rel=\"stylesheet\" href=\"styles.css\">") } == true,
              "the link goes right before the shell's own stylesheet, after the originals")
        check(linked.map { PrototypeShellStructure.linked($0) == $0 } == true, "linking twice changes nothing")
        check(linked.map { PrototypeShellStructure.authored($0) == structureShell } == true, "authored() gives back the shell exactly as written")
        check(PrototypeShellStructure.authored(structureShell) == structureShell, "authored() leaves a shell without the link alone")
        let headOnly = "<html><head><title>x</title></head><body></body></html>"
        check(PrototypeShellStructure.linked(headOnly).map { $0.contains("markview/structure.css") && $0.range(of: "</head>") != nil } == true,
              "a head without a styles.css link gets it before </head>")
        check(PrototypeShellStructure.linked("<div></div>") == nil, "a page with neither place cannot be linked")
    }

    func checkApplyingStructure(work: URL) throws {
        // MARK: - A site

        let site = work.appendingPathComponent("site")
        try fm.createDirectory(at: site, withIntermediateDirectories: true)
        check(!PrototypeShellStructure.needsApplying(site: site), "no index.html: nothing to apply")
        check((try? PrototypeShellStructure.ensure(site: site)) == .unlinkable, "no index.html: unlinkable")

        try put(site, "index.html", structureShell)
        try put(site, "styles.css", ".app-main{flex:1}")
        check(PrototypeShellStructure.needsApplying(site: site), "a shell without the structure needs it")
        check((try? PrototypeShellStructure.ensure(site: site)) == .applied, "ensure applies it")
        check(text(site, "markview/structure.css") == PrototypeShellStructure.css, "the stylesheet is written")
        check(text(site, "index.html").map(PrototypeShellStructure.isLinked) == true, "index.html links it")
        check(text(site, "styles.css") == ".app-main{flex:1}", "the assistant's styles.css is untouched")
        check(!PrototypeShellStructure.needsApplying(site: site), "a shell with the structure does not need it")
        check((try? PrototypeShellStructure.ensure(site: site)) == .current, "ensure is idempotent")

        try put(site, "markview/structure.css", "/* edited */")
        check(PrototypeShellStructure.needsApplying(site: site), "an out-of-date copy needs it")
        check((try? PrototypeShellStructure.ensure(site: site)) == .applied && text(site, "markview/structure.css") == PrototypeShellStructure.css,
              "ensure writes it again")

        let dropped = work.appendingPathComponent("dropped")
        try fm.createDirectory(at: dropped, withIntermediateDirectories: true)
        try put(dropped, "index.html", structureShell)
        try PrototypeShellStructure.ensure(site: dropped)
        try put(dropped, "index.html", structureShell)   // a revision rewrote index.html without the link
        check(PrototypeShellStructure.needsApplying(site: dropped), "a revision that dropped the link needs it again")
        check((try? PrototypeShellStructure.ensure(site: dropped)) == .applied && text(dropped, "index.html").map(PrototypeShellStructure.isLinked) == true,
              "and gets it back")
    }

    func checkStructureOwnership(work: URL) throws {
        // MARK: - Owned by MarkView, not by the assistant

        let site = work.appendingPathComponent("owned")
        try fm.createDirectory(at: site, withIntermediateDirectories: true)
        try put(site, "index.html", structureShell)
        try put(site, "styles.css", "body{}")
        try PrototypeShellStructure.ensure(site: site)
        check(!PrototypeFiles.read(site: site).contains { $0.path.hasPrefix("markview/") }, "the assistant does not read the folder")
        check(PrototypeFiles.read(site: site).map(\.path) == ["index.html", "styles.css"], "its files are only the author's")
        check((try? PrototypeFiles.validate(path: "markview/structure.css")) == nil, "the assistant cannot write to it")
        check((try? PrototypeFiles.validate(path: "original/a.css")) == nil, "nor to original/")
        check((try? PrototypeFiles.validate(path: "screens/markview.js")) != nil, "a screen that merely has the name is fine")

        // Adding the structure is not an edit of the shell: the fingerprints do not move.
        let bare = work.appendingPathComponent("bare")
        try fm.createDirectory(at: bare, withIntermediateDirectories: true)
        try put(bare, "index.html", structureShell)
        try put(bare, "styles.css", "body{}")
        let before = PrototypeBaseline.siteFingerprints(site: bare)
        try PrototypeShellStructure.ensure(site: bare)
        check(PrototypeBaseline.siteFingerprints(site: bare) == before, "linking the structure does not change a fingerprint")
        try put(bare, "index.html", (text(bare, "index.html") ?? "") + "<!-- edited -->")
        check(PrototypeBaseline.siteFingerprints(site: bare)["index.html"] != before["index.html"], "a real edit of index.html still does")
    }

    func checkStructureContract() {
        // MARK: - What the writers are told

        let contract = PrototypeShellStructure.contract
        for phrase in [PrototypeShellStructure.href, "`html`, `body` and `#app`", "`app-main`", "`app-main-single`", "`app-screen-fill`", "`app-load`", "zero specificity"] {
            check(contract.contains(phrase), "the contract says: \(phrase)")
        }
        check(PrototypePrompts.shellSystem(language: "", ownsStructure: true).contains(contract), "the shell prompt of a prototype from code carries it")
        check(PrototypePrompts.stylesSystem(language: "", ownsStructure: true).contains(contract), "the styles prompt carries it")
        check(PrototypePrompts.stylesSystem(language: "", originals: true, ownsStructure: true).contains(contract), "so does the bridge prompt")
        check(!PrototypePrompts.shellSystem(language: "").contains(PrototypeShellStructure.href)
              && !PrototypePrompts.stylesSystem(language: "").contains(PrototypeShellStructure.href)
              && !PrototypePrompts.stylesSystem(language: "", originals: true).contains(PrototypeShellStructure.href),
              "a prompt that does not ask for it says nothing about it")
        check(PrototypePrompts.shellSystem(language: "", widgets: true).contains("panel body"), "the widget contract still tells hosts to give a widget a box")
    }
    @MainActor func testTailwind() throws {
        let work = fm.temporaryDirectory.appendingPathComponent("mv-tailwind-tests-" + UUID().uuidString)
        defer { try? fm.removeItem(at: work) }
        checkTailwindText(work: work)
        try checkTailwindSite(work: work)
    }

    let tailwindShell = """
    <!DOCTYPE html>
    <html lang="en">
    <head>
      <meta charset="UTF-8">
      <link rel="stylesheet" href="markview/structure.css">
      <link rel="stylesheet" href="original/app/globals.css">
      <link rel="stylesheet" href="styles.css">
    </head>
    <body><div id="app"></div><script src="app.js"></script></body>
    </html>
    """

    let script = Data("/* the browser build */ window.tailwindStub = true;\n".utf8)
    @MainActor func testStyles() throws {
        let work = fm.temporaryDirectory.appendingPathComponent("mv-styles-tests-" + UUID().uuidString)
        defer { try? fm.removeItem(at: work) }
        try checkInventoryAndLinking(work: work)
        try checkVerbatimCopy(work: work)
        try checkPackagesAndLimit(work: work)
        try checkPlanAndPrompts()
    }
}
