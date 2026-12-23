import Foundation
import JavaScriptCore
import XCTest
import MarkViewCore
@testable import MarkView

@MainActor extension PrototypeStaticHostTests {
    func checkInventoryAndLinking(work: URL) throws {
        try checkStyleInventory(work: work)
        try checkCrowdedInventory(work: work)
        try checkOriginalFolderIsReserved(work: work)
        checkStylesheetReferences()
        checkLinkInsertion()
    }

    func checkStyleInventory(work: URL) throws {
        // MARK: - Inventory

        let proj = work.appendingPathComponent("inventory")
        for path in ["app/src/widgets/OptionDesk.tsx", "app/src/widgets/PositionMonitor.tsx", "app/src/theme/variables.css",
                     "app/src/App.tsx",
                     // tests, stories, mocks and declarations: counted, never listed
                     "app/src/widgets/__tests__/OptionDesk.test.tsx", "app/src/widgets/OptionDesk.spec.ts", "app/src/types.d.ts",
                     "app/src/Button.stories.tsx", "app/tests/helper.ts", "app/src/__mocks__/api.ts", "app/src/data.mock.ts"] {
            try put(proj, path, String(repeating: "a", count: path.contains("widgets/") ? 4000 : 100))
        }
        let inv = PrototypeFiles.inventory(root: proj, sources: ["app"])
        check(Set(inv.entries.map(\.path)) == ["app/src/widgets/OptionDesk.tsx", "app/src/widgets/PositionMonitor.tsx",
                                                 "app/src/theme/variables.css", "app/src/App.tsx"], "tests, stories, mocks and .d.ts files are not listed")
        check(inv.tests == 7, "they are counted (\(inv.tests))")
        check(inv.lines.contains("Tests, stories and mocks left out: 7 files."), "the listing says how many were left out")
        check(PrototypeFiles.isTestPath("src/a/__tests__/x.ts") && PrototypeFiles.isTestPath("src/x.test.tsx") && PrototypeFiles.isTestPath("e2e/login.ts")
              && !PrototypeFiles.isTestPath("src/widgets/Latest.tsx") && !PrototypeFiles.isTestPath("src/contest/Page.tsx"),
              "test paths are told from words that only contain 'test'")
        check(inv.lines.contains("app/src/widgets/ (2 files, 8 KB)") && inv.lines.contains("- OptionDesk.tsx (4000 bytes)"),
              "a block per folder, with the file count and size")
    }

    func checkCrowdedInventory(work: URL) throws {
        // The shape of the BUG-050 failure: hundreds of small files sort before the widgets and used to fill the cap.
        let proj = work.appendingPathComponent("crowded")
        for n in 0..<300 { try put(proj, String(format: "src/components/C%03d.tsx", n), String(repeating: "a", count: 200)) }
        for n in 0..<12 { try put(proj, String(format: "src/widgets/W%02d.tsx", n), String(repeating: "a", count: 6000)) }
        for name in ["variables", "topbar", "dockview"] { try put(proj, "src/theme/\(name).css", String(repeating: "a", count: 300)) }
        let all = PrototypeFiles.inventory(root: proj, sources: ["src"], limit: 1000)
        check(all.entries.count == 315 && all.omitted == 0, "under the cap everything is listed")
        let capped = PrototypeFiles.inventory(root: proj, sources: ["src"], limit: 40)
        let widgets = capped.entries.filter { $0.path.contains("/widgets/") }.count
        let styles = capped.entries.filter { $0.path.hasSuffix(".css") }.count
        check(capped.entries.count == 40 && capped.omitted == 275, "the cap holds: \(capped.entries.count) listed, \(capped.omitted) omitted")
        check(widgets == 12 && styles == 3, "past the cap the alphabet decides nothing: all widgets (\(widgets)) and stylesheets (\(styles)) stay")
        check(capped.omittedByFolder == ["src/components": 275], "the dropped files are the smallest of the crowded folder: \(capped.omittedByFolder)")
        check(capped.lines.contains("(+275 smaller files of this folder not listed)") && capped.lines.last == "+275 more files not listed",
              "the listing says where files were dropped")
        let first = capped.lines.firstIndex { $0.hasPrefix("src/components/") }, later = capped.lines.firstIndex { $0.hasPrefix("src/widgets/") }
        check(first != nil && later != nil && first! < later!, "folders are listed in path order")
    }

    func checkOriginalFolderIsReserved(work: URL) throws {
        // MARK: - The original folder is the app's, not the assistant's

        let site = work.appendingPathComponent("site")
        try put(site, "index.html", "<p>x</p>")
        try put(site, "original/theme/vars.css", ":root{--a:1}")
        check(PrototypeFiles.read(site: site).map(\.path) == ["index.html"], "the assistant is not shown the copied originals")
        var rejected = false
        do { _ = try PrototypeFiles.validate(path: "original/theme/vars.css") } catch { rejected = true }
        check(rejected, "the assistant cannot write into original/")
        check((try? PrototypeFiles.validate(path: "screens/original.js")) == "screens/original.js", "a file merely named original is fine")
    }

    func checkStylesheetReferences() {
        // MARK: - References in a stylesheet

        let css = """
        @import './base.css';
        @import url("https://fonts.example/f.css");
        @import url(other.css) screen;
        @font-face { src: url('./fonts/Open%20Sans.ttf?v=1#iefix') format('truetype'), url(fonts/a.woff2); }
        .a { background: url(../img/bg.png); background-image: url( "../img/two.png" ); }
        .b { background: url(data:image/png;base64,AAAA); cursor: url(#frag); width: var(--w); }
        .c { background: url(../img/bg.png); }
        """
        let found = PrototypeStyles.references(in: css)
        check(found == ["./base.css", "https://fonts.example/f.css", "other.css", "./fonts/Open%20Sans.ttf", "fonts/a.woff2", "../img/bg.png",
                        "../img/two.png"], "references, in order, without data:, fragments or repeats: \(found)")
        check(PrototypeStyles.isExternal("https://x/y.css") && PrototypeStyles.isExternal("//cdn/x.css") && !PrototypeStyles.isExternal("./x.css"),
              "network references are told from local ones")
    }

    func checkLinkInsertion() {
        // MARK: - Linking

        let page = "<html><head><title>t</title><link rel=\"stylesheet\" href=\"styles.css\"></head><body></body></html>"
        let linked = PrototypeStyles.insertLinks(into: page, hrefs: ["original/theme/vars.css", "original/my styles/a.css"])
        check(linked == "<html><head><title>t</title><link rel=\"stylesheet\" href=\"original/theme/vars.css\">\n"
              + "<link rel=\"stylesheet\" href=\"original/my%20styles/a.css\">\n<link rel=\"stylesheet\" href=\"styles.css\"></head><body></body></html>",
              "links go before styles.css, in order, with spaces encoded")
        check(PrototypeStyles.insertLinks(into: "<head></head>", hrefs: ["original/a.css"]) == "<head><link rel=\"stylesheet\" href=\"original/a.css\">\n</head>",
              "without a styles.css link they go before </head>")
        check(PrototypeStyles.insertLinks(into: "<h1>x</h1>", hrefs: ["original/a.css"]) == nil, "a page with neither place is refused")
        check(PrototypeStyles.insertLinks(into: "<h1>x</h1>", hrefs: []) == "<h1>x</h1>", "nothing to link leaves the page alone")
    }
}
