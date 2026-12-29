import XCTest
@testable import MarkViewCore

/// A project names its own way to a model, a database or a cache: the declaration then marks the blocks that use it
/// directly, in the files the index ties to it, and nothing else. A name alone marks nothing.
final class ContactPointsTests: XCTestCase {
    private let database = LivingResources.database, cache = LivingResources.cache, model = LivingResources.ai

    private func map(_ texts: [String: String], _ entries: [ContactPoints.Entry]) -> LivingMap {
        let index = SourceCodeIndex.analyze(texts: texts)
        var map = LivingMap.make(index) { _ in true }
        map.classify(index, contactPoints: .init(entries: entries)) { texts[$0] ?? "" }
        return map
    }

    /// The resources each block touches, by `Type.function` (or `file.function` for a free one).
    private func touched(_ map: LivingMap) -> [String: [Int]] {
        Dictionary(map.bricks.map { brick in
            ("\(map.units[brick.unit].name).\(brick.name)", [database, cache, model].filter { brick.touches & 1 << $0 != 0 })
        }, uniquingKeysWith: { first, _ in first })
    }

    private func sign(_ map: LivingMap, _ block: String) -> String? {
        map.bricks.first { "\(map.units[$0.unit].name).\($0.name)" == block }?.touchSigns.first
    }

    private let swift = [
        "Sources/App/ModelGate.swift": """
        import Foundation
        struct ModelGate {
            let prompt: String
            static func text(_ prompt: String) -> ModelGate { .init(prompt: prompt) }
            func run() async throws -> String { try await Wire.shared.send(prompt) }
            struct Usage {
                func total() -> Int { 0 }
            }
        }
        """,
        "Sources/App/Reviewer.swift": """
        import Foundation
        final class Reviewer {
            func review(_ change: String) async throws -> String {
                let gate = ModelGate.text("Review: " + change)
                return try await gate.run()
            }
            func title(_ change: String) -> String { change.uppercased() }
            func label() -> String { "ModelGateway is the name of a setting" }
        }
        """,
        "Sources/App/Planner.swift": """
        import Foundation
        final class Planner {
            private let gate: ModelGate
            init(gate: ModelGate) { self.gate = gate }
            func plan() async throws -> String { try await gate.run() }
            func steps() -> [String] { [] }
        }
        """,
        "Sources/App/Settings.swift": """
        import Foundation
        final class Settings {
            func describe() -> String { "The gate is described in the notes" }
            func run() -> Int { 1 }
        }
        """,
    ]

    func testADeclaredTypeMarksItsOwnFunctionsAndTheBlocksThatUseItDirectly() throws {
        let found = map(swift, [.init(name: "ModelGate", file: "Sources/App/ModelGate.swift", reaches: .ai)])
        let touched = touched(found)
        // The way to the model itself, and the blocks that name it or use what the file holds of it.
        XCTAssertEqual(touched["ModelGate.text"], [model])
        XCTAssertEqual(touched["ModelGate.run"], [model])
        XCTAssertEqual(touched["Reviewer.review"], [model])
        XCTAssertEqual(touched["Planner.init"], [model])
        XCTAssertEqual(touched["Planner.plan"], [model])
        // A neighbour in the same class, a longer name that starts with it, a file that never names it.
        XCTAssertEqual(touched["Reviewer.title"], [])
        XCTAssertEqual(touched["Reviewer.label"], [])
        XCTAssertEqual(touched["Planner.steps"], [])
        XCTAssertEqual(touched["Settings.describe"], [])
        XCTAssertEqual(touched["Settings.run"], [])
        // A type nested in it is not the way itself.
        XCTAssertEqual(found.bricks.first { $0.name == "total" }.map(\.touches), 0)

        XCTAssertEqual(sign(found, "Reviewer.review"), "ModelGate · declared by the project")
        XCTAssertEqual(sign(found, "Planner.plan"), "gate (ModelGate) · declared by the project")
        // A block that reaches a model is drawn as one.
        XCTAssertEqual(found.bricks.first { $0.name == "review" }?.kind, SourceEffects.Kind.ai.rawValue)
        XCTAssertNotEqual(found.bricks.first { $0.name == "title" }?.kind, SourceEffects.Kind.ai.rawValue)

        let reading = try XCTUnwrap(found.contactPoints.first)
        XCTAssertEqual(reading.file, "Sources/App/ModelGate.swift")
        XCTAssertEqual(reading.line, 2)
        XCTAssertEqual(reading.problem, "")
        XCTAssertEqual(reading.blocks, 5)
    }

    func testWithoutADeclarationTheSameCodeTouchesNothing() {
        XCTAssertTrue(touched(map(swift, [])).values.allSatisfy(\.isEmpty))
        XCTAssertTrue(map(swift, []).contactPoints.isEmpty)
    }

    func testAnEntryThatNamesNoDeclarationMarksNothingAndSaysWhy() {
        let found = map(swift, [
            .init(name: "ModelGateway", reaches: .ai),
            .init(name: "ModelGate", file: "Sources/App/Reviewer.swift", reaches: .ai),
            // A function of a type is not a declaration other files name: its type is declared instead.
            .init(name: "run", reaches: .ai),
            .init(name: "Gate", reaches: .database),
        ])
        XCTAssertTrue(touched(found).values.allSatisfy(\.isEmpty))
        XCTAssertEqual(found.contactPoints.map(\.problem), [
            "No type or function named ModelGateway is declared in the project.",
            "No type or function named ModelGate is declared in Sources/App/Reviewer.swift.",
            "No type or function named run is declared in the project.",
            "No type or function named Gate is declared in the project.",
        ])
        XCTAssertEqual(found.contactPoints.map(\.blocks), [0, 0, 0, 0])
    }

    private let script = [
        "src/server/db/client.ts": """
        export function getDb() { return connect(process.env.STORE_URL); }
        export function isConfigured() { return Boolean(process.env.STORE_URL); }
        """,
        "src/server/index.ts": "export { getDb } from \"./db/client\";\n",
        "src/server/members.ts": """
        import { getDb } from "./db/client";
        export async function listMembers() { return getDb().members.all(); }
        export function memberLabel(member: { name: string }) { return member.name; }
        """,
        "src/server/roles.ts": """
        import { getDb as store } from "./index";
        export async function changeRole(id: string) { return store().roles.set(id); }
        """,
        "src/legacy/db.ts": "export function getDb() { return null; }\n",
        "src/legacy/report.ts": """
        import { getDb } from "./db";
        export function legacyReport() { return getDb(); }
        """,
        "src/tools/names.ts": """
        function getDb() { return "a name of this file"; }
        export function localOnly() { return getDb(); }
        """,
    ]

    func testAScriptFunctionMarksTheFilesThatImportItAndNoOtherFunctionOfThatName() {
        let entry = ContactPoints.Entry(name: "getDb", file: "src/server/db/client.ts", reaches: .database)
        let found = map(script, [entry])
        let touched = touched(found)
        XCTAssertEqual(touched["client.getDb"], [database])
        XCTAssertEqual(touched["members.listMembers"], [database])
        // Through a file that passes the name on, under another name.
        XCTAssertEqual(touched["roles.changeRole"], [database])
        XCTAssertEqual(sign(found, "roles.changeRole"), "store (getDb) · declared by the project")
        XCTAssertEqual(touched["client.isConfigured"], [])
        XCTAssertEqual(touched["members.memberLabel"], [])
        // Another file's function of the same name, imported from there or local to its file.
        XCTAssertEqual(touched["report.legacyReport"], [])
        XCTAssertEqual(touched["db.getDb"], [])
        XCTAssertEqual(touched["names.localOnly"], [])
        XCTAssertEqual(found.contactPoints.first?.blocks, 3)
    }

    func testANameSeveralFilesDeclareNeedsItsFile() {
        let found = map(script, [.init(name: "getDb", reaches: .database)])
        XCTAssertTrue(touched(found).values.allSatisfy(\.isEmpty))
        XCTAssertEqual(found.contactPoints.first?.problem, "3 files declare getDb: name the file.")
    }

    func testAPythonFunctionAndAClassMarkTheModulesThatImportThem() {
        let texts = [
            "app/__init__.py": "",
            "app/llm.py": """
            def complete(prompt):
                return _send(prompt)

            class Memo:
                def get(self, key):
                    return self.rows.get(key)
            """,
            "app/review.py": """
            from app.llm import complete, Memo

            memo = Memo()

            def review(change):
                return complete("Review: " + change)

            def cached(key):
                return memo.get(key)

            def title(change):
                return change.upper()
            """,
            "app/other.py": """
            def complete(job):
                return job.done()

            def finish(job):
                return complete(job)
            """,
        ]
        let found = map(texts, [
            .init(name: "complete", file: "app/llm.py", reaches: .ai),
            .init(name: "Memo", file: "app/llm.py", reaches: .cache),
        ])
        let touched = touched(found)
        XCTAssertEqual(touched["llm.complete"], [model])
        XCTAssertEqual(touched["Memo.get"], [cache])
        XCTAssertEqual(touched["review.review"], [model])
        XCTAssertEqual(touched["review.cached"], [cache])
        XCTAssertEqual(sign(found, "review.cached"), "memo (Memo) · declared by the project")
        XCTAssertEqual(touched["review.title"], [])
        XCTAssertEqual(touched["other.complete"], [])
        XCTAssertEqual(touched["other.finish"], [])
        XCTAssertEqual(found.contactPoints.map(\.blocks), [2, 2])
    }

    func testAFactOfTheCodeStaysTheReasonBesideADeclaration() {
        let texts = [
            "lib/ai.ts": """
            import OpenAI from "openai";
            const openai = new OpenAI();
            export function askModel(prompt: string) { return openai.responses.create({ input: prompt }); }
            """,
            "lib/summary.ts": """
            import { askModel } from "./ai";
            export function summarize(text: string) { return askModel("Summarize: " + text); }
            """,
        ]
        let found = map(texts, [.init(name: "askModel", file: "lib/ai.ts", reaches: .ai)])
        // Both say a model; one reason is kept for a block, the first its lines give.
        XCTAssertEqual(touched(found)["ai.askModel"], [model])
        XCTAssertEqual(touched(found)["summary.summarize"], [model])
        XCTAssertEqual(sign(found, "summary.summarize"), "askModel · declared by the project")
    }

    /// A prompt kept apart from its call belongs to the call by its name inside the file only. Before the declarations,
    /// few blocks of a project with a wrapper reached a model; with them, a word such as `system` named in a hundred
    /// blocks would show each the first prompt of that name in the whole project.
    func testACallShowsThePromptItsOwnFileKeepsUnderTheNameAndNoOtherFilesPrompt() {
        let texts = [
            "Sources/Gate.swift": "struct Gate {\n    func run(_ system: String) -> String {\n        system\n    }\n}\n",
            "Sources/Book.swift": """
            struct Book {
                private static let system = "You write the blurb of each part of a book."
                func blurb() -> String {
                    Gate().run(Self.system)
                }
            }
            """,
            "Sources/Audit.swift": """
            struct Audit {
                private static let system = "You check each rule against the code and say what breaks it."
                func check() -> String {
                    Gate().run(Self.system)
                }
            }
            """,
            "Sources/Plain.swift": """
            struct Plain {
                func ask(_ system: String) -> String {
                    Gate().run(system)
                }
            }
            """,
            "Sources/Twice.swift": """
            struct Twice {
                enum Short { static let system = "Answer in one short sentence, please." }
                enum Long { static let system = "Answer with every detail the code gives." }
                func ask() -> String {
                    Gate().run(Short.system)
                }
            }
            """,
        ]
        let found = map(texts, [.init(name: "Gate", reaches: .ai)])
        func prompts(_ name: String) -> [String] { found.bricks.first { $0.name == name }?.prompts.map(\.text) ?? ["no block"] }
        XCTAssertEqual(prompts("blurb"), ["You write the blurb of each part of a book."])
        XCTAssertEqual(prompts("check"), ["You check each rule against the code and say what breaks it."])
        // The word alone, with no prompt of that name in the file, and a name the file gives to two prompts.
        XCTAssertEqual(prompts("ask"), [])
        XCTAssertEqual(found.bricks.filter { $0.name == "ask" }.map(\.prompts.count), [0, 0])
    }

    func testAScenarioNamesTheDeclarationItsStepsReach() throws {
        let texts = [
            "server.js": """
            import { askModel } from "./gate";
            function reply(req) { return askModel(req.body); }
            function health(req) { return { ok: true }; }
            app.post('/reply', reply);
            app.get('/health', health);
            """,
            "gate.js": "export function askModel(body) { return relay(body); }\n",
        ]
        let index = SourceCodeIndex.analyze(texts: texts)
        let points = ContactPoints(entries: [.init(name: "askModel", file: "gate.js", reaches: .ai)])
        let found = EntryScenarios.find(index, contactPoints: points) { texts[$0] ?? "" }
        let reply = try XCTUnwrap(found.first { $0.title.contains("/reply") })
        XCTAssertEqual(reply.touches.map(\.resource), ["AI"])
        XCTAssertEqual(reply.touches.first?.sign, "askModel · declared by the project")
        XCTAssertEqual(try XCTUnwrap(found.first { $0.title.contains("/health") }).touches.map(\.resource), [])
        let plain = EntryScenarios.find(index) { texts[$0] ?? "" }
        XCTAssertEqual(try XCTUnwrap(plain.first { $0.title.contains("/reply") }).touches.map(\.resource), [])
    }

    func testTheFileIsReadWithOrWithoutItsOptionalParts() throws {
        let text = #"{ "entries": [ { "name": "ModelGate", "reaches": "ai" }, { "name": "getDb", "file": "src/db.ts", "reaches": "database", "note": "one pool" } ] }"#
        let read = try JSONDecoder().decode(ContactPoints.self, from: Data(text.utf8))
        XCTAssertEqual(read.entries, [
            .init(name: "ModelGate", reaches: .ai),
            .init(name: "getDb", file: "src/db.ts", reaches: .database, note: "one pool"),
        ])
        XCTAssertEqual(try JSONDecoder().decode(ContactPoints.self, from: JSONEncoder().encode(read)), read)
        XCTAssertThrowsError(try JSONDecoder().decode(ContactPoints.self, from: Data(#"{ "entries": [ { "name": "X", "reaches": "queue" } ] }"#.utf8)))
    }
}
