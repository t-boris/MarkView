import XCTest
@testable import MarkViewCore

/// The links between a project's files, the same for the X-Ray and the Audit (BUG-163).
final class SourceLinksTests: XCTestCase {
    private func links(_ texts: [String: String], of path: String) -> [String] {
        let read = SourceLinks.read(texts: texts)
        let imports = (read.imports[path] ?? []).compactMap { found in found.file.map { "\(found.line) \(found.name) -> \($0)" } }
        let references = (read.references[path] ?? []).map { "\($0.line) \($0.name) -> \($0.file)" }
        return imports + references
    }

    func testAliasesOfTheNearestConfigurationAreFollowed() {
        let texts = [
            "packages/config/tsconfig.base.json": #"{ "compilerOptions": { "strict": true } }"#,
            "apps/admin/tsconfig.json": """
                {
                  // The alias of this app.
                  "extends": "../../packages/config/tsconfig.base.json",
                  "compilerOptions": { "paths": { "@/*": ["./*"], "@ui": ["./components/index.ts"], }, },
                }
                """,
            "apps/client/tsconfig.json": #"{ "compilerOptions": { "paths": { "@/*": ["./*"] } } }"#,
            "apps/admin/hooks/use-media.ts": "import {\n  Picker,\n} from '@/components/picker'\nimport { all } from '@ui'\nimport x from '@/gone'\n",
            "apps/admin/components/picker.tsx": "", "apps/admin/components/index.ts": "", "apps/client/components/picker.tsx": "",
            "apps/client/hooks/use.ts": "import { Picker } from '@/components/picker'\n",
            "tools/tsconfig.base.json": #"{ "compilerOptions": { "baseUrl": ".", "paths": { "lib/*": ["shared/*"] } } }"#,
            "tools/run/tsconfig.json": #"{ "extends": "../tsconfig.base" }"#,
            "tools/run/main.ts": "import a from 'lib/a'\nimport b from 'shared/b'\n", "tools/shared/a.ts": "", "tools/shared/b.ts": "",
        ]
        XCTAssertEqual(links(texts, of: "apps/admin/hooks/use-media.ts"),
                       ["3 @/components/picker -> apps/admin/components/picker.tsx", "4 @ui -> apps/admin/components/index.ts"])
        XCTAssertEqual(links(texts, of: "apps/client/hooks/use.ts"), ["1 @/components/picker -> apps/client/components/picker.tsx"],
                       "the same alias is another folder in another app")
        XCTAssertEqual(links(texts, of: "tools/run/main.ts"), ["1 lib/a -> tools/shared/a.ts", "2 shared/b -> tools/shared/b.ts"],
                       "an inherited configuration counts from its own folder")
    }

    func testPackagesOfTheWorkspaceAreFollowedToTheirSource() {
        let texts = [
            "packages/auth/package.json": #"{ "name": "@shop/auth", "exports": { ".": "./src/index.ts", "./staff": "./src/staff/index.ts" } }"#,
            "packages/db/package.json": #"{ "name": "@shop/db", "main": "dist/index.js", "exports": { ".": { "types": "./dist/index.d.ts", "default": "./dist/index.js" }, "./x/*": "./dist/x/*.js" } }"#,
            "packages/auth/src/index.ts": "", "packages/auth/src/staff/index.ts": "", "packages/db/src/index.ts": "", "packages/db/src/x/a.ts": "",
            "services/core/main.ts": """
                import { a } from '@shop/auth'
                import { s } from '@shop/auth/staff'
                import { d } from '@shop/db'
                import { x } from '@shop/db/x/a'
                import React from 'react-dom/client'
                """,
        ]
        XCTAssertEqual(links(texts, of: "services/core/main.ts"), [
            "1 @shop/auth -> packages/auth/src/index.ts", "2 @shop/auth/staff -> packages/auth/src/staff/index.ts",
            "3 @shop/db -> packages/db/src/index.ts", "4 @shop/db/x/a -> packages/db/src/x/a.ts",
        ])
        XCTAssertEqual(SourceLinks.read(texts: texts).imports["services/core/main.ts"]?.last?.target, .package("react-dom"))
    }

    func testAGoPackageBelongsToTheInnermostModule() {
        let texts = [
            "packages/go/go.mod": "module example.com/go\n", "packages/go/tape/go.mod": "module example.com/go/tape\n",
            "packages/go/prices/prices.go": "package prices\n", "packages/go/tape/reader/reader.go": "package reader\n",
            "services/risk/go.mod": "module example.com/risk\n",
            "services/risk/main.go": "package main\n\nimport (\n\t\"fmt\"\n\t\"example.com/go/prices\"\n\tr \"example.com/go/tape/reader\"\n)\n",
        ]
        XCTAssertEqual(links(texts, of: "services/risk/main.go"), [
            "5 example.com/go/prices -> packages/go/prices/prices.go", "6 example.com/go/tape/reader -> packages/go/tape/reader/reader.go",
        ])
    }

    func testANestedTypeIsNotTheTypeOfTheLanguageWithItsName() {
        let texts = [
            "App/Codec.swift": "enum Codec {\n    struct Decoder {\n        struct Failure {}\n    }\n}\n",
            "App/Model.swift": "struct Model: Decodable {\n    init(from decoder: Decoder) throws {}\n}\n",
            "App/Reader.swift": "final class Reader {\n    var codec = Codec.Decoder()\n}\n",
            "App/Codec+Read.swift": "extension Codec {\n    func read() -> Decoder { Decoder() }\n}\n",
        ]
        XCTAssertEqual(links(texts, of: "App/Model.swift"), [], "Swift's own Decoder")
        XCTAssertEqual(links(texts, of: "App/Reader.swift"), ["2 Codec -> App/Codec.swift", "2 Codec.Decoder -> App/Codec.swift"])
        XCTAssertEqual(links(texts, of: "App/Codec+Read.swift"),
                       ["1 Codec -> App/Codec.swift", "2 Decoder -> App/Codec.swift", "2 Decoder -> App/Codec.swift"],
                       "inside the outer type its nested type needs no qualifier")
    }

    func testAPackageCannotUseTheAppAndTheAppUsesWhatItImports() {
        let texts = [
            "Packages/Kit/Package.swift": "// swift-tools-version: 5.9\n",
            "Packages/Kit/Sources/Kit/Store.swift": "public struct Store {}\nstruct Report { let handle: Handle }\n",
            "App/Handle.swift": "struct Handle {}\n",
            "App/Screen.swift": "import Kit\nstruct Screen { let store: Store }\n",
            "App/Other.swift": "struct Other { let store: Store; let handle: App.Handle }\n",
        ]
        XCTAssertEqual(links(texts, of: "Packages/Kit/Sources/Kit/Store.swift"), [], "the package does not see the app")
        XCTAssertEqual(links(texts, of: "App/Screen.swift"), ["1 Kit -> Packages/Kit/Sources/Kit/Store.swift",
                                                              "2 Store -> Packages/Kit/Sources/Kit/Store.swift"])
        XCTAssertEqual(links(texts, of: "App/Other.swift"), [], "a file that does not import the package names another Store")
    }

    func testWordsThatOnlyLookLikeAType() {
        let texts = [
            "App/Handle.swift": "struct Handle {}\nprivate struct Row {}\nstruct Value {}\n",
            "App/Pattern.swift": "let route = raw.firstMatch(of: #/http:\\/\\/(Handle|HandleFunc)/#)\nlet other = kind.Handle\n",
            "App/Box.swift": "struct Box<Value> {\n    let value: Value\n    func map<Handle>(_ make: (Value) -> Handle) {}\n}\n",
            "App/List.swift": "struct List {\n    struct Handle {}\n    let handle: Handle\n    let row: Row\n}\n",
            "App/Real.swift": "struct Real { let handle: Handle }\n",
        ]
        XCTAssertEqual(links(texts, of: "App/Pattern.swift"), [], "a word of a regex, and a member")
        XCTAssertEqual(links(texts, of: "App/Box.swift"), [], "generic parameters")
        XCTAssertEqual(links(texts, of: "App/List.swift"), [], "its own nested type, and another file's private one")
        XCTAssertEqual(links(texts, of: "App/Real.swift"), ["1 Handle -> App/Handle.swift"])
    }

    func testJavaAndKotlinTypesAreFollowed() {
        let texts = [
            "src/a/Order.java": "package a;\npublic class Order {\n    public static class Line {}\n}\n",
            "src/b/Shop.kt": "package b\nimport a.Order\nclass Shop {\n    companion object { val x = 1 }\n    val line: Order.Line? = null\n}\n",
            "src/c/Use.java": "package c;\nclass Use { b.Shop shop; }\n",
        ]
        XCTAssertEqual(links(texts, of: "src/b/Shop.kt"), ["2 Order -> src/a/Order.java", "5 Order -> src/a/Order.java", "5 Order.Line -> src/a/Order.java"])
        XCTAssertEqual(links(texts, of: "src/c/Use.java"), ["2 Shop -> src/b/Shop.kt"])
    }

    /// The Audit reports what the links say, and says how much of the code it looked at.
    func testAViolationThroughAnAliasIsReportedAndUncheckedCodeIsCounted() {
        let texts = [
            "app/tsconfig.json": #"{ "compilerOptions": { "paths": { "@/*": ["./*"] } } }"#,
            "app/hooks/use.ts": "import { Picker } from '@/ui/picker'\n", "app/ui/picker.tsx": "export const Picker = 1\n",
            "app/loose.ts": "", "bin/run.sh": "echo\n",
        ]
        let files = texts.keys.sorted().compactMap { CodeAudit.measure(path: $0, text: texts[$0] ?? "")?.file }
        let rules = AuditRules(layers: [AuditLayer(name: "Logic", paths: ["app/hooks/**"], reason: "It holds no screen."),
                                        AuditLayer(name: "UI", paths: ["app/ui/**"])])
        let check = AuditLayers.check(rules, files: files, dependencies: AuditLayers.read(texts: texts))
        XCTAssertEqual(check.violations.map { "\($0.path):\($0.line) \($0.layers): \($0.what)" }, ["app/hooks/use.ts:1 Logic → UI: imports @/ui/picker"])
        XCTAssertEqual(check.coverage, AuditLayerCoverage(checked: 2, files: 4))
        XCTAssertEqual(check.notCovered, ["Shell"])
        XCTAssertEqual(try AuditRules.parse(Data(rules.text().utf8)).get(), rules, "the reason of a layer is saved with it")
        XCTAssertEqual(AuditLayersDraft(rules).rules, rules, "and an edit keeps it")
    }

    /// Page scripts share functions through `window` without imports.
    func testScriptsSharingANamespaceOnWindowAreLinked() {
        let texts = [
            "a/model.js": "(function (A) {\n  Object.assign(A, { post });\n  function post() {}\n})(window.App = {});\n",
            "b/view.js": "(function (A) {\n  const { post } = A;\n  post();\n})(window.App);\n",
            "c/kit.js": "(function (global) {\n  global.bridgeKit = { send() {} };\n})(window);\n",
            "d/use.js": "bridgeKit.send();\n",
            "e/shared.js": "const pageState = { size: 1 };\n",
            "f/nav.js": "(function (page) {\n  page.size = 2;\n})(pageState);\n",
        ]
        let index = SourceCodeIndex.analyze(texts: texts)
        let found = index.relations.filter { $0.kind == .references }.map { "\($0.source.filePath) -> \($0.targetPath)" }
        XCTAssertEqual(Set(found), ["b/view.js -> a/model.js", "d/use.js -> c/kit.js", "f/nav.js -> e/shared.js"])
    }

    func testALayerComesFromWhatTheCodeTouches() {
        let index = SourceCodeIndex.analyze(texts: [
            "Store.swift": "struct Store { func keep(_ data: Data, at url: URL) throws { try data.write(to: url) } }",
            "Plain.swift": "struct Plain { let value: Int }",
            "Rules.swift": "struct Rules {\n    func validate(_ value: Int) -> Bool {\n        value > 0\n    }\n}",
        ])
        XCTAssertEqual(index.technicalRole(in: "Store.swift"), "data")
        XCTAssertEqual(index.technicalRole(in: "Rules.swift"), "domain")
        XCTAssertNil(index.technicalRole(in: "Plain.swift"))
    }
}
