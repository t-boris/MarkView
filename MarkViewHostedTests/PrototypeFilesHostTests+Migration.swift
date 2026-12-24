import CryptoKit
import Foundation
import XCTest
import MarkViewCore
@testable import MarkView

@MainActor extension PrototypeFilesHostTests {
    func checkLegacyMigration() throws {
        let proj = FileManager.default.temporaryDirectory.appendingPathComponent("mig-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: proj) }
        let fm = FileManager.default
        func put(_ path: String, _ content: String = "x") throws {
            let url = proj.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: url, atomically: true, encoding: .utf8)
        }
        checkNothingToMigrate(proj: proj)
        try writeLegacyPrototypes(put: put)
        checkMigrationReport(proj: proj)
        checkMigratedFiles(proj: proj, fm: fm)
    }

    func checkNothingToMigrate(proj: URL) {
        check(PrototypeFiles.migrateLegacy(root: proj) == PrototypeFiles.MigrationReport(), "no legacy folder: nothing to do")
        check(PrototypeFiles.MigrationReport().summary == "nothing to migrate" && PrototypeFiles.MigrationReport().isEmpty, "empty report")
    }

    func writeLegacyPrototypes(put: (String, String) throws -> Void) throws {
        try put(".dde/prototypes/shop/prototype.json", "{\"title\":\"Shop\",\"slug\":\"shop\"}")
        try put(".dde/prototypes/shop/site/index.html", "<h1>shop</h1>")
        try put(".dde/prototypes/shop/versions/v1/index.html", "<h1>shop</h1>")
        // The implementation ZIPs an earlier app wrote inside the prototype must not be committed with it (DEC-006).
        try put(".dde/prototypes/shop/export/shop-v1.zip", "PK1")
        try put(".dde/prototypes/shop/export/shop-v2.zip", "PK2")
        try put(".dde/prototypes/shop/export/.DS_Store", "")
        try put(".dde/prototypes/desk/prototype.json", "{\"title\":\"Desk\",\"slug\":\"desk\"}")
        try put(".dde/prototypes/desk/site/index.html", "<h1>legacy desk</h1>")
        try put(".dde/prototypes/.DS_Store", "")
        try put(".dde/prototypes/stray.txt", "not a prototype")
        try put("docs/prototypes/desk/prototype.json", "{\"title\":\"Desk\",\"slug\":\"desk\"}")
        try put("docs/prototypes/desk/site/index.html", "<h1>new desk</h1>")
        // A ZIP whose name is already taken in the exports folder cannot move: its prototype stays and is reported.
        try put(".dde/prototypes/blog/prototype.json", "{\"title\":\"Blog\",\"slug\":\"blog\"}")
        try put(".dde/prototypes/blog/site/index.html", "<h1>blog</h1>")
        try put(".dde/prototypes/blog/export/blog-v1.zip", "PKold")
        try put(".dde/exports/prototypes/blog-v1.zip", "PKnew")
    }

    func checkMigrationReport(proj: URL) {
        let first = PrototypeFiles.migrateLegacy(root: proj)
        check(first == PrototypeFiles.MigrationReport(moved: ["shop"], conflicts: ["desk"],
                                                      failed: ["blog: .dde/exports/prototypes/blog-v1.zip already exists"],
                                                      exports: ["shop-v1.zip", "shop-v2.zip"]), "moves shop and its archives, leaves desk and blog: \(first)")
        check(first.summary == "moved shop to docs/prototypes; moved export archives to .dde/exports/prototypes: shop-v1.zip, shop-v2.zip; "
              + "left in .dde/prototypes (slug already in docs/prototypes): desk; could not move: blog: .dde/exports/prototypes/blog-v1.zip already exists",
              "report summary: \(first.summary)")
    }

    func checkMigratedFiles(proj: URL, fm: FileManager) {
        check(fm.fileExists(atPath: proj.appendingPathComponent("docs/prototypes/shop/versions/v1/index.html").path)
              && fm.fileExists(atPath: proj.appendingPathComponent("docs/prototypes/shop/site/index.html").path)
              && !fm.fileExists(atPath: proj.appendingPathComponent(".dde/prototypes/shop").path), "the whole folder moved")
        check((try? String(contentsOf: proj.appendingPathComponent(".dde/exports/prototypes/shop-v1.zip"), encoding: .utf8)) == "PK1"
              && (try? String(contentsOf: proj.appendingPathComponent(".dde/exports/prototypes/shop-v2.zip"), encoding: .utf8)) == "PK2",
              "the archives are in .dde/exports/prototypes")
        check(!fm.fileExists(atPath: proj.appendingPathComponent("docs/prototypes/shop/export").path), "no export folder reaches docs/prototypes")
        check((try? String(contentsOf: proj.appendingPathComponent("docs/prototypes/desk/site/index.html"), encoding: .utf8)) == "<h1>new desk</h1>"
              && (try? String(contentsOf: proj.appendingPathComponent(".dde/prototypes/desk/site/index.html"), encoding: .utf8)) == "<h1>legacy desk</h1>",
              "a conflict is left in place: neither copy is touched")
        check(fm.fileExists(atPath: proj.appendingPathComponent(".dde/prototypes/stray.txt").path), "files in the legacy folder are not moved or deleted")
        check(fm.fileExists(atPath: proj.appendingPathComponent(".dde/prototypes/blog/export/blog-v1.zip").path)
              && !fm.fileExists(atPath: proj.appendingPathComponent("docs/prototypes/blog").path)
              && (try? String(contentsOf: proj.appendingPathComponent(".dde/exports/prototypes/blog-v1.zip"), encoding: .utf8)) == "PKnew",
              "a prototype whose archive cannot move stays in .dde/prototypes with it; the existing archive is untouched")
        check(PrototypeFiles.existingSlugs(root: proj) == ["desk", "shop"], "the new storage lists both")
        let second = PrototypeFiles.migrateLegacy(root: proj)
        check(second == PrototypeFiles.MigrationReport(conflicts: ["desk"], failed: ["blog: .dde/exports/prototypes/blog-v1.zip already exists"]),
              "a second run moves nothing and reports the conflict and the failure again: \(second)")
        check(fm.fileExists(atPath: proj.appendingPathComponent("docs/prototypes/shop/site/index.html").path), "idempotent: shop stays")

        // DEC-003: a web interface is detected when the discovery found an app in the scope or the scope holds web-interface files.
    }

    func checkScopes() {
        checkWebInterfaceDetection()
        checkCodeModeScope()
    }

    func checkWebInterfaceDetection() {
        let files = PrototypeFiles.Inventory(entries: [.init(path: "index.html", bytes: 10)])
        check(PrototypeFiles.hasWebInterface(inventory: files, apps: [String]()), "web-interface files alone count (a static site)")
        check(PrototypeFiles.hasWebInterface(inventory: PrototypeFiles.Inventory(), apps: ["web"]), "a detected app alone counts")
        check(PrototypeFiles.hasWebInterface(inventory: files, apps: ["web"]), "both count")
        check(!PrototypeFiles.hasWebInterface(inventory: PrototypeFiles.Inventory(), apps: [String]()), "neither: refused")
        check(PrototypeFiles.hasWebInterface(inventory: PrototypeFiles.Inventory(entries: [], omitted: 3), apps: [String]()) == false,
              "an inventory with nothing listed is empty")

        // Code mode scope (DEC-003): nothing selected is the whole project; otherwise an app is in scope when it holds a
        // selected source or sits inside a selected folder.
    }

    func checkCodeModeScope() {
        check(PrototypeFiles.isInScope(appPath: "", sources: []) && PrototypeFiles.isInScope(appPath: "web", sources: []), "nothing selected: every app")
        check(PrototypeFiles.isInScope(appPath: "web", sources: ["web"]), "the selected folder is the app")
        check(PrototypeFiles.isInScope(appPath: "web", sources: ["web/"]) && PrototypeFiles.isInScope(appPath: "web/", sources: ["./web"]), "slashes and ./ are ignored")
        check(PrototypeFiles.isInScope(appPath: "web", sources: ["web/src/App.tsx"]), "a selected file inside the app")
        check(PrototypeFiles.isInScope(appPath: "apps/site", sources: ["apps"]), "an app inside the selected folder")
        check(PrototypeFiles.isInScope(appPath: "", sources: ["src/App.tsx"]), "the root app holds every selection")
        check(!PrototypeFiles.isInScope(appPath: "web", sources: ["server"]), "another folder is out of scope")
        check(!PrototypeFiles.isInScope(appPath: "web", sources: ["webapp"]), "a prefix that is not a folder is out of scope")
        check(!PrototypeFiles.isInScope(appPath: "web", sources: ["README.md", "docs"]), "files elsewhere are out of scope")
        check(PrototypeFiles.isInScope(appPath: "web", sources: ["server", "web/index.html"]), "one matching source is enough")
        check(PrototypeFiles.isInScope(appPath: "web", sources: [" ", ""]), "blank sources count as nothing selected")

        // MARK: - Components (REQ-007, DEC-005)

        // Component paths, labels and isolated page names.
    }
}
