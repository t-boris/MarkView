import XCTest
@testable import MarkViewCore

final class SystemMapTests: XCTestCase {
    private func end(_ action: String, _ address: String, target: String = "", medium: String = "messaging",
                     path: String = "a.go", quote: String = "nc.Publish()") -> SystemMap.End {
        .init(action: action, medium: medium, address: address, target: target, evidence: .init(path: path, line: 1, quote: quote))
    }

    private func application(_ name: String, folders: [String]) -> SystemMap.Application {
        .init(name: name, kind: "service", tech: "Go", summary: "", folders: folders, declarations: [],
              evidence: .init(path: "a.go", line: 1, quote: "nc.Publish()"))
    }

    func testMessagesTieTheSenderToTheReceiver() {
        var map = SystemMap()
        map.applications = ["router", "gateway", "board"].map { application($0, folders: ["services/" + $0]) }
        map.services = [.init(name: "NATS", kind: "queue", summary: "", declarations: [], evidence: nil)]
        map.ends = [
            "router": [end("sends_command", "cmd.execution.submit"), end("publishes", "evt.order.accepted", target: "NATS")],
            "gateway": [end("handles_command", "cmd.execution.*")],
            "board": [end("subscribes", "evt.>"), end("subscribes", ">")],
        ]
        map.link()
        XCTAssertEqual(map.links.map { "\($0.from) \($0.kind) \($0.to)" },
                       ["router uses NATS", "router events board", "router commands gateway"])
    }

    func testARemarkOrAListInAnAddressDoesNotMatchEverything() {
        XCTAssertEqual(SystemMap.addresses("md.quote.* / md.greeks (virtual feed), evt.a"), ["md.quote.*", "md.greeks", "evt.a"])
        XCTAssertEqual(SystemMap.addresses("GET /trace (port 9090)"), ["/trace"])
        XCTAssertEqual(SystemMap.addresses("DOMAIN_EVENTS: evt.position.updated, evt.risk.violation"),
                       ["evt.position.updated", "evt.risk.violation"])
        XCTAssertEqual(SystemMap.addresses("subjects taken from the record"), [""])
    }

    func testACallNamesItsTargetOrFindsTheOnlyServerOfItsRoute() {
        var map = SystemMap()
        map.applications = ["web", "core", "chat"].map { application($0, folders: ["apps/" + $0]) }
        map.ends = [
            "web": [end("calls", "/api/v1/orders/*", medium: "http"), end("calls", "", target: "chat", medium: "http")],
            "core": [end("serves", "/api/v1/orders", medium: "http")],
            "chat": [end("serves", "/api/v1/chat", medium: "http")],
        ]
        map.link()
        XCTAssertEqual(map.links.map { "\($0.from) \($0.kind) \($0.to)" }, ["web calls chat", "web calls core"])
    }

    func testOnlyWhatTheFilesShowIsKept() {
        var map = SystemMap()
        map.applications = [application("api", folders: ["api"])]
        map.services = [.init(name: "Redis", kind: "cache", summary: "", declarations: [],
                              evidence: .init(path: "a.go", line: 9, quote: "redis.NewClient"))]
        map.ends = ["api": [end("publishes", "evt.a", quote: "nc.Publish()"), end("publishes", "evt.b", quote: "invented call")]]
        var check = SystemCitationCheck { $0 == "a.go" ? "package main\n  nc.Publish()\n" : nil }
        map.prove(declarations: ["a.go", "Dockerfile"], check: &check)
        XCTAssertEqual(map.ends["api"]?.map(\.address), ["evt.a"])
        XCTAssertEqual(map.ends["api"]?.first?.evidence?.line, 2)
        XCTAssertTrue(map.services.isEmpty)
        XCTAssertEqual(map.unproven, 2)
        XCTAssertEqual(map.unaccounted, ["a.go", "Dockerfile"])
    }

    func testAFileBelongsToTheNarrowestFolderThatHoldsIt() {
        var map = SystemMap()
        map.applications = [application("root", folders: ["."]), application("bot", folders: ["tools/bot/"])]
        XCTAssertEqual(map.owner(of: "tools/bot/main.go"), "bot")
        XCTAssertEqual(map.owner(of: "tools/bottle.go"), "root")

        var two = SystemMap()
        two.applications = ["recorder", "replay"].map { name in
            var app = application(name, folders: ["services/recorder"])
            app.declarations = ["services/recorder/cmd/\(name)/main.go"]
            return app
        }
        XCTAssertEqual(two.owner(of: "services/recorder/cmd/replay/flags.go"), "replay")
        XCTAssertEqual(two.owner(of: "services/recorder/tape.go"), "recorder")
    }

    func testAServiceOnlyAnApplicationNamesIsStillListed() {
        var map = SystemMap()
        map.applications = [application("api", folders: ["api"])]
        map.ends = ["api": [end("calls", "", target: "Alpaca", medium: "http", quote: "alpaca.New()")]]
        var check = SystemCitationCheck { _ in "nc.Publish()\nalpaca.New()" }
        map.prove(declarations: [], check: &check)
        XCTAssertEqual(map.services.map(\.name), ["Alpaca"])
        XCTAssertEqual(map.links.map { "\($0.from) \($0.kind) \($0.to)" }, ["api uses Alpaca"])
    }

    func testOneProgramSpelledTwoWaysStaysOne() {
        var map = SystemMap()
        map.applications = [application("brf (bf-cli)", folders: ["apps/bf-cli"]), application("desk", folders: ["apps/desk"])]
        map.services = [.init(name: "OpenAI API", kind: "external", summary: "", declarations: [],
                              evidence: .init(path: "a.go", line: 1, quote: "nc.Publish()"))]
        map.services += ["NATS", "NATS JetStream"].map {
            .init(name: $0, kind: "queue", summary: "", declarations: [], evidence: .init(path: "a.go", line: 1, quote: "nc.Publish()"))
        }
        map.ends = ["desk": [end("spawns", "", target: "brf", medium: "process"), end("calls", "", target: "OpenAI", medium: "http")],
                    "brf (bf-cli)": [end("spawns", "", target: "Codex CLI", medium: "process"),
                                     end("uses", "", target: "codex", medium: "process"),
                                     end("spawns", "", target: "ps", medium: "process"),
                                     end("spawns", "", target: "macOS osascript", medium: "process")]]
        var check = SystemCitationCheck { _ in "nc.Publish()" }
        map.prove(declarations: [], check: &check)
        XCTAssertEqual(map.services.map(\.name), ["OpenAI API", "NATS", "Codex"])
        XCTAssertEqual(map.links.map { "\($0.from) \($0.to)" },
                       ["brf (bf-cli) Codex", "desk OpenAI API", "desk brf (bf-cli)"])
    }

    func testARequestThroughAPlatformReachesTheApplicationThatServesIt() {
        var map = SystemMap()
        map.applications = ["signal", "worker"].map { application($0, folders: ["services/" + $0]) }
        map.services = [.init(name: "Cloudflare Workers", kind: "platform", summary: "", declarations: [], evidence: nil)]
        map.ends = ["signal": [end("calls", "POST /v1/claim-next", target: "Cloudflare Workers", medium: "http")],
                    "worker": [end("serves", "/v1/claim-next", medium: "http")]]
        map.link()
        XCTAssertEqual(map.links.map { "\($0.from) \($0.kind) \($0.to)" }, ["signal calls worker"])
    }

    func testWhatARelaySendsReachesThoseWhoListenForWhatNobodyPublishes() {
        var map = SystemMap()
        map.applications = ["relay", "search", "chat", "screen"].map { application($0, folders: ["services/" + $0]) }
        map.ends = ["relay": [end("publishes", "*")],
                    "search": [end("subscribes", "bundle.>"), end("publishes", "evt.indexed")],
                    "chat": [end("subscribes", "evt.indexed")],
                    // A screen listening for changed rows does not hear the message relay.
                    "screen": [end("subscribes", "orders.master_orders", medium: "websocket")]]
        map.link()
        XCTAssertEqual(map.links.map { "\($0.from) \($0.kind) \($0.to)" }, ["relay events search", "search events chat"])
    }

    func testAnotherViewGetsTheApplicationsAndLinksItDidNotDraw() {
        var map = SystemMap()
        map.applications = [application("api", folders: ["services/api"]), application("web", folders: ["apps/web"])]
        map.services = [.init(name: "PostgreSQL", kind: "database", summary: "", declarations: [], evidence: nil)]
        map.ends = ["web": [end("calls", "", target: "api", medium: "http")],
                    "api": [end("uses", "", target: "PostgreSQL", medium: "database")]]
        map.link()
        let overlay = map.overlay(on: [.init(id: "p:pg", name: "PostgreSQL", kind: "datastore", path: nil),
                                       .init(id: "p:back", name: "Backend", kind: "service", path: "services/api/Dockerfile")],
                                  joined: [("p:pg", "p:back")])
        XCTAssertEqual(map.overlay(on: [.init(id: "p:api", name: "api service", kind: "service", path: nil)],
                                   joined: []).additions.map(\.name), ["web", "PostgreSQL"])
        XCTAssertEqual(overlay.additions.map(\.name), ["web"])
        XCTAssertEqual(overlay.edges.map { "\($0.source) \($0.label) \($0.target)" }, ["system:web calls p:back"])
    }

    /// The map of the deployment names things in its own words. What it draws from a file that declares one application
    /// is that application, and a database of local development or of a test run is not the one the applications reach
    /// in real use (BUG-180: the application stood twice, once on its platform and once on "place not stated").
    func testADrawnThingIsTheApplicationItsFileDeclaresAndATestDatabaseIsNotTheOneInUse() {
        var map = SystemMap()
        var shop = application("shop", folders: ["src"]), backup = application("backup", folders: ["ops/backup"])
        shop.declarations = ["package.json", "hosting.json"]
        backup.declarations = ["package.json", "ops/backup/Dockerfile"]
        map.applications = [shop, backup]
        map.services = [.init(name: "PostgreSQL", kind: "database", summary: "", declarations: [], evidence: nil)]
        map.ends = ["shop": [end("uses", "", target: "PostgreSQL", medium: "database")]]
        map.link()
        let drawn: [SystemMap.Drawn] = [
            .init(id: "p:site", name: "Storefront", kind: "app", path: "hosting.json"),
            .init(id: "p:tool", name: "Scripts", kind: "service", path: "package.json"),
            .init(id: "p:local", name: "shop", kind: "app", path: "compose.yaml", staged: true),
            .init(id: "p:dev-db", name: "db", kind: "datastore", path: "compose.yaml", tech: "PostgreSQL", staged: true)]
        let overlay = map.overlay(on: drawn, joined: [])
        XCTAssertEqual(overlay.named["p:site"], "shop", "the file it is drawn from declares this application alone")
        XCTAssertEqual(overlay.named["p:local"], "shop", "the same application as it runs for development")
        XCTAssertNil(overlay.named["p:tool"], "a file two applications are declared in names neither")
        XCTAssertNil(overlay.named["p:dev-db"])
        XCTAssertEqual(overlay.additions.map(\.id), ["system:backup", "system:PostgreSQL"])
        XCTAssertEqual(overlay.edges.map { "\($0.source) > \($0.target)" }, ["p:site > system:PostgreSQL"],
                       "the link starts at the one in real use and ends at a database whose place nothing states")
        // Without the development and test things the same database is the one the map draws.
        let plain = map.overlay(on: [.init(id: "p:db", name: "main", kind: "datastore", path: nil, tech: "PostgreSQL")], joined: [])
        XCTAssertEqual(plain.named["p:db"], "PostgreSQL")
    }

    /// A store an application keeps for itself stands beside it: an embedded database is its own file and a server it
    /// starts runs where it runs. Of a store that is only reached nothing says where it is (Boris, 2026-12-27: "show
    /// the databases, that ours is local").
    func testAStoreAnApplicationKeepsForItselfIsItsOwnAndLocal() {
        var map = SystemMap()
        map.applications = [application("desk", folders: ["apps/desk"]), application("server", folders: ["cmd/server"]),
                            application("relay", folders: ["tools/relay"])]
        map.services = ["SQLite", "PostgreSQL", "Redis"].map { .init(name: $0, kind: "database", summary: "", declarations: [], evidence: nil) }
            + [.init(name: "Stripe", kind: "external", summary: "", declarations: [], evidence: nil)]
        map.ends = ["desk": [end("uses", "", target: "SQLite", medium: "database"), end("calls", "", target: "Stripe", medium: "http")],
                    "server": [end("spawns", "", target: "PostgreSQL", medium: "process"), end("writes", "orders", target: "PostgreSQL", medium: "database"),
                               end("uses", "", target: "SQLite", medium: "database")],
                    "relay": [end("reads", "rooms", target: "Redis", medium: "database"), end("reads", "orders", target: "PostgreSQL", medium: "database")]]
        map.link()
        let overlay = map.overlay(on: [.init(id: "p:desk", name: "Desk", kind: "app", path: "apps/desk/Info.plist")], joined: [])
        let stores = overlay.additions.filter { $0.kind == "datastore" }.map { "\($0.id) \($0.local ? "local" : "somewhere")" }
        XCTAssertEqual(stores, ["system:SQLite@desk local", "system:SQLite@server local", "system:PostgreSQL@server local",
                                "system:PostgreSQL somewhere", "system:Redis somewhere"])
        XCTAssertEqual(overlay.additions.first { $0.name == "Stripe" }?.local, false, "an outside service is nobody's own")
        XCTAssertEqual(overlay.named["p:desk"], "desk", "the drawn application is named, so its code can be found")
        XCTAssertEqual(overlay.named["system:SQLite@server"], "SQLite")
        let lines = Set(overlay.edges.map { "\($0.source) > \($0.target)" })
        XCTAssertTrue(lines.isSuperset(of: ["p:desk > system:SQLite@desk", "system:server > system:SQLite@server",
                                            "system:server > system:PostgreSQL@server", "system:relay > system:PostgreSQL",
                                            "system:relay > system:Redis", "p:desk > system:Stripe"]), "\(lines.sorted())")
    }

    func testTheLivingMapStandsOnTheApplications() {
        let index = SourceCodeIndex.analyze(texts: [
            "services/pay/a.go": "package main\n\nfunc main() {\n\tpay()\n}\n\nfunc pay() {}\n",
            "apps/web/b.js": "export function open() { return 1 }\n",
            "tools/c.js": "export function tool() { return 2 }\n",
        ])
        var system = SystemMap()
        system.applications = [application("pay", folders: ["services/pay"]), application("web", folders: ["apps/web"])]
        let map = LivingMap.make(index, system: system) { _ in true }
        XCTAssertEqual(map.systems.map(\.name), ["pay", "web", "Outside the applications"])
        XCTAssertEqual(map.systems.map(\.kind), ["service", "service", nil])
        XCTAssertTrue(map.units.allSatisfy { $0.module < map.systems[$0.system].modules.count })
    }

    func testAnEmbeddedDatabaseIsFoundByItsImport() {
        var map = SystemMap()
        map.applications = ["mac", "api"].map { name in
            var app = application(name, folders: [name])
            app.declarations = [name + "/Manifest"]
            return app
        }
        let files = ["mac/Store.swift": "import Foundation\nimport SQLite3\n",
                     "api/db.go": "import (\n\t_ \"modernc.org/sqlite\"\n)\n",
                     "api/notes.go": "// we moved away from \"better-sqlite3\"\n"]
        map.addEmbeddedStores(paths: Array(files.keys)) { files[$0] }
        var check = SystemCitationCheck { files[$0] }
        map.prove(declarations: ["mac/Manifest", "api/Manifest"], check: &check)
        XCTAssertEqual(map.services.map(\.name), ["SQLite"])
        XCTAssertEqual(map.services.map(\.kind), ["database"])
        XCTAssertEqual(map.links.map { "\($0.from) \($0.kind) \($0.to)" }.sorted(), ["api uses SQLite", "mac uses SQLite"])
    }

    func testALineNoEndAccountsForIsAskedAbout() {
        var map = SystemMap()
        map.applications = [application("gw", folders: ["gw"]), application("other", folders: ["other"])]
        let files = ["gw/a.go": "sub := nc.Subscribe(subjects.Paper, handle)\n",
                     "gw/cancel.go": "package gw\n\n\tFilterSubject: subjects.OrderCancel(account),\n// nc.Subscribe(old)\n",
                     "gw/cloud.go": "run(\"kubectl\", \"get\")\nrun(\"gh\")\nlabel := \"ask claude nicely\"\n",
                     "gw/state.ts": "// analytics.state is read below\nconst subject = `analytics.state.${symbol}`\n",
                     "gw/redis.go": "exec(\"redis-cli\")\nimport eslint from \"eslint\"\nreturn \"out=$(mysqladmin ping)\"\n",
                     "gw/tools.swift": "case jscpd, swiftlint, other\n",
                     "other/b.go": "nc.Subscribe(x, y)\n"]
        map.ends = ["gw": [end("subscribes", "cmd.paper", path: "gw/a.go", quote: "nc.Subscribe(subjects.Paper"),
                           end("spawns", "", target: "GitHub", medium: "process"),
                           end("uses", "", target: "Upstash Redis", medium: "database")],
                    "other": [end("handles_command", "analytics.state.*"), end("subscribes", "cmd.paper")]]
        let unread = map.unreadSites(of: "gw", paths: Array(files.keys)) { files[$0] }
        XCTAssertEqual(unread.map { "\($0.path):\($0.line)" }, ["gw/cancel.go:3", "gw/state.ts:2", "gw/cloud.go:1", "gw/redis.go:3", "gw/redis.go:1", "gw/tools.swift:1"])
    }

    func testACopyOfTheDatabaseAndAPathInsideABucketShareData() {
        func end(_ action: String, _ medium: String, _ target: String, _ address: String) -> SystemMap.End {
            SystemMap.End(action: action, medium: medium, address: address, target: target, evidence: nil)
        }
        XCTAssertTrue(SystemMap.shares(end("writes", "database", "PostgreSQL", "workspaces"),
                                       end("reads", "database", "PostgreSQL", "*")))
        XCTAssertTrue(SystemMap.shares(end("writes", "database", "PostgreSQL", "workspaces"),
                                       end("reads", "database", "PostgreSQL", "public.*, auth.*")))
        XCTAssertFalse(SystemMap.shares(end("writes", "database", "SQLite", "workspaces"),
                                        end("reads", "database", "PostgreSQL", "*")))
        XCTAssertTrue(SystemMap.shares(end("writes", "sdk", "Google Cloud Storage", "backups"),
                                       end("reads", "sdk", "Google Cloud Storage", "backups/journal/*")))
        XCTAssertFalse(SystemMap.shares(end("writes", "sdk", "Google Cloud Storage", "backups/journal/*"),
                                        end("reads", "sdk", "Google Cloud Storage", "media")))
    }

    func testALibrarysToolIsAskedOfTheApplicationThatUsesIt() {
        var map = SystemMap()
        map.applications = [application("app", folders: ["app"]), application("helper", folders: ["helper"])]
        map.libraries = [.init(name: "core", folders: ["core"], declarations: [])]
        map.ends = ["app": [end("spawns", "", path: "core/run.swift", quote: "start")],
                    "helper": []]
        let files = ["core/tools.swift": "case swiftlint\n"]
        XCTAssertEqual(map.unreadSites(of: "app", paths: Array(files.keys)) { files[$0] }.map(\.path), ["core/tools.swift"])
        XCTAssertEqual(map.unreadSites(of: "helper", paths: Array(files.keys)) { files[$0] }, [])
    }

    func testAnotherApplicationsAddressIsAskedAboutAndAHostedOneIsNamed() {
        var map = SystemMap()
        var admin = application("admin", folders: ["admin"])
        admin.declarations = ["admin/Dockerfile"]
        map.applications = [admin, application("master-portal", folders: ["master"]),
                            application("shop", folders: ["shop"]), application("shop-journal", folders: ["journal"])]
        map.ends = ["admin": [end("calls", "https://shop-journal-10048.europe.run.app/append", target: "Google Cloud")]]
        let files = ["admin/page.tsx": "import { masterPortalUrl } from './invite'\nredirect(new URL('/x', masterPortalUrl()))\n"]
        XCTAssertEqual(map.unreadSites(of: "admin", paths: Array(files.keys)) { files[$0] }.map(\.line), [2])
        var check = SystemCitationCheck { _ in "nc.Publish()" }
        map.prove(declarations: ["admin/Dockerfile"], check: &check)
        XCTAssertEqual(map.ends["admin"]?.first?.target, "shop-journal")
    }

    func testOneToolOfAnEnumerationStandsForAll() {
        var map = SystemMap()
        var app = application("api", folders: ["api"])
        app.declarations = ["api/Dockerfile"]
        map.applications = [app]
        map.ends = ["api": [end("spawns", "", target: "jscpd", medium: "process", path: "api/t.swift",
                                quote: "case jscpd, periphery, other")]]
        var check = SystemCitationCheck { _ in "case jscpd, periphery, other" }
        map.prove(declarations: ["api/Dockerfile"], check: &check)
        XCTAssertEqual(map.services.map(\.name).sorted(), ["Periphery", "jscpd"])
    }

    func testAToolIsNamedByTheProductItReaches() {
        var map = SystemMap()
        var app = application("api", folders: ["api"])
        app.declarations = ["api/Dockerfile"]
        map.applications = [app]
        map.ends = ["api": [end("spawns", "", target: "kubectl", medium: "process"),
                            end("spawns", "", target: "neonctl", medium: "process")]]
        var check = SystemCitationCheck { _ in "nc.Publish()" }
        map.prove(declarations: ["api/Dockerfile"], check: &check)
        XCTAssertEqual(map.services.map(\.name).sorted(), ["Kubernetes", "Neon"])
    }

    func testWhatProgramsPublishToIsABroker() {
        var map = SystemMap()
        map.applications = [application("api", folders: ["api"])]
        map.services = [.init(name: "NATS", kind: "external", summary: "", declarations: [],
                              evidence: .init(path: "a.go", line: 1, quote: "nc.Publish()"))]
        map.ends = ["api": [end("publishes", "evt.x", target: "NATS")]]
        var check = SystemCitationCheck { _ in "nc.Publish()" }
        var declared = map.applications[0]
        declared.declarations = ["api/Dockerfile"]
        map.applications = [declared]
        map.prove(declarations: ["api/Dockerfile"], check: &check)
        XCTAssertEqual(map.services.map(\.kind), ["queue"])
    }

    func testSharedDataIsDrawnOnlyWhereItIsAllTwoProgramsHave() {
        var map = SystemMap()
        map.applications = ["chat", "bridge", "core"].map { application($0, folders: [$0]) }
        map.ends = ["chat": [end("writes", "outbox", medium: "database"), end("calls", "", target: "core", medium: "http")],
                    "bridge": [end("reads", "outbox", medium: "database")],
                    "core": [end("writes", "ledger", medium: "database"), end("reads", "outbox", medium: "database")]]
        map.link()
        XCTAssertEqual(map.connections.map { "\($0.from) \($0.kind) \($0.to)" },
                       ["chat data bridge", "chat calls core"])
    }

    func testBuildDeclarationsAreFoundAndTestMaterialIsNot() {
        let files = [
            "services/a/main.go": "package main\n\nfunc main() {\n}\n",
            "services/a/helper.go": "package main\n",
            "apps/web/Dockerfile": "FROM node",
            "apps/web/package.json": #"{"scripts": {"start": "next start"}}"#,
            "packages/ui/package.json": #"{"name": "ui"}"#,
            "tests/e2e/Dockerfile": "FROM node",
            "infra/docker-compose.app.yml": "services:",
        ]
        XCTAssertEqual(SystemDeclarations.read(paths: files.keys) { files[$0] },
                       ["apps/web/Dockerfile", "apps/web/package.json", "infra/docker-compose.app.yml", "services/a/main.go"])
    }
}
