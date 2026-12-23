import XCTest
@testable import MarkViewCore

/// Project Audit, REQ-004: layers declared in a rules file, the dependency rule checked against what the files use, and a
/// layering proposed for a project that has none.
final class AuditLayersTests: XCTestCase {
    private let texts: [String: String] = [
        "App/Domain/Order.swift": "import Foundation\nimport SwiftUI\nstruct Order {\n    let price: Price\n}\n",
        "App/Domain/Price.swift": """
            import Foundation
            struct Price {
                // PriceCache in a comment and "ProductView" in a string are not uses.
                func cached() -> Int { PriceCache.shared.value(for: "ProductView") }
                func stored() -> Bool { UserDefaults.standard.bool(forKey: "x") }
            }
            """,
        "App/Storage/PriceCache.swift": "import Foundation\nimport CoreData\nfinal class PriceCache {\n    static let shared = PriceCache()\n"
            + "    func value(for key: String) -> Int { Order(price: Price()).price.cached() }\n}\n",
        "App/Storage/Price+Format.swift": "extension Price {\n    var text: String { \"\" }\n}\n",
        "App/UI/ProductView.swift": "import SwiftUI\nstruct ProductView: View {\n    let order: Order\n    let cache = PriceCache.shared\n}\n",
        "AppTests/OrderTests.swift": "import XCTest\nfinal class OrderTests: XCTestCase {\n    let view = ProductView(order: Order(price: Price()))\n}\n",
        "Scripts/tool.swift": "struct Tool {}\n",
        "src/domain/cart.ts": "import { Toast } from '../components/Toast'\nimport fs from 'node:fs'\nimport { total } from './total.js'\n"
            + "export const cart = () => total()\n",
        "src/domain/total.ts": "export const total = () => 1\n",
        "src/components/Toast.tsx": "import React from 'react'\nimport { cart } from '../domain/cart'\nexport const Toast = () => cart()\n",
        "api/service.py": "import sqlite3\nfrom . import helpers\nfrom api.models import Order\n",
        "api/models.py": "class Order:\n    pass\n",
        "api/helpers.py": "import requests\n",
        "native/engine.c": "#include \"engine.h\"\n#include <sqlite3.h>\n",
        "native/engine.h": "int run(void);\n",
        "cmd/main.go": "package main\n",
        "tool.rb": "puts 1\n",
    ]

    private func read() -> (files: [AuditFile], dependencies: AuditDependencies) {
        let measured = texts.keys.sorted().compactMap { CodeAudit.measure(path: $0, text: texts[$0]!) }
        return (measured.map(\.file), AuditLayers.read(texts: texts, types: measured.flatMap(\.types)))
    }

    private let rules = AuditRules(layers: [
        AuditLayer(name: "Domain", paths: ["App/Domain/**", "src/domain"], pure: true),
        AuditLayer(name: "Infrastructure", paths: ["App/Storage/", "api/*.py"]),
        AuditLayer(name: "UI", paths: ["App/UI/**", "src/components/**"]),
    ])

    func testUsesAreReadWithTheirLinesAndUnresolvedLanguagesAreNamed() {
        let dependencies = read().dependencies
        func uses(_ path: String) -> [String] { dependencies.uses.filter { $0.path == path }.map { "\($0.line) \($0.what) -> \($0.target)" } }
        XCTAssertEqual(uses("App/Domain/Order.swift"), ["4 uses Price -> App/Domain/Price.swift"])
        XCTAssertEqual(uses("App/Domain/Price.swift"), ["4 uses PriceCache -> App/Storage/PriceCache.swift"],
                       "a name in a comment or a string is not a use")
        XCTAssertEqual(uses("App/Storage/Price+Format.swift"), ["1 uses Price -> App/Domain/Price.swift"],
                       "an extension uses the type and declares nothing: Price stays declared in one file")
        XCTAssertEqual(uses("src/domain/cart.ts"), ["1 imports ../components/Toast -> src/components/Toast.tsx",
                                                    "3 imports ./total.js -> src/domain/total.ts"])
        XCTAssertEqual(uses("api/service.py"), ["3 imports api.models -> api/models.py"])
        XCTAssertEqual(uses("native/engine.c"), ["1 includes engine.h -> native/engine.h"])

        func frameworks(_ path: String) -> [String] { dependencies.frameworks.filter { $0.path == path }.map { "\($0.line) \($0.what) \($0.kind)" } }
        XCTAssertEqual(frameworks("App/Domain/Order.swift"), ["2 imports SwiftUI UI"])
        XCTAssertEqual(frameworks("App/Domain/Price.swift"), ["5 uses UserDefaults storage"])
        XCTAssertEqual(frameworks("src/domain/cart.ts"), ["2 imports fs storage"])
        XCTAssertEqual(frameworks("api/service.py"), ["1 imports sqlite3 storage"])
        XCTAssertEqual(frameworks("native/engine.c"), ["2 imports sqlite3.h storage"])
        XCTAssertEqual(dependencies.notCovered, ["Go", "Ruby"])
    }

    func testViolationsCyclesAndUnassignedFiles() {
        let (files, dependencies) = read()
        let check = AuditLayers.check(rules, files: files, dependencies: dependencies)
        XCTAssertEqual(check.layers, ["Domain", "Infrastructure", "UI"])
        XCTAssertEqual(check.violations.map { "\($0.path):\($0.line) \($0.layers) \($0.ruleTitle): \($0.what)" }, [
            "App/Domain/Order.swift:2 Domain pure layer: imports SwiftUI (UI)",
            "App/Domain/Price.swift:4 Domain → Infrastructure depends outward: uses PriceCache",
            "App/Domain/Price.swift:5 Domain pure layer: uses UserDefaults (storage)",
            "src/domain/cart.ts:1 Domain → UI depends outward: imports ../components/Toast",
            "src/domain/cart.ts:2 Domain pure layer: imports fs (storage)",
        ], "an outer layer using an inner one (UI -> Domain, Infrastructure -> Domain) is allowed")
        XCTAssertEqual(check.cycles, [["Domain", "Infrastructure"], ["Domain", "UI"]])
        XCTAssertEqual(check.pairs.map { "\($0.layers) \($0.count)" }, ["Domain 3", "Domain → Infrastructure 1", "Domain → UI 1"])
        XCTAssertEqual(check.unassigned, ["Scripts/tool.swift", "native/engine.c", "native/engine.h"],
                       "a test file and a file of a language that is not covered are not unassigned source")
        XCTAssertEqual(check.notCovered, ["Go", "Ruby"])
        XCTAssertEqual(check.violations(in: ["App/Storage/PriceCache.swift"]).map(\.path), ["App/Domain/Price.swift"],
                       "a module's violations are the ones that start or end in it")
    }

    func testRulesFileIsWrittenReadAndRefusedWithTheReason() throws {
        let text = rules.text()
        XCTAssertTrue(text.contains(#"    { "name": "Domain", "paths": ["App/Domain/**", "src/domain"], "pure": true },"#), text)
        XCTAssertEqual(try AuditRules.parse(Data(text.utf8)).get(), rules, "what MarkView writes, it reads back")

        func problem(_ json: String) -> String? {
            if case .failure(let problem) = AuditRules.parse(Data(json.utf8)) { return problem.message }
            return nil
        }
        XCTAssertEqual(problem("{ not json"), "audit-rules.json is not valid JSON.")
        XCTAssertEqual(problem("{}"), "audit-rules.json has no \"layers\".")
        XCTAssertEqual(problem(#"{"layers": []}"#), "audit-rules.json declares no layers.")
        XCTAssertEqual(problem(#"{"layers": [{"name": "A", "paths": []}]}"#), "audit-rules.json: the layer A has no paths.")
        XCTAssertEqual(problem(#"{"layers": [{"name": "A", "paths": ["a"]}, {"name": "A", "paths": ["b"]}]}"#),
                       "audit-rules.json names the layer A twice.")
        XCTAssertEqual(problem(#"{"layers": [{"name": "A", "paths": "a"}]}"#), "audit-rules.json: \"layers.Index 0.paths\" has the wrong type.")
    }

    func testPatternsMatchFoldersAndTheLongestPatternWins() {
        let matcher = AuditLayerMatcher(AuditRules(layers: [
            AuditLayer(name: "A", paths: ["src/*/model/**", "lib"]),
            AuditLayer(name: "B", paths: ["src/**", "./tools/", "one.swift", "**/*.gen.ts"]),
        ]))
        XCTAssertEqual(matcher.layer(of: "src/cart/model/Item.ts"), 0)
        XCTAssertEqual(matcher.layer(of: "src/cart/deep/model/Item.ts"), 1, "* stays inside one folder name")
        XCTAssertEqual(matcher.layer(of: "lib/a/b.swift"), 0, "a plain folder takes everything under it")
        XCTAssertNil(matcher.layer(of: "library/a.swift"), "and nothing that only starts with its name")
        XCTAssertEqual(matcher.layer(of: "tools/x.py"), 1)
        XCTAssertEqual(matcher.layer(of: "one.swift"), 1)
        XCTAssertEqual(matcher.layer(of: "x/y/z.gen.ts"), 1)
        XCTAssertEqual(matcher.layer(of: "z.gen.ts"), 1)
        XCTAssertNil(matcher.layer(of: "other/x.swift"))

        let nested = AuditLayerMatcher(AuditRules(layers: [
            AuditLayer(name: "Inner", paths: ["App/**", "same/**"]), AuditLayer(name: "Outer", paths: ["App/UI/**", "same/**"]),
        ]))
        XCTAssertEqual(nested.layer(of: "App/UI/Screen.swift"), 1, "the UI folder, and the rest of App")
        XCTAssertEqual(nested.layer(of: "App/Cart/Store.swift"), 0)
        XCTAssertEqual(nested.layer(of: "same/x.swift"), 0, "of two equal patterns the layer that comes first takes the file")
    }

    func testProposalSortsFoldersByNameAndThenByWhatTheyImport() {
        var (files, dependencies) = read()
        let proposal = AuditLayers.propose(files: files, dependencies: dependencies)
        XCTAssertEqual(proposal.layers, [
            AuditLayer(name: "Domain", paths: ["App/Domain/**", "Scripts/**", "src/domain/**"], pure: true),
            AuditLayer(name: "Infrastructure", paths: ["App/Storage/**", "api/**", "native/**"]),
            AuditLayer(name: "UI", paths: ["App/UI/**", "src/components/**"]),
        ], "names first (Domain, Storage, api, UI, components); native by its storage import; Scripts uses nothing")

        // Folders of one parent in one layer are named by the parent; a folder that builds on another is application code.
        let more = ["lib/text/Wrap.swift": "struct Wrap {}\n", "lib/math/Sum.swift": "struct Sum {}\n",
                    "App/Checkout/Flow.swift": "struct Flow {\n    let sum = Sum()\n}\n"]
        let all = texts.merging(more) { $1 }
        let measured = all.keys.sorted().compactMap { CodeAudit.measure(path: $0, text: all[$0]!) }
        files = measured.map(\.file)
        dependencies = AuditLayers.read(texts: all, types: measured.flatMap(\.types))
        XCTAssertEqual(AuditLayers.propose(files: files, dependencies: dependencies).layers.map { "\($0.name): \($0.paths.joined(separator: " "))" }, [
            "Domain: App/Domain/** Scripts/** lib/** src/domain/**", "Application: App/Checkout/**",
            "Infrastructure: App/Storage/** api/** native/**", "UI: App/UI/** src/components/**",
        ])
        XCTAssertEqual(AuditLayers.propose(files: [], dependencies: AuditDependencies()).layers, [AuditLayer(name: "Application", paths: ["**"])])
    }

    /// REQ-010: in a change, a violation the change brought is told apart from one the file already had.
    func testAChangesViolationsAreNewOrWereThere() {
        let project = texts
        let types = project.keys.sorted().compactMap { CodeAudit.measure(path: $0, text: project[$0]!) }.flatMap(\.types)
        func input(_ path: String, before: String?, after: String?) -> AuditChange.Input {
            AuditChange.Input(file: AuditChange.DiffFile(path: path, status: before == nil ? .added : .modified, ranges: [], added: 0, removed: 0),
                              before: before, after: after)
        }
        let price = project["App/Domain/Price.swift"]!
        let found = AuditChange.violations(rules: rules, project: project, projectTypes: types, inputs: [
            // Was: uses PriceCache and UserDefaults. Now also names ProductView in code.
            input("App/Domain/Price.swift", before: price, after: price + "\nextension Price { func view() -> ProductView? { nil } }\n"),
            // New file in the pure layer, using a type declared by another file of the change's after side.
            input("App/Domain/Tax.swift", before: nil, after: "import CoreData\nstruct Tax { let banner: Banner? }\n"),
            input("App/UI/Banner.swift", before: nil, after: "struct Banner {}\n"),
        ])
        XCTAssertEqual(found.map { "\($0.introduced ? "new" : "was there") \($0.violation.path):\($0.violation.line) \($0.violation.what)" }, [
            "new App/Domain/Price.swift:7 uses ProductView",
            "new App/Domain/Tax.swift:1 imports CoreData (storage)",
            "new App/Domain/Tax.swift:2 uses Banner",
            "was there App/Domain/Price.swift:4 uses PriceCache",
            "was there App/Domain/Price.swift:5 uses UserDefaults (storage)",
        ])
    }
}
