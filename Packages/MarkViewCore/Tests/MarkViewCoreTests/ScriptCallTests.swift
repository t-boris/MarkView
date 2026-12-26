import XCTest
@testable import MarkViewCore

final class ScriptCallTests: XCTestCase {
    func testCallsFollowImportedNamesDefaultExportsBarrelsAndRenderedComponents() throws {
        let sources = [
            "server/history.ts": "export async function readChanges() { return [] }",
            "server/accounts.ts": "export function listAccounts() { return [] }",
            "server/index.ts": "export * from \"./accounts\"",
            "components/Shell.tsx": "export default function Shell() { return <div/> }",
            "components/Icon.tsx": "export function Icon() { return <svg/> }",
            "app/page.tsx": """
                import Shell from "../components/Shell"
                import { Icon } from "../components/Icon"
                import { readChanges as changes } from "../server/history"
                import { listAccounts } from "../server"

                export default async function Page() {
                  await changes()
                  listAccounts()
                  return <Shell><Icon name="x" /></Shell>
                }
                """,
        ]
        let index = try SourceCodeIndex.snapshot(root: URL(fileURLWithPath: "/tmp/script-calls"), texts: sources, scope: "xray")

        let called = Set(index.relations.filter { $0.kind == .calls && $0.source.filePath == "app/page.tsx" }.map(\.targetPath))
        XCTAssertEqual(called, ["server/history.ts", "server/accounts.ts", "components/Shell.tsx", "components/Icon.tsx"])
    }
}
