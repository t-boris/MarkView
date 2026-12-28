import XCTest
@testable import MarkViewCore

/// A database, a cache and a model are read from what the code does: the libraries a file brings in and the names it
/// gives to what they make, SQL statements, the addresses of model services and the programs it starts. A word inside
/// a name says nothing.
final class LivingResourcesTests: XCTestCase {
    private let database = LivingResources.database, cache = LivingResources.cache, model = LivingResources.ai

    /// The blocks of a project by name, read the way the Living view reads them.
    private func blocks(_ texts: [String: String]) -> [String: LivingMap.Brick] {
        let index = SourceCodeIndex.analyze(texts: texts)
        var map = LivingMap.make(index) { _ in true }
        map.classify(index) { texts[$0] ?? "" }
        return Dictionary(map.bricks.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func touches(_ block: LivingMap.Brick?, file: StaticString = #filePath, line: UInt = #line) -> [Int] {
        guard let block else {
            XCTFail("the block is not on the map", file: file, line: line)
            return []
        }
        return [database, cache, model].filter { block.touches & 1 << $0 != 0 }
    }

    func testWordsInsideNamesSayNothing() {
        let found = blocks([
            "src/mocks/application.ts": """
            import { ENROLLMENT_STATUS } from "./statuses";
            export function mockApplication(rows: number[]) {
              const claude = { name: "Claude Monet", plan: "INSTALLMENTS", status: ENROLLMENT_STATUS.ACTIVE };
              const memoizedRows = rows.map((row) => row * 2);
              const database = "main", llmFlag = false, openaiLabel = "OpenAI", cacheKey = "k";
              return { applicationV2: { application: claude, installmentCount: memoizedRows.length, database, llmFlag, openaiLabel, cacheKey } };
            }
            """,
            "src/mocks/statuses.ts": "export const ENROLLMENT_STATUS = { ACTIVE: \"ACTIVE\", INSTALLMENT_PENDING: \"INSTALLMENT_PENDING\" };\n",
            "Shapes.swift": """
            import Foundation
            final class Shapes {
                func fill(_ shape: Layer) { shape.fillMode = .forwards }
                func memoizedRows() -> [Int] { [] }
                func redisLabel() -> String { "redis" }
            }
            """,
        ])
        XCTAssertEqual(touches(found["mockApplication"]), [])
        XCTAssertNotEqual(found["mockApplication"]?.kind, 5)
        XCTAssertEqual(touches(found["fill"]), [])
        XCTAssertEqual(touches(found["memoizedRows"]), [])
        XCTAssertEqual(touches(found["redisLabel"]), [])
        XCTAssertTrue(LivingResources.read(["let total = price + tax", "userCache[id] = rows", "answer = llm.complete(text)",
                                            "client = LLMClient()", "conn = database.open()", "embeddings = []"]).isEmpty)
    }

    func testAModelIsTheLibraryTheCodeUses() throws {
        let found = blocks([
            "lib/ai.ts": """
            import OpenAI from "openai";
            const openai = new OpenAI();
            export async function summarize(text: string) {
              return openai.chat.completions.create({ model: "m", messages: [{ role: "user", content: text }] });
            }
            export function wordCount(text: string) { return text.split(" ").length; }
            """,
            "review.py": """
            import anthropic


            class Reviewer:
                def __init__(self):
                    self.client = anthropic.Anthropic()

                def review(self, text):
                    return self.client.messages.create(model="m", max_tokens=400, messages=[])

                def title(self, text):
                    return text.title()
            """,
        ])
        XCTAssertEqual(touches(found["summarize"]), [model])
        XCTAssertEqual(found["summarize"]?.touchSigns, ["openai"])
        XCTAssertEqual(found["summarize"]?.kind, 5)
        XCTAssertEqual(found["summarize"]?.aiSettings, ["model: \"m\""])
        XCTAssertEqual(touches(found["wordCount"]), [])
        XCTAssertEqual(touches(found["review"]), [model])
        XCTAssertEqual(found["review"]?.touchSigns, ["client (anthropic)"])
        XCTAssertEqual(touches(found["title"]), [])
    }

    func testAModelIsTheAddressOfItsServiceOrTheProgramOfAnAssistant() {
        let found = blocks([
            "Embed.swift": """
            import Foundation
            struct Embedder {
                func embed(_ text: String) -> URLRequest { URLRequest(url: URL(string: "https://api.openai.com/v1/embeddings")!) }
                func mirror(_ text: String) -> URLRequest { URLRequest(url: URL(string: "https://api.openai.com.example.org/v1")!) }
                func local(_ text: String) -> URLRequest { URLRequest(url: URL(string: "http://localhost:11434/api/generate")!) }
                func page(_ text: String) -> URLRequest { URLRequest(url: URL(string: "http://localhost:3000/api/generate")!) }
            }
            struct Images {
                private static let endpoint = "https://api.openai.com/v1/images/generations"
                private static let folder = "https://example.org/images"
                func draw(_ prompt: String) -> URLRequest { URLRequest(url: URL(string: Self.endpoint)!) }
                func store(_ name: String) -> URL { URL(string: Self.folder)!.appendingPathComponent(name) }
                func turn(_ text: String) async throws -> Answer { try await connection.request("session/prompt", ["prompt": text]) }
                func route(_ text: String) -> String { "/api/session/prompt/" + text }
            }
            """,
            "ask.py": """
            import subprocess


            def ask(prompt):
                return subprocess.run(
                    ["claude", "-p", prompt], capture_output=True)


            def status():
                return subprocess.run(["git", "status"], capture_output=True)


            def greet():
                return print("claude")
            """,
            "run.mjs": """
            import { spawn } from "node:child_process";
            export function runModel(model) { return spawn("/usr/local/bin/ollama run", [model]); }
            export function runTests() { return spawn("npm", ["test"]); }
            """,
        ])
        XCTAssertEqual(touches(found["embed"]), [model])
        XCTAssertEqual(found["embed"]?.touchSigns, ["api.openai.com"])
        XCTAssertEqual(touches(found["mirror"]), [])
        XCTAssertEqual(touches(found["local"]), [model])
        XCTAssertEqual(touches(found["page"]), [])
        XCTAssertEqual(touches(found["draw"]), [model])
        XCTAssertEqual(found["draw"]?.touchSigns, ["endpoint (api.openai.com)"])
        XCTAssertEqual(touches(found["store"]), [])
        XCTAssertEqual(touches(found["turn"]), [model])
        XCTAssertEqual(touches(found["route"]), [])
        XCTAssertEqual(touches(found["ask"]), [model])
        XCTAssertEqual(found["ask"]?.touchSigns, ["claude"])
        XCTAssertEqual(touches(found["status"]), [])
        XCTAssertEqual(touches(found["greet"]), [])
        XCTAssertEqual(touches(found["runModel"]), [model])
        XCTAssertEqual(touches(found["runTests"]), [])
    }

    func testADatabaseIsFollowedFromTheFileThatOpensItToTheFilesThatUseIt() {
        let found = blocks([
            "lib/db.ts": """
            import { PrismaClient } from "@prisma/client";
            const globalForPrisma = globalThis as { prisma?: PrismaClient };
            export const prisma = globalForPrisma.prisma ?? new PrismaClient();
            """,
            "lib/index.ts": "export { prisma } from \"./db\";\n",
            "app/users.ts": """
            import { prisma } from "../lib/db";
            export async function listUsers() { return prisma.user.findMany(); }
            export function userLabel(user: { name: string }) { return user.name.trim(); }
            """,
            "app/orders.ts": """
            import { prisma as store } from "../lib";
            export async function listOrders() { return store.order.findMany(); }
            """,
            "app/db.py": """
            from sqlalchemy import create_engine
            from sqlalchemy.orm import sessionmaker

            engine = create_engine("sqlite://")
            SessionLocal = sessionmaker(bind=engine)
            """,
            "app/orders.py": """
            from app.db import SessionLocal


            def open_orders():
                session = SessionLocal()
                return session.query(Order).all()


            def order_title(order):
                return order.title
            """,
        ])
        XCTAssertEqual(touches(found["listUsers"]), [database])
        XCTAssertEqual(found["listUsers"]?.touchSigns, ["prisma (@prisma/client)"])
        XCTAssertEqual(touches(found["userLabel"]), [])
        XCTAssertEqual(touches(found["listOrders"]), [database])
        XCTAssertEqual(touches(found["open_orders"]), [database])
        XCTAssertEqual(touches(found["order_title"]), [])
    }

    func testDatabasesAndCachesOfGoRustAndSwift() {
        let found = blocks([
            "store/store.go": """
            package store

            import (
            \t"database/sql"

            \t"github.com/redis/go-redis/v9"
            )

            type Store struct {
            \tdb    *sql.DB
            \tcache *redis.Client
            \tname  string
            }

            func (s *Store) Load(id string) error {
            \t_, err := s.db.Exec(loadQuery, id)
            \treturn err
            }

            func (s *Store) Warm(id string) {
            \ts.cache.Get(ctx, id)
            }

            func (s *Store) Title() string {
            \treturn s.name
            }
            """,
            "src/load.rs": """
            pub async fn load(pool: &sqlx::PgPool) -> Vec<Row> {
                sqlx::query_as::<_, Row>(QUERY).fetch_all(pool).await.unwrap()
            }

            pub fn label(row: &Row) -> String {
                row.name.clone()
            }
            """,
            "Thumbs.swift": """
            import Foundation
            final class Thumbs {
                private let cache = NSCache<NSString, NSData>()
                func thumb(_ key: String) -> NSData? { cache.object(forKey: key as NSString) }
                func keyName(_ key: String) -> String { key.lowercased() }
                func rows(_ db: Store) -> [Row] { db.run("SELECT id FROM thumbs WHERE size > 0") }
            }
            """,
            "rates.py": """
            from functools import lru_cache, partial


            @lru_cache(maxsize=8)
            def rate(currency):
                return fetch(currency)


            def half(value):
                return partial(divide, 2)(value)
            """,
        ])
        XCTAssertEqual(touches(found["Load"]), [database])
        XCTAssertEqual(touches(found["Warm"]), [cache])
        XCTAssertEqual(touches(found["Title"]), [])
        XCTAssertEqual(touches(found["load"]), [database])
        XCTAssertEqual(touches(found["label"]), [])
        XCTAssertEqual(touches(found["thumb"]), [cache])
        XCTAssertEqual(touches(found["keyName"]), [])
        XCTAssertEqual(touches(found["rows"]), [database])
        XCTAssertEqual(touches(found["rate"]), [cache])
        XCTAssertEqual(touches(found["half"]), [])
    }

    func testALibraryIsKnownByItsWholeNameAndAProjectFileOfThatNameIsNotOne() {
        let found = blocks([
            "openai.py": "def complete(text):\n    return text\n",
            "main.py": """
            import openai
            from redis_helpers import connect


            def answer(text):
                return openai.complete(text)


            def join():
                return connect()
            """,
            "page.ts": """
            import { cache as remember } from "react";
            import { useMemo } from "react";
            import { openaiTheme } from "openai-theme";
            export const load = remember(async (id: string) => fetchRow(id));
            export function rows(list: number[]) { return useMemo(() => list, [list]); }
            export function theme() { return openaiTheme.dark; }
            export function kept(id: string) { return remember(() => id); }
            """,
        ])
        XCTAssertEqual(touches(found["answer"]), [])
        XCTAssertEqual(touches(found["join"]), [])
        XCTAssertEqual(touches(found["rows"]), [])
        XCTAssertEqual(touches(found["theme"]), [])
        XCTAssertEqual(touches(found["kept"]), [cache])
        XCTAssertEqual(ResourceLibraries.find(.script, "@ai-sdk/openai").map(\.name), ["@ai-sdk"])
        XCTAssertEqual(ResourceLibraries.find(.script, "openai-theme").map(\.name), [])
        XCTAssertEqual(ResourceLibraries.find(.python, "google.genai.types").map(\.name), ["google.genai"])
        XCTAssertEqual(ResourceLibraries.find(.python, "google.cloud.storage").map(\.name), [])
        XCTAssertEqual(ResourceLibraries.find(.go, "github.com/jackc/pgx/v5/pgxpool").map(\.name), ["github.com/jackc/pgx"])
    }

    func testAScenarioNamesTheModelItsStepsReach() throws {
        let texts = [
            "server.js": """
            import Anthropic from "@anthropic-ai/sdk";
            const anthropic = new Anthropic();
            function reply(req) { return anthropic.messages.create({ model: "m", messages: req.body }); }
            function enrollment(req) { return { status: "ENROLLMENT_OPEN", installments: 3 }; }
            app.post('/reply', reply);
            app.get('/enrollment', enrollment);
            """,
        ]
        let found = EntryScenarios.find(SourceCodeIndex.analyze(texts: texts)) { texts[$0] ?? "" }
        let reply = try XCTUnwrap(found.first { $0.title.contains("/reply") })
        XCTAssertEqual(reply.touches.map(\.resource), ["AI"])
        XCTAssertEqual(reply.touches.first?.line, 3)
        let enrollment = try XCTUnwrap(found.first { $0.title.contains("/enrollment") })
        XCTAssertEqual(enrollment.touches.map(\.resource), [])
    }
}
