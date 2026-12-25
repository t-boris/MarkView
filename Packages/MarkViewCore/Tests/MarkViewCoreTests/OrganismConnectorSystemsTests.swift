import XCTest
@testable import MarkViewCore

/// Client behavior establishes external adapters, including adapters that also store data or sign requests.
final class OrganismConnectorSystemsTests: XCTestCase {
    private static func connector(_ package: String, _ body: String) -> String {
        "package \(package)\n\nimport (\n    \"net/http\"\n    \"database/sql\"\n)\n\n\(body)\n"
    }

    private static let files: [String: String] = [
        "go.mod": "module example.com/hub\n",
        "internal/connectors/telegram/store.go": connector("telegram", "func Save(db *sql.DB) { db.Exec(\"INSERT INTO chats (id) VALUES ($1)\", 1) }"),
        "internal/connectors/telegram/client.go": connector("telegram", "func Send() { http.Post(\"https://api.telegram.org\", \"\", nil) }"),
        "internal/connectors/x/oauth.go": "package x\nimport \"net/http\"\nfunc OAuthURL(clientID string) { http.Get(\"https://api.x.com/oauth/\" + clientID) }\n",
        "internal/connectors/x/token.go": "package x\n\nimport \"crypto/hmac\"\n\nfunc sign(key []byte) { hmac.New(nil, key) }\n",
        "internal/connectors/reddit/client.go": "package reddit\n\nimport \"net/http\"\n\nfunc Posts() { http.Get(\"https://reddit.com\") }\n",
        "internal/connectors/auth/guard.go": "package auth\n\nimport \"golang.org/x/crypto/bcrypt\"\n\nfunc Check(a, b []byte) { bcrypt.CompareHashAndPassword(a, b) }\n",
        "internal/connectors/store/store.go": "package store\n\nimport \"database/sql\"\n\nfunc Save(db *sql.DB) { db.Exec(\"INSERT INTO runs (id) VALUES (1)\") }\n",
        "internal/planner/plan.go": "package planner\n\n// Plan never touches an OAuth token or a jwt.\nfunc Plan() string { return \"sign in with OAuth first\" }\n",
    ]

    private func organs() throws -> [String: OrganismOrganAnatomy] {
        let base = OrganismModelBuilder.buildFromFiles(snapshotId: OrganismSnapshotIdentity.liveWorkspaceId(), sourceKind: .liveWorkspace,
                                                       gitRevision: String(repeating: "0", count: 40), files: Self.files)
        return try XCTUnwrap(OrganismAnatomyAnalyzer.enrich(model: base, files: Self.files).anatomy).organs
    }

    func testExternalClientsAreAdaptersWhenTheyAlsoStoreDataOrSignRequests() throws {
        let organs = try organs()
        for name in ["telegram", "x", "reddit"] {
            XCTAssertEqual(organs["mod:internal/connectors/\(name)"]?.system, .respiratory, name)
        }
        // What they use is said, not drawn as another kind.
        XCTAssertTrue(try XCTUnwrap(organs["mod:internal/connectors/telegram"]).organRole.hasSuffix(" · stores data"))
        XCTAssertTrue(try XCTUnwrap(organs["mod:internal/connectors/x"]).organRole.hasSuffix(" · handles sign-in or keys"))
        XCTAssertFalse(try XCTUnwrap(organs["mod:internal/connectors/reddit"]).organRole.contains("·"))
    }

    func testAModuleNamedAsSomethingElseKeepsItsOwnSystem() throws {
        let organs = try organs()
        XCTAssertEqual(organs["mod:internal/connectors/auth"]?.system, .immune)
        XCTAssertEqual(organs["mod:internal/connectors/store"]?.system, .digestive)
    }

    /// The manifest names the package and identifies its source entry point.
    func testAPackageIsNamedByItsManifest() throws {
        var files = ["packages/unrelated/package.json": #"{ "name": "@shop/auth", "exports": "./src/index.ts" }"#,
                     "packages/unrelated/src/index.ts": "export const session = 1\n"]
        for user in ["admin", "client", "portal", "billing"] { files["services/\(user)/main.ts"] = "import { session } from '@shop/auth'\n" }
        let base = OrganismModelBuilder.buildFromFiles(snapshotId: OrganismSnapshotIdentity.liveWorkspaceId(), sourceKind: .liveWorkspace,
                                                       gitRevision: String(repeating: "0", count: 40), files: files)
        let organs = try XCTUnwrap(OrganismAnatomyAnalyzer.enrich(model: base, files: files).anatomy).organs
        XCTAssertEqual(organs["mod:packages/unrelated/src"]?.system, .immune)
    }

    func testCommentsAndTextsAreNotSecurityCode() throws {
        XCTAssertEqual(try organs()["mod:internal/planner"]?.system, .nervous)
        var hints = OrganismCodeHints()
        hints.absorb(text: "// jwt and golang.org/x/crypto\nlet hint = \"OAuth\"\n", filePath: "a/Hint.swift", language: "swift")
        XCTAssertEqual(hints.securityFiles, 0)
        hints.absorb(text: "let token = OAuthToken()\n", filePath: "a/Token.swift", language: "swift")
        hints.absorb(text: "import \"golang.org/x/crypto/bcrypt\"\n", filePath: "a/pass.go", language: "go")
        XCTAssertEqual(hints.securityFiles, 2)
    }
}
