import XCTest
import TestSupport
@testable import MarkViewCore

/// The built-in measurement of the Project Audit (REQ-002, REQ-003, REQ-010): expected numbers counted by hand.
final class CodeAuditTests: XCTestCase {
    private func functions(_ path: String, _ text: String) throws -> [String: AuditFunction] {
        let measured = try XCTUnwrap(CodeAudit.measure(path: path, text: text))
        return Dictionary(uniqueKeysWithValues: measured.functions.map { ($0.name, $0) })
    }

    /// What is counted by hand for one function.
    private struct Measure {
        let line: Int
        let length: Int
        let complexity: Int
        let parameters: Int
    }

    private func assert(_ function: AuditFunction?, _ expected: Measure, file: StaticString = #filePath, at: UInt = #line) {
        guard let function else { return XCTFail("function not found", file: file, line: at) }
        XCTAssertEqual([function.line, function.length, function.complexity, function.parameters],
                       [expected.line, expected.length, expected.complexity, expected.parameters],
                       "line, length, complexity, parameters of \(function.name)", file: file, line: at)
    }

    func testSwiftFunctionsAndComputedProperties() throws {
        let found = try functions("App/Cart.swift", """
        import Foundation
        struct Cart {
            var total: Int {
                // if this were code it would count
                items.isEmpty ? 0 : items.reduce(0, +)
            }
            func apply(_ event: Event, at date: Date = Date(), tags: [String: Int] = [:]) -> Int {
                guard let x = y else { return 0 }

                if a && b || c { return 1 }
                for i in 0..<3 where i > 1 { print("if while for \\(i)") }
                switch event {
                case .a, .b: return 2
                case .c: return 3
                default: return 4
                }
            }
            func check(_ value: Int?) -> Bool {
                #if DEBUG
                if case .some(let v) = value, v > 0 { return true }
                #endif
                return value?.signum() ?? 0 > 0
            }
        }
        func free() { let f = { (a: Int) in if a > 0 { } } }
        """)
        assert(found["Cart.total"], Measure(line: 3, length: 3, complexity: 2, parameters: 0))
        // guard, if, &&, ||, for, two cases; the words inside the string and the comment do not count.
        assert(found["Cart.apply"], Measure(line: 7, length: 10, complexity: 8, parameters: 3))
        // `if case` is one decision, `#if` is none, `?.` and `??` are no branches.
        assert(found["Cart.check"], Measure(line: 18, length: 6, complexity: 2, parameters: 1))
        // The closure's `if` counts toward the function that contains it.
        assert(found["free"], Measure(line: 25, length: 1, complexity: 2, parameters: 0))
        XCTAssertEqual(found.count, 4)
    }

    func testTypeScriptFunctionsArrowsAndPlainObjects() throws {
        let found = try functions("src/checkout.ts", """
        import { x } from './x';
        export function submit(order: Order, retry?: boolean, opts: Map<string, number> = new Map()): number {
          if (a && b) { return 1; }
          const v = a ? 1 : 2;
          const w = a?.b ?? 3;
          for (const i of list) { while (i) { } }
          try { } catch (e) { }
          return 0;
        }
        export const pick = (a: number, b: number) => {
          switch (a) { case 1: return b; case 2: return a; default: return 0; }
        };
        const one = x => x + 1;
        const config = {
          a: 1,
          b: 2,
        };
        """)
        // if, &&, ternary, for, while, catch.
        assert(found["submit"], Measure(line: 2, length: 8, complexity: 7, parameters: 3))
        assert(found["pick"], Measure(line: 10, length: 3, complexity: 3, parameters: 2))
        assert(found["one"], Measure(line: 13, length: 1, complexity: 1, parameters: 1))
        XCTAssertNil(found["config"], "an object literal is not a function")
    }

    func testPythonGoRustAndKotlin() throws {
        let python = try functions("api/service.py", """
        import os
        class S:
            def create(self, a, b=1, *args, **kw):
                if a and b or c:
                    return 1
                elif d:
                    pass
                for i in x:
                    while i:
                        pass
                try:
                    pass
                except E:
                    pass
                return [j for j in x if j]
        def top(): return 1
        """)
        // if, and, or, elif, for, while, except, and the comprehension's for and if.
        assert(python["S.create"], Measure(line: 3, length: 13, complexity: 10, parameters: 4))
        assert(python["top"], Measure(line: 16, length: 1, complexity: 1, parameters: 0))

        let go = try functions("cmd/main.go", """
        package main
        func (r *R) Do(a, b int, c string) error {
        \tif a > 0 && b > 0 { return nil }
        \tfor i := 0; i < 3; i++ { }
        \tswitch c { case "x": return nil; case "y": return nil }
        \treturn nil
        }
        """)
        assert(go["R.Do"], Measure(line: 2, length: 6, complexity: 6, parameters: 3))

        let rust = try functions("src/lib.rs", """
        fn pick(a: i32, b: Option<i32>) -> i32 {
            if a > 0 || a < -1 { return 1; }
            match b { Some(x) => x, None => 0 }
        }
        """)
        assert(rust["pick"], Measure(line: 1, length: 4, complexity: 5, parameters: 2))

        let kotlin = try functions("app/A.kt", """
        class A {
            fun run(a: Int, b: String?): Int {
                if (a > 0 && b != null) return 1
                val c = b?.length ?: 0
                for (i in 0..3) { }
                return c
            }
        }
        """)
        assert(kotlin["A.run"], Measure(line: 2, length: 6, complexity: 4, parameters: 2))
    }

    /// REQ-002: one function in each of the other languages marked readable, with numbers counted by hand.
    func testJavaScriptJavaCSharpCCppAndObjectiveC() throws {
        let javascript = try functions("web/cart.js", """
        function total(items, tax) {
          let sum = 0;
          for (const item of items) {
            if (item.price > 0 && !item.free) { sum += item.price; }
          }
          return tax ? sum * tax : sum;
        }
        """)
        // for, if, &&, and the conditional operator.
        assert(javascript["total"], Measure(line: 1, length: 7, complexity: 5, parameters: 2))

        let java = try functions("src/main/java/shop/Cart.java", """
        package shop;
        public class Cart {
            public int total(int[] prices, boolean taxed) {
                int sum = 0;
                for (int price : prices) {
                    if (price > 0 || taxed) { sum += price; }
                }
                while (sum > 100) { sum -= 10; }
                return sum;
            }
        }
        """)
        // for, if, ||, while.
        assert(java["Cart.total"], Measure(line: 3, length: 8, complexity: 5, parameters: 2))

        let csharp = try functions("Shop/Cart.cs", """
        namespace Shop {
            public class Cart {
                public int Total(int[] prices, bool taxed, int limit) {
                    var sum = 0;
                    foreach (var price in prices) {
                        if (price > 0 && taxed) { sum += price; }
                    }
                    return sum > limit ? limit : sum;
                }
            }
        }
        """)
        // foreach, if, &&, and the conditional operator.
        assert(csharp["Shop.Cart.Total"], Measure(line: 3, length: 7, complexity: 5, parameters: 3))

        let c = try functions("src/cart.c", """
        #include <stdio.h>
        int total(const int *prices, int count) {
            int sum = 0;
            for (int i = 0; i < count; i++) {
                if (prices[i] > 0) { sum += prices[i]; }
            }
            return sum;
        }
        """)
        assert(c["total"], Measure(line: 2, length: 7, complexity: 3, parameters: 2))

        let cpp = try functions("src/cart.cpp", """
        #include <vector>
        int Cart::total(const std::vector<int>& prices, bool taxed) {
            int sum = 0;
            for (int price : prices) {
                if (price > 0 && taxed) { sum += price; }
            }
            try { check(sum); } catch (const std::exception& error) { return 0; }
            return sum;
        }
        """)
        // for, if, &&, catch.
        assert(cpp["Cart.total"], Measure(line: 2, length: 8, complexity: 5, parameters: 2))

        let objectiveC = try functions("App/Cart.m", """
        #import "Cart.h"
        @implementation Cart
        - (NSInteger)totalOf:(NSArray *)prices taxed:(BOOL)taxed {
            NSInteger sum = 0;
            for (NSNumber *price in prices) {
                if (price.integerValue > 0 && taxed) { sum += price.integerValue; }
            }
            return sum;
        }
        @end
        """)
        // for, if, &&.
        assert(objectiveC["totalOf:taxed:"], Measure(line: 3, length: 7, complexity: 4, parameters: 2))
        let plain = try functions("App/Cart.m", "@implementation Cart\n- (void)reload {\n    [self load];\n}\n- (void)clear;\n@end\n")
        XCTAssertEqual(plain.keys.sorted(), ["reload"], "a declaration without a body is not a function")
        assert(plain["reload"], Measure(line: 2, length: 3, complexity: 1, parameters: 0))
    }

    func testFilesTypesTestsAndLanguagesWithoutAReader() throws {
        let swift = try XCTUnwrap(CodeAudit.measure(path: "AppTests/CartTests.swift", text: "struct T {\n    func a() {}\n\n    func b() {}\n}\n"))
        XCTAssertTrue(swift.file.isTest)
        XCTAssertEqual(swift.file.language, "Swift")
        XCTAssertEqual(swift.file.lines, 5)
        XCTAssertEqual(swift.types, [AuditType(path: "AppTests/CartTests.swift", name: "T", line: 1, length: 4)])

        let ruby = try XCTUnwrap(CodeAudit.measure(path: "lib/tool.rb", text: "def a\n  if x\n  end\nend\n"))
        XCTAssertFalse(ruby.file.hasFunctionReader)
        XCTAssertEqual([ruby.file.lines, ruby.file.functions], [4, 0])
        XCTAssertEqual(ruby.file.language, "Ruby")

        XCTAssertNil(CodeAudit.measure(path: "package.json", text: "{}"))
    }

    func testThresholds() {
        XCTAssertEqual([10, 11, 25, 26].map(AuditThresholds.complexity.level(of:)), [.ok, .warning, .warning, .high])
        XCTAssertEqual([50, 51, 101].map(AuditThresholds.functionLength.level(of:)), [.ok, .warning, .high])
        XCTAssertEqual([5, 6, 9].map(AuditThresholds.parameters.level(of:)), [.ok, .warning, .high])
        XCTAssertEqual([500, 501, 1001].map(AuditThresholds.fileLines.level(of:)), [.ok, .warning, .high])
    }

    // MARK: History

    func testHistoryCountsCommitsAndBugFixesPerPeriod() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func time(daysAgo: Int) -> Int { Int(now.timeIntervalSince1970) - daysAgo * 86_400 }
        let log = """
        >\(time(daysAgo: 10))\u{1f}Fix the total of an empty cart
        App/Cart.swift
        App/Sync.swift

        >\(time(daysAgo: 100))\u{1f}Add sync
        App/Sync.swift
        >\(time(daysAgo: 200))\u{1f}BUG-7: prefix is not a fix word, the id is
        App/Cart.swift
        >\(time(daysAgo: 900))\u{1f}Start
        App/Cart.swift
        App/Old.swift
        """
        let history = AuditHistory.parse(log: log, now: now)
        XCTAssertEqual(history.state, .available)
        XCTAssertEqual(history.commits, [1, 2, 3, 4])
        XCTAssertEqual(history.churn["App/Cart.swift"], AuditChurn(commits: [1, 1, 2, 3], bugFixes: [1, 1, 2, 2]))
        XCTAssertEqual(history.churn["App/Sync.swift"], AuditChurn(commits: [1, 2, 2, 2], bugFixes: [1, 1, 1, 1]))
        XCTAssertEqual(history.churn["App/Old.swift"]?.commits, [0, 0, 0, 1])
        XCTAssertFalse(AuditHistory.isBugFixSubject("Prefix the fixture names"))
    }

    // MARK: Views over a run

    private func file(_ path: String, lines: Int, complexity: Int, test: Bool = false) -> AuditFile {
        AuditFile(path: path, language: "Swift", lines: lines, isTest: test, functionTotals: .init(count: 1, complexity: complexity))
    }

    private func sampleRun() -> AuditRun {
        var history = AuditHistory.unavailable(.available)
        history.churn = [
            "App/Sync/Engine.swift": AuditChurn(commits: [2, 5, 5, 9], bugFixes: [1, 2, 2, 3]),
            "App/Cart/Store.swift": AuditChurn(commits: [4, 4, 4, 4], bugFixes: [0, 0, 0, 0]),
            "App/UI/View.swift": AuditChurn(commits: [0, 0, 1, 1], bugFixes: [0, 0, 0, 0]),
            "Deleted.swift": AuditChurn(commits: [9, 9, 9, 9], bugFixes: [0, 0, 0, 0]),
        ]
        let files = [
            file("App/Sync/Engine.swift", lines: 1200, complexity: 100), file("App/Cart/Store.swift", lines: 600, complexity: 30),
            file("App/UI/View.swift", lines: 100, complexity: 5), file("Tools/gen.swift", lines: 50, complexity: 3),
            file("main.swift", lines: 10, complexity: 1), file("AppTests/EngineTests.swift", lines: 900, complexity: 40, test: true),
        ]
        let functions = [
            AuditFunction(path: "App/Sync/Engine.swift", name: "reconcile", line: 10, measures: .init(length: 120, complexity: 61, parameters: 4)),
            AuditFunction(path: "App/Cart/Store.swift", name: "apply", line: 5, measures: .init(length: 40, complexity: 14, parameters: 9)),
            AuditFunction(path: "App/UI/View.swift", name: "body", line: 3, measures: .init(length: 20, complexity: 2, parameters: 0)),
            AuditFunction(path: "AppTests/EngineTests.swift", name: "testAll", line: 1, measures: .init(length: 300, complexity: 40, parameters: 0)),
        ]
        let types = [AuditType(path: "App/Sync/Engine.swift", name: "Engine", line: 1, length: 700)]
        return AuditRun(date: Date(timeIntervalSince1970: 0), git: AuditSource.GitFacts(commit: "abc1234", uncommittedFiles: 2, history: history),
                        contents: AuditRun.Contents(files: files, functions: functions, types: types, skipped: [.dependenciesAndBuild: 7]))
    }

    func testHotspotsRankByCommitsTimesComplexityAndFollowThePeriod() {
        let run = sampleRun()
        let all = Set(run.files.map(\.path))
        XCTAssertNil(run.churn["Deleted.swift"], "a file that is not measured has no row")
        XCTAssertEqual(run.hotspots(period: .sixMonths, of: all).map { "\($0.file.path)=\($0.score)" },
                       ["App/Sync/Engine.swift=500", "App/Cart/Store.swift=120"])
        XCTAssertEqual(run.hotspots(period: .threeMonths, of: all).map(\.file.path), ["App/Sync/Engine.swift", "App/Cart/Store.swift"])
        XCTAssertEqual(run.hotspots(period: .threeMonths, of: all).map(\.score), [200, 120])
        XCTAssertEqual(run.hotspots(period: .all, of: all).map(\.file.path), ["App/Sync/Engine.swift", "App/Cart/Store.swift", "App/UI/View.swift"])
        XCTAssertEqual(run.hotspots(period: .sixMonths, of: all).first?.bugFixes, 2)
    }

    func testModulesSplitTheFolderThatHoldsMostOfTheCode() {
        let run = sampleRun()
        // App holds more than a quarter of the production lines and has three subfolders: it is split.
        XCTAssertEqual(run.modules, ["", "App/Cart", "App/Sync", "App/UI", "Tools"])
        XCTAssertEqual(AuditRun.module(of: "App/Sync/Engine.swift", in: run.modules), "App/Sync")
        XCTAssertEqual(AuditRun.module(of: "main.swift", in: run.modules), "")
    }

    func testTotalsSeparateTests() {
        let run = sampleRun()
        let all = Set(run.files.map(\.path))
        let production = run.totals(of: all, tests: false)
        XCTAssertEqual([production.files, production.complexityWarning, production.complexityHigh], [5, 2, 1])
        XCTAssertEqual([production.lengthWarning, production.lengthHigh, production.parametersWarning, production.parametersHigh], [1, 1, 1, 1])
        XCTAssertEqual([production.filesWarning, production.filesHigh, production.typesWarning, production.typesHigh], [2, 1, 1, 1])
        let tests = run.totals(of: all, tests: true)
        XCTAssertEqual([tests.files, tests.complexityHigh, tests.lengthHigh], [1, 1, 1])
        XCTAssertEqual(run.skippedCount(.dependenciesAndBuild), 7)
        XCTAssertEqual(try JSONDecoder().decode(AuditRun.self, from: JSONEncoder().encode(run)), run)
    }

    // MARK: Reading a project

    func testSkipReasons() {
        XCTAssertEqual(AuditSource.skipReason(for: "node_modules/a/index.js"), .dependenciesAndBuild)
        XCTAssertEqual(AuditSource.skipReason(for: "web/vendor/lib.js"), .dependenciesAndBuild)
        XCTAssertEqual(AuditSource.skipReason(for: "web/app.min.js"), .generatedOrMinified)
        XCTAssertEqual(AuditSource.skipReason(for: "src/__generated__/types.ts"), .generatedOrMinified)
        XCTAssertEqual(AuditSource.skipReason(for: "README.md"), .notSource)
        XCTAssertNil(AuditSource.skipReason(for: "src/app.ts"))
        XCTAssertNil(AuditSource.skipReason(for: "bin/run.sh"))
    }

    func testAFileThatSaysAToolWroteItIsGenerated() {
        // The statement opens a line of the comment the file starts with.
        XCTAssertTrue(AuditSource.saysGenerated("// Code generated by tools/gen-subjects.go from subjects.yaml. DO NOT EDIT.\n\npackage subjects\n"))
        XCTAssertTrue(AuditSource.saysGenerated("/* eslint-disable */\n// Generated by a types tool by running `tool types`\ninterface Env {}\n"))
        XCTAssertTrue(AuditSource.saysGenerated("/**\n * Copyright\n *\n * This file was automatically generated and should not be edited.\n */\nexport {}\n"))
        XCTAssertTrue(AuditSource.saysGenerated("#!/usr/bin/env python\n# -*- coding: utf-8 -*-\n# Generated by the protocol compiler.  DO NOT EDIT!\nimport x\n"))
        XCTAssertTrue(AuditSource.saysGenerated("\"\"\"Auto-generated client.\"\"\"\nimport x\n"))
        XCTAssertTrue(AuditSource.saysGenerated("/*\nThis file is generated by the schema tool.\n*/\nstruct A {}\n"))
        XCTAssertTrue(AuditSource.saysGenerated("//------\n// <auto-generated>\n//   Changes are lost.\n// </auto-generated>\nnamespace A {}\n"))
        XCTAssertTrue(AuditSource.saysGenerated("// swiftlint:disable all\n// @generated\nenum L10n {}\n"))
        XCTAssertTrue(AuditSource.saysGenerated("// DO NOT EDIT: generated from the catalogue.\nlet a = 1\n"))
        XCTAssertTrue(AuditSource.saysGenerated("<?php\n// NOTE: This class is auto generated by the API generator.\nclass A {}\n"))

        // A sentence that mentions generated data, a statement after the code began, and words that only look alike.
        XCTAssertFalse(AuditSource.saysGenerated("// The parity tests read the golden corpus under testdata, generated by\n// the reference tool.\npackage a\n"))
        XCTAssertFalse(AuditSource.saysGenerated("// Generated from docs/copy.md — keep in sync with the doc.\nexport const copy = {}\n"))
        XCTAssertFalse(AuditSource.saysGenerated("import Foundation\n// Generated by hand.\nfunc a() {}\n"))
        XCTAssertFalse(AuditSource.saysGenerated("# This file is automatically loaded by the framework.\nrequire 'x'\n"))
        XCTAssertFalse(AuditSource.saysGenerated("// Do not edit the order of the cases: the store keeps their numbers.\nenum A {}\n"))
        XCTAssertFalse(AuditSource.saysGenerated("let note = \"// Code generated by X. DO NOT EDIT.\"\n"))
        XCTAssertFalse(AuditSource.saysGenerated("// Reads the @generatedAt stamp of a deck.\nfunc a() {}\n"))
        XCTAssertFalse(AuditSource.saysGenerated(String(repeating: "// licence line\n", count: 60) + "// Code generated by X. DO NOT EDIT.\n"))
        XCTAssertFalse(AuditSource.saysGenerated(""))
    }

    func testGeneratedFilesKeptInTheRepositoryAreNotMeasured() async throws {
        let root = try TemporaryDirectory.make(prefix: "audit-generated")
        defer { try? FileManager.default.removeItem(at: root) }
        func git(_ arguments: String...) throws {
            let result = Subprocess.runBlocking(SubprocessSpec(
                executable: "git",
                arguments: ["-C", root.path, "-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"] + arguments))
            XCTAssertTrue(result.succeeded, result.stderr)
        }
        func write(_ text: String, _ path: String) throws {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try git("init", "-q")
        try write("func a() {}\n", "src/a.swift")
        // Written by a tool and committed: its own first lines say so.
        try write("/* eslint-disable */\n// Generated by a types tool by running `tool types`\n" + String(repeating: "declare function f(a: number): void;\n", count: 3000),
                  "src/worker-types.d.ts")
        // Written by a tool with no word about it: the project declares it.
        try write("export const table = 1;\n", "src/db/types.ts")
        try write("export const kept = 1;\n", "src/db/kept.ts")
        try write("export const bundle = 1;\n", "web/app.min.js")
        try write("src/db/*.ts linguist-generated=true\nsrc/db/kept.ts linguist-generated=false\n", ".gitattributes")
        try git("add", "."); try git("commit", "-q", "-m", "Start")

        let files = await AuditSource.readFiles(root: root)
        XCTAssertEqual(files.texts.keys.sorted(), ["src/a.swift", "src/db/kept.ts"])
        XCTAssertEqual(files.generated, ["src/worker-types.d.ts", "src/db/types.ts", "web/app.min.js"])
        XCTAssertEqual(files.skipped[.generatedOrMinified], 3)
        let run = AuditRun(date: Date(), git: AuditSource.GitFacts(history: .unavailable(.available)),
                           contents: AuditRun.Contents(files: await AuditSource.measure(files.texts).map(\.file), functions: [], types: [],
                                                       skipped: files.skipped))
        XCTAssertEqual(run.files.map(\.path), ["src/a.swift", "src/db/kept.ts"])
        XCTAssertEqual(run.skippedCount(.generatedOrMinified), 3)
    }

    func testAFolderThatIsNotARepositoryIsMeasuredWithoutHistory() async throws {
        let root = try TemporaryDirectory.make(prefix: "audit-source")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("node_modules/dep"), withIntermediateDirectories: true)
        try "func a() { if x { } }\n".write(to: root.appendingPathComponent("src/a.swift"), atomically: true, encoding: .utf8)
        try "{}".write(to: root.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try "x".write(to: root.appendingPathComponent("node_modules/dep/index.js"), atomically: true, encoding: .utf8)
        try Data([0x66, 0x00, 0x01]).write(to: root.appendingPathComponent("src/blob.swift"))
        try String(repeating: "// filler line\n", count: 40_000).write(to: root.appendingPathComponent("src/huge.swift"), atomically: true, encoding: .utf8)

        let files = await AuditSource.readFiles(root: root)
        XCTAssertEqual(Array(files.texts.keys), ["src/a.swift"])
        XCTAssertEqual(files.skipped, [.notSource: 1, .unreadable: 1, .tooLarge: 1])
        let measured = await AuditSource.measure(files.texts)
        XCTAssertEqual(measured.map(\.file.path), ["src/a.swift"])
        XCTAssertEqual(measured.first?.functions.first?.complexity, 2)

        let git = await AuditSource.readGit(root: root)
        XCTAssertEqual(git.history.state, .notARepository)
        XCTAssertNil(git.commit)
    }

    func testARepositoryGivesItsCommitUncommittedFilesAndHistory() async throws {
        let root = try TemporaryDirectory.make(prefix: "audit-git")
        defer { try? FileManager.default.removeItem(at: root) }
        func git(_ arguments: String...) throws {
            let result = Subprocess.runBlocking(SubprocessSpec(
                executable: "git",
                arguments: ["-C", root.path, "-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"] + arguments))
            XCTAssertTrue(result.succeeded, result.stderr)
        }
        try git("init", "-q")
        try "func a() {}\n".write(to: root.appendingPathComponent("a.swift"), atomically: true, encoding: .utf8)
        try "func b() {}\n".write(to: root.appendingPathComponent("b.swift"), atomically: true, encoding: .utf8)
        try "build/\n".write(to: root.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try git("add", "."); try git("commit", "-q", "-m", "Start")
        try "func a() { }\n".write(to: root.appendingPathComponent("a.swift"), atomically: true, encoding: .utf8)
        try git("commit", "-q", "-am", "Fix a")
        // Tracked but deleted on disk, untracked, and ignored.
        try FileManager.default.removeItem(at: root.appendingPathComponent("b.swift"))
        try "func c() {}\n".write(to: root.appendingPathComponent("c.swift"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("ignored"), withIntermediateDirectories: true)
        // MarkView's local folder is neither measured nor counted as a change, tracked or not.
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".dde/audit"), withIntermediateDirectories: true)
        try "func local() {}\n".write(to: root.appendingPathComponent(".dde/audit/x.swift"), atomically: true, encoding: .utf8)
        try "ignored/\n".write(to: root.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try "func d() {}\n".write(to: root.appendingPathComponent("ignored/d.swift"), atomically: true, encoding: .utf8)

        let texts = await AuditSource.readFiles(root: root).texts
        XCTAssertEqual(texts.keys.sorted(), ["a.swift", "c.swift"])
        let facts = await AuditSource.readGit(root: root)
        XCTAssertEqual(facts.history.state, .available)
        XCTAssertEqual(facts.commit?.count ?? 0 >= 7, true)
        XCTAssertEqual(facts.uncommittedFiles, 3)
        XCTAssertEqual(facts.history.churn["a.swift"], AuditChurn(commits: [2, 2, 2, 2], bugFixes: [1, 1, 1, 1]))
        XCTAssertEqual(facts.history.commits, [2, 2, 2, 2])
    }
}
