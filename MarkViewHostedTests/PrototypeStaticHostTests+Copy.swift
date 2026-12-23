import Foundation
import JavaScriptCore
import XCTest
import MarkViewCore
@testable import MarkView

@MainActor extension PrototypeStaticHostTests {
    func checkVerbatimCopy(work: URL) throws {
        // MARK: - The verbatim copy

        let proj = work.appendingPathComponent("app")
        let site = work.appendingPathComponent("proto/site")
        try writeStyleSources(proj: proj, work: work)
        try fm.createDirectory(at: site, withIntermediateDirectories: true)

        let copied = PrototypeStyles.copy(styles: ["./src/theme/variables.css", "src/theme/variables.css", "src/topbar.css", "../outside.css", "/etc/x.css",
                                                   "src/nope.css", "src/styles.scss", ".git/hooks.css", "docs/prototypes/old/site/x.css",
                                                   "src/huge.css", "src/link.css", "src/theme"], root: proj, site: site)
        let original = site.appendingPathComponent("original")
        func same(_ relative: String) -> Bool {
            (try? Data(contentsOf: original.appendingPathComponent(relative))) == (try? Data(contentsOf: proj.appendingPathComponent(relative)))
                && fm.fileExists(atPath: original.appendingPathComponent(relative).path)
        }
        checkCopiedStylesheets(copied: copied, original: original, same: same)
        checkCopyGaps(copied: copied)
        checkCopyingAgain(proj: proj, site: site, same: same)
    }

    func writeStyleSources(proj: URL, work: URL) throws {
        let variables = """
        @import './base.css';
        @font-face { font-family: 'Open Sans'; src: url('./fonts/Open%20Sans.ttf?v=1') format('truetype'); }
        @font-face { font-family: 'Web'; src: url(https://fonts.example/web.woff2); }
        :root { --bg: #1e1f22; background: url(../img/bg.png); }
        .x { background: url(missing.png); } .y { background: url(/abs.png); } .z { background: url(data:image/png;base64,AAAA); }
        """
        try put(proj, "src/theme/variables.css", variables)
        try put(proj, "src/theme/base.css", "body { margin: 0; background: url(./fonts/Open Sans.ttf); }".replacingOccurrences(of: "Open Sans", with: "Open%20Sans"))
        try put(proj, "src/theme/fonts/Open Sans.ttf", "FONTBYTES")
        try put(proj, "src/img/bg.png", "PNGBYTES")
        try put(proj, "src/topbar.css", ".bar { color: red; }")
        try put(proj, "src/styles.scss", "$a: 1;")
        try put(proj, ".git/hooks.css", "x")
        try put(proj, "docs/prototypes/old/site/x.css", "x")
        try put(proj, "src/huge.css", String(repeating: "a", count: PrototypeStyles.maxStyleBytes + 1))
        let outside = work.appendingPathComponent("outside.css")
        try ".secret{}".write(to: outside, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: proj.appendingPathComponent("src/link.css"), withDestinationURL: outside)
    }

    func checkCopiedStylesheets(copied: PrototypeStyles.Copied, original: URL, same: (String) -> Bool) {
        check(same("src/theme/variables.css") && same("src/topbar.css"), "the listed stylesheets are copied byte for byte, at the same relative path")
        check(copied.links == ["original/src/theme/variables.css", "original/src/topbar.css"], "links, in the planner's order, once each: \(copied.links)")
        check(same("src/theme/base.css") && copied.stylesheets.contains("src/theme/base.css") && !copied.links.contains("original/src/theme/base.css"),
              "an @import is copied too, and left to the browser to load")
        check(same("src/theme/fonts/Open Sans.ttf") && same("src/img/bg.png") && Set(copied.assets) == ["src/theme/fonts/Open Sans.ttf", "src/img/bg.png"],
              "fonts and images are found through %20 and ../ and copied: \(copied.assets)")
        check(!fm.fileExists(atPath: original.appendingPathComponent("src/huge.css").path) && !fm.fileExists(atPath: original.appendingPathComponent("src/link.css").path)
              && !fm.fileExists(atPath: original.appendingPathComponent(".git").path) && !fm.fileExists(atPath: original.appendingPathComponent("docs").path)
              && !fm.fileExists(atPath: original.appendingPathComponent("src/styles.scss").path),
              "over-size, symlinked-out, hidden, prototype and non-CSS files are not copied")
    }

    func checkCopyGaps(copied: PrototypeStyles.Copied) {
        let gaps = copied.gaps.joined(separator: "\n")
        for (needle, what) in [("../outside.css named by the plan is not inside the project", "outside the project"),
                               ("src/nope.css named by the plan was not found", "missing file"),
                               ("src/styles.scss is not plain CSS", "scss"),
                               ("src/huge.css is", "over the size limit"),
                               ("src/link.css named by the plan is not inside the project", "a symlink out of the project"),
                               ("src/theme/variables.css loads 1 resource from the network", "a network font"),
                               ("src/theme/variables.css refers to 2 files that could not be found in the project (missing.png, /abs.png)", "unresolved references")] {
            check(gaps.contains(needle), "gap: \(what)")
        }
        check(!gaps.contains("data:"), "a data: URL is not a gap")
    }

    func checkCopyingAgain(proj: URL, site: URL, same: (String) -> Bool) {
        // A site that is copied again replaces what was there (Sync from code clears it first, but a retry must not stack files).
        let again = PrototypeStyles.copy(styles: ["src/topbar.css"], root: proj, site: site)
        check(again.links == ["original/src/topbar.css"] && same("src/topbar.css"), "copying again overwrites")
        check(PrototypeStyles.copy(styles: [], root: proj, site: site).isEmpty, "no styles, nothing copied")
    }

    func checkPackagesAndLimit(work: URL) throws {
        // A stylesheet of an installed package (pnpm layout) that a listed stylesheet imports by its bare name (Dockview's own CSS).
        let proj = work.appendingPathComponent("packages")
        let site = work.appendingPathComponent("packages-site")
        try writePackageStylesheets(proj: proj, site: site, work: work)
        checkPackageCopy(proj: proj, site: site, work: work)
        try checkCopyLimit(work: work)
    }

    func writePackageStylesheets(proj: URL, site: URL, work: URL) throws {
        try fm.createDirectory(at: site, withIntermediateDirectories: true)
        let store = proj.appendingPathComponent("app/node_modules/.pnpm/pkg@1.0.0/node_modules/pkg")
        try put(store, "dist/styles/pkg.css", "@import \"./sub.css\";\n.pkg { background: url(../img/i.png); }")
        try put(store, "dist/styles/sub.css", ".sub { color: red; }")
        try put(store, "dist/img/i.png", "PNG")
        try fm.createSymbolicLink(at: proj.appendingPathComponent("app/node_modules/pkg"), withDestinationURL: store)
        try put(proj, "app/src/theme/overrides.css", "@import 'pkg/dist/styles/pkg.css';\n@import \"~pkg/dist/styles/sub.css\";\n.mine { color: blue; }")
        try put(proj, "app/src/main.css", ".main { color: green; }")
        let outside = work.appendingPathComponent("outside-pkgs")
        try put(outside, "evil/evil.css", ".evil{}")
        try fm.createDirectory(at: proj.appendingPathComponent("app/node_modules"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: proj.appendingPathComponent("app/node_modules/evil"), withDestinationURL: outside.appendingPathComponent("evil"))
        try put(proj, "app/src/escape.css", "@import 'pkg/../../../outside.css';\n@import 'evil/evil.css';\n@import 'missing-pkg/x.css';")
    }

    func checkPackageCopy(proj: URL, site: URL, work: URL) {
        let copied = PrototypeStyles.copy(styles: ["app/src/theme/overrides.css", "app/src/main.css", "app/src/escape.css"], root: proj, site: site)
        let original = site.appendingPathComponent("original")
        func text(_ path: String) -> String? { try? String(contentsOf: original.appendingPathComponent(path), encoding: .utf8) }
        check(text("node_modules/pkg/dist/styles/pkg.css")?.contains(".pkg") == true, "a package stylesheet is copied under node_modules/<specifier>")
        check(text("node_modules/pkg/dist/styles/sub.css") == ".sub { color: red; }" && text("node_modules/pkg/dist/img/i.png") == "PNG",
              "what the package stylesheet imports and loads keeps the package's own layout, not the pnpm store path")
        check(copied.links == ["original/node_modules/pkg/dist/styles/pkg.css", "original/node_modules/pkg/dist/styles/sub.css",
                               "original/app/src/theme/overrides.css", "original/app/src/main.css", "original/app/src/escape.css"],
              "package stylesheets are linked before the listed one that imports them, once: \(copied.links)")
        check(!fm.fileExists(atPath: original.appendingPathComponent("app/node_modules").path) && !fm.fileExists(atPath: original.appendingPathComponent("evil").path)
              && !fm.fileExists(atPath: original.appendingPathComponent("node_modules/evil").path), "no store path is reproduced and a package linked out of the project is refused")
        check(copied.gaps.contains { $0.contains("app/src/escape.css refers to 3 files that could not be found") },
              "an escaping specifier, a package outside the project and a missing package are gaps: \(copied.gaps)")
        check(copied.gaps.count == 1 && copied.assets == ["node_modules/pkg/dist/img/i.png"], "nothing else is reported: \(copied.gaps)")
    }

    func checkCopyLimit(work: URL) throws {
        // Too many files stop at the limit, with one gap, not an error.
        let proj = work.appendingPathComponent("many")
        let site = work.appendingPathComponent("many-site")
        try fm.createDirectory(at: site, withIntermediateDirectories: true)
        var css = ""
        for n in 0..<(PrototypeStyles.maxFiles + 20) {
            try put(proj, "img/i\(n).png", "p")
            css += ".i\(n){background:url(../img/i\(n).png)}\n"
        }
        try put(proj, "css/a.css", css)
        let copied = PrototypeStyles.copy(styles: ["css/a.css"], root: proj, site: site)
        check(copied.totalFiles == PrototypeStyles.maxFiles, "the copy stops at \(PrototypeStyles.maxFiles) files (copied \(copied.totalFiles))")
        check(copied.gaps.filter { $0.contains("stopped at its size limit") }.count == 1, "one gap names the limit")
    }
}
