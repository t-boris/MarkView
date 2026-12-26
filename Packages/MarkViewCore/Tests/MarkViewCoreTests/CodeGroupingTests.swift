import XCTest
@testable import MarkViewCore

final class CodeGroupingTests: XCTestCase {
    func testPagesThatOnlyUseSharedFilesAreGroupedAndSharedErrorsNameNothing() throws {
        var sources = [
            "lib/shared.ts": "export class SharedError extends Error {}\nexport function shared() {}",
            "orders/store.ts": "export class OrderBook {}\nexport function orders() {}",
            "orders/api.ts": "import { orders } from \"./store\"\nexport function api() { orders() }",
        ]
        for i in 0..<10 {
            sources["pages/p\(i).ts"] = "import { shared } from \"../lib/shared\"\nexport function page\(i)() { shared() }"
        }
        let index = try SourceCodeIndex.snapshot(root: URL(fileURLWithPath: "/tmp/grouping"), texts: sources, scope: "xray")

        let grouped = Set(index.groups.flatMap(\.paths))
        XCTAssertEqual(Set(sources.keys).subtracting(grouped), [], "every file with a resolved link belongs somewhere")
        XCTAssertFalse(index.groups.contains { $0.name == "SharedError" })
    }

    private func groups(_ texts: [String: String]) -> [IndexedSourceGroup] {
        SourceCodeIndex.analyze(texts: texts.filter { !$0.key.hasSuffix("package.json") },
                                configurations: texts.filter { $0.key.hasSuffix("package.json") }).groups
    }

    private func part(of path: String, in groups: [IndexedSourceGroup]) -> IndexedSourceGroup? {
        groups.first { $0.paths.contains(path) }
    }

    func testAQueryTiesCodeToTheSchemaAndAnUnusedSchemaStaysOutside() {
        let texts = [
            "db/chat.sql": "CREATE TABLE chat.message (\n  id int -- FROM nowhere\n);",
            "db/old.sql": "CREATE TABLE legacy.thing (id int);",
            "api/send.ts": "import { clean } from \"./clean\"\nexport function send() { clean(); db.query(`SELECT 1 FROM chat.message`) }",
            "api/clean.ts": "export function clean() {}",
        ]
        let found = groups(texts)
        XCTAssertEqual(part(of: "db/chat.sql", in: found)?.id, part(of: "api/send.ts", in: found)?.id)
        XCTAssertNil(part(of: "db/old.sql", in: found))
    }

    func testALibraryTwoPackagesDeclareIsItsOwnPartAndNamesNoFeature() {
        let use = { (name: String) in "import { NumberInput } from \"../../../packages/ui/number\"\nimport { load } from \"./data\"\nexport function \(name)() { NumberInput(); load() }" }
        let texts = [
            "package.json": "{\"name\": \"root\"}",
            "packages/ui/package.json": "{\"name\": \"@x/ui\"}",
            "packages/ui/number.ts": "export function NumberInput() {}",
            "apps/a/package.json": "{\"name\": \"a\", \"dependencies\": {\"@x/ui\": \"*\"}}",
            "apps/b/package.json": "{\"name\": \"b\", \"dependencies\": {\"@x/ui\": \"*\"}}",
            "apps/a/quote.ts": use("quote"), "apps/a/data.ts": "export function load() {}",
            "apps/b/order.ts": use("order"), "apps/b/data.ts": "export function load() {}",
        ]
        let found = groups(texts)
        XCTAssertEqual(part(of: "packages/ui/number.ts", in: found)?.name, "@x/ui")
        XCTAssertEqual(part(of: "packages/ui/number.ts", in: found)?.paths, ["packages/ui/number.ts"])
        XCTAssertNotEqual(part(of: "apps/a/quote.ts", in: found)?.id, part(of: "apps/b/order.ts", in: found)?.id)
    }

    func testCodeTwoPartsUseWithoutBeingUsedBackIsSharedAndOneUserKeepsItsOwn() {
        var texts = ["lib/log.ts": "export function log() {}"]
        for area in ["orders", "users"] {
            texts["\(area)/store.ts"] = "import { log } from \"../lib/log\"\nexport function \(area)Store() { log() }"
            texts["\(area)/api.ts"] = "import { \(area)Store } from \"./store\"\nimport { log } from \"../lib/log\"\nexport function api() { \(area)Store(); log() }"
        }
        let found = groups(texts)
        XCTAssertEqual(part(of: "lib/log.ts", in: found)?.name, "Shared code")
        XCTAssertNotEqual(part(of: "orders/api.ts", in: found)?.id, part(of: "users/api.ts", in: found)?.id)
        XCTAssertEqual(part(of: "orders/store.ts", in: found)?.id, part(of: "orders/api.ts", in: found)?.id)
    }

    func testAWordFewTypesCarryDoesNotNameAPart() {
        var texts: [String: String] = [:]
        let names = ["NumberBounds", "NumberOptions", "NumberProps", "Quote", "Proposal", "Revision", "Draft", "Line"]
        for (index, name) in names.enumerated() {
            let later = names.indices.filter { $0 > index }
            let imports = later.map { "import { f\($0) } from \"./m\($0)\"\n" }.joined()
            texts["q/m\(index).ts"] = imports + "export class \(name) {}\nexport function f\(index)() { \(later.map { "f\($0)()" }.joined(separator: "; ")) }"
        }
        let found = groups(texts)
        XCTAssertEqual(found.count, 1)
        XCTAssertFalse(found[0].name.hasPrefix("Number"), found[0].name)
    }

    func testATestBelongsWithWhatItTestsAndNeverFormsItsOwnPart() {
        let texts = [
            "a/order.ts": "import { price } from \"./price\"\nexport function order() { price() }",
            "a/price.ts": "export function price() {}",
            "tests/order.test.ts": "import { it } from \"vitest\"\nimport { order } from \"../a/order\"\nimport { kit } from \"./kit\"\nexport function check() { kit(); order() }",
            "tests/kit.ts": "export function kit() {}",
        ]
        let found = groups(texts)
        XCTAssertEqual(part(of: "tests/order.test.ts", in: found)?.id, part(of: "a/order.ts", in: found)?.id)
    }

    func testAPieceTiedOnlyByCommonCodeJoinsThePartThatWorksWithTheSameCode() {
        var texts = ["lib/pay.ts": "export function pay() {}", "lib/log.ts": "export function log() {}"]
        for area in ["refund", "charge", "profile"] {
            let shared = area == "profile" ? "log" : "pay"
            texts["\(area)/screen.ts"] = "import { \(area)Model } from \"./model\"\nimport { \(shared) } from \"../lib/\(shared)\"\nimport { log } from \"../lib/log\"\nexport function \(area)() { \(area)Model(); \(shared)(); log() }"
            texts["\(area)/model.ts"] = "export function \(area)Model() {}"
        }
        let found = groups(texts)
        XCTAssertEqual(part(of: "refund/screen.ts", in: found)?.id, part(of: "charge/screen.ts", in: found)?.id)
    }

    func testTheDocumentationFolderIsNotReadAsCode() {
        XCTAssertTrue(ProjectPaths.isNotProgramCode("docs/features/tags/preview/preview.js"))
        XCTAssertTrue(ProjectPaths.isNotProgramCode("docs/examples/server.ts"))
        XCTAssertFalse(ProjectPaths.isNotProgramCode("docs/features/tags/overview.md"))
        XCTAssertFalse(ProjectPaths.isNotProgramCode("src/app/docs/page.tsx"))
    }
}

final class LivingPartNamesTests: XCTestCase {
    func testPartsTakeTheGivenNamesAndTwoPartsNeverShareOne() {
        let groups = ["TagCard", "HeaderAccount", "journal"].map {
            IndexedSourceGroup(id: "system:" + $0, name: $0, paths: [$0 + ".ts"], evidence: [])
        }
        let names = LivingPartNames(names: ["system:TagCard": "Family records", "system:HeaderAccount": "Family records"])
        XCTAssertEqual(names.apply(to: groups).map(\.name), ["Family records", "Family records · HeaderAccount", "journal"])
    }

    func testAPartIsAskedAgainOnlyWhenWhatItHoldsChanges() {
        let part = LivingPartNames.Part(id: "system:a", units: ["A (a.ts)"], functions: ["run"])
        var names = LivingPartNames()
        names.record(["system:a": "Running"], for: [part])
        XCTAssertEqual(names.missing([part]), [])
        let changed = LivingPartNames.Part(id: "system:a", units: ["A (a.ts)"], functions: ["run", "stop"])
        XCTAssertEqual(names.missing([changed]), [changed])
    }
}
