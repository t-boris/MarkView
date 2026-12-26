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

    func testTheDocumentationFolderIsNotReadAsCode() {
        XCTAssertTrue(ProjectPaths.isNotProgramCode("docs/features/tags/preview/preview.js"))
        XCTAssertTrue(ProjectPaths.isNotProgramCode("docs/examples/server.ts"))
        XCTAssertFalse(ProjectPaths.isNotProgramCode("docs/features/tags/overview.md"))
        XCTAssertFalse(ProjectPaths.isNotProgramCode("src/app/docs/page.tsx"))
    }
}
