import MarkViewCore
import Darwin
import os
import XCTest
@testable import MarkView

/// Model checks of the server connections and of the development server the session starts.
extension UIStudioLifetimeHostTests {
    @MainActor func testServerConnectionsModel() throws {
        let checks = try ServerConnectionChecks()
        defer { checks.cleanUp() }
        checks.clocks()
        checks.bundlerClocks()
        checks.olderEnvironments()
        checks.writeApplication()
        checks.writePackages()
        let found = checks.discovery()
        checks.leftAsTheyAre(found)
        checks.testSecrets(found)
        checks.anonKeys(found)
        checks.serviceKeys()
        checks.copiedRoleClaims()
        checks.secretsAndOverrides(found)
        checks.savedChoicesAndEnvFiles()
        checks.writeReadme()
        checks.developmentValues()
    }

    @MainActor func testDevelopmentServerLifecycle() async throws {
        let checks = try DevServerChecks()
        defer { checks.cleanUp() }
        await checks.stoppedServer()
        await checks.exitingServer()
        await checks.launchEnvironment()
        await checks.simulatedEnvironment()
        checks.connectionPolicy()
    }
}

@MainActor
private final class ServerConnectionChecks: StudioAssertionChecking {
    let fm = FileManager.default
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mv-studio-model-" + UUID().uuidString, isDirectory: true)
    lazy var base: URL = tmp.appendingPathComponent("connections")
    lazy var app: URL = base.appendingPathComponent("apps/web")

    init() throws {
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: tmp)
    }

    private func clockReason(_ dependencies: [String: String], _ scripts: [String: String], command: String = "npm run dev") -> String? {
        let folder = tmp.appendingPathComponent("clock-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let package: [String: Any] = ["dependencies": dependencies, "scripts": scripts]
        try? JSONSerialization.data(withJSONObject: package).write(to: folder.appendingPathComponent("package.json"))
        return StudioServerClock.realClockReason(command: command, folder: folder)
    }
    private func write(_ path: String, _ text: String) {
        let file = base.appendingPathComponent(path)
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: file, atomically: true, encoding: .utf8)
    }

    func clocks() {
        // DEC-006: a webpack dev server keeps the real clock; Turbopack and the others follow the scenario.
        check("DEC-006 Next.js 16 (Turbopack) follows the scenario's clock", clockReason(["next": "16.2.1"], ["dev": "next dev"]) == nil)
        check("DEC-006 Next.js 16 told to use webpack keeps the real clock", clockReason(["next": "16.2.1"], ["dev": "next dev --webpack"]) != nil)
        check("DEC-006 Next.js 15 keeps the real clock unless it runs Turbopack",
              clockReason(["next": "^15.1.0"], ["dev": "next dev"]) != nil && clockReason(["next": "^15.1.0"], ["dev": "next dev --turbopack"]) == nil)
        check("DEC-006 an unreadable Next.js version is taken as webpack", clockReason(["next": "workspace:*"], ["dev": "next dev"]) != nil)
        check("DEC-006 Create React App and webpack serve keep the real clock",
              clockReason(["react-scripts": "5.0.1"], ["start": "react-scripts start"], command: "npm start") != nil
              && clockReason(["webpack": "^5.0.0"], ["serve": "webpack serve --port 8085"], command: "pnpm run serve") != nil)
    }

    func bundlerClocks() {
        // BUG-081: Rspack bundles watchpack and compiles lazy chunks inside the page's request, so it rebuilt without end.
        check("BUG-081 an Rspack dev server behind a named script keeps the real clock",
              clockReason(["@rspack/cli": "^1.7.6"], ["dev:renderer": "rspack serve -c rspack.renderer.config.ts"],
                          command: "pnpm run dev:renderer") != nil
              && clockReason(["@rspack/cli": "^1.7.6"], ["dev": "rspack dev"]) != nil)
        check("BUG-081 Rsbuild, Rspress and Modern.js dev servers keep the real clock",
              clockReason(["@rsbuild/core": "^1.0.0"], ["dev": "rsbuild dev --open"]) != nil
              && clockReason(["rspress": "^1.0.0"], ["dev": "rspress dev"]) != nil
              && clockReason(["@modern-js/app-tools": "^2.0.0"], ["dev": "modern dev"]) != nil)
        check("BUG-081 an Rspack production build script does not count as a dev server",
              clockReason(["@rspack/cli": "^1.7.6"], ["dev": "rspack build && node server.js"]) == nil)
        check("DEC-006 Vite and a Python server follow the scenario's clock (where they can)",
              clockReason(["vite": "^5.0.0"], ["dev": "vite"]) == nil && clockReason([:], [:], command: "python3 server.py 8000") == nil)
    }

    func olderEnvironments() {
        // REQ-007: environments saved before the server connections, and a damaged entry, still load. A spec without the new
        // fields encodes exactly like a file written before them (nil optionals are left out).
        let oldFile = (try? JSONEncoder().encode(StudioEnvironmentSpec())) ?? Data()
        let oldSpec = try? JSONDecoder().decode(StudioEnvironmentSpec.self, from: oldFile)
        check("REQ-007 an environment saved before server connections loads", !String(decoding: oldFile, as: UTF8.self).contains("serverConnections")
              && oldSpec != nil && oldSpec?.serverConnections == nil && oldSpec?.keptSecrets == nil)
        var damagedObject = ((try? JSONSerialization.jsonObject(with: oldFile)) as? [String: Any]) ?? [:]
        damagedObject["serverConnections"] = [["variable": "API_URL", "mode": "bogus"], 7]
        let damaged = (try? JSONSerialization.data(withJSONObject: damagedObject)).flatMap { try? JSONDecoder().decode(StudioEnvironmentSpec.self, from: $0) }
        check("REQ-007 a damaged connection entry does not make the environment unreadable",
              damaged?.serverConnections?.first?.mode == .simulated && damaged?.serverConnections?.first?.variable == "API_URL"
              && damaged?.serverConnections?.last?.variable == "", "\(String(describing: damaged?.serverConnections))")
    }

    func writeApplication() {
        write("package.json", #"{"name":"root","workspaces":["apps/*","packages/*"]}"#)
        write("apps/web/package.json", #"{"name":"web","dependencies":{"@acme/bff":"*","react":"19.0.0"}}"#)
        write("apps/web/.env.example", """
            # Services
            API_URL=
            API_SECRET=
            NEXTAUTH_URL=http://localhost:3000
            REDIS_URL=redis://localhost:6379
            NEXT_PUBLIC_SUPABASE_URL=https://abc.supabase.co
            """)
        // A fake live-key shape, assembled so that secret scanners do not take the test file for a leaked key.
        let fakeLiveKey = "sk_" + "live_" + "abcdefgh12345678"
        write("apps/web/.env.local", """
            export API_SECRET="real-secret-value-123" # not for tests
            SUPABASE_ANON_KEY=eyJhbGciOiJIUzI1NiJ9.eyJyb2xlIjoiYW5vbiJ9.c2lnbmF0dXJl
            NEXT_PUBLIC_SUPABASE_URL='https://user:pw@abc.supabase.co/rest/?x=1#top'
            INTERNAL_API_URL=http://localhost:3000/api
            STRIPE_SECRET_KEY=\(fakeLiveKey)
            DATABASE_URL=postgres://u:p@localhost/db
            """)
        write("apps/web/app/page.tsx", "const r = await fetch(process.env.REPORTS_URL + '/x');\n")
        write("apps/web/app/page.test.tsx", "process.env.TEST_ONLY_URL\n")
        write("apps/web/e2e/seed.ts", "const pg = process.env.E2E_ONLY_URL ?? 'http://localhost:5432';\n")
    }

    func writePackages() {
        write("packages/bff/package.json", #"{"name":"@acme/bff"}"#)
        write("packages/bff/src/services.ts", """
            import dotenv from "dotenv";
            dotenv.config({ override: true });
            export const SERVICES = {
              core: {
                urlEnv: "CORE_URL",
                defaultUrl: "http://core:3045",
                basePath: "/api/v1",
              },
            };
            """)
        write("packages/other/package.json", #"{"name":"@acme/other"}"#)
        write("packages/other/index.ts", "fetch(process.env.OTHER_URL)\n")
        write("apps/web/node_modules/x/index.js", "fetch(process.env.NODE_MODULE_URL)\n")
    }

    func discovery() -> StudioConnectionDiscovery {
        let found = StudioConnections.discover(root: base, appFolder: app, appOrigin: "http://localhost:3000")
        let byName = Dictionary(uniqueKeysWithValues: found.connections.map { ($0.variable, $0) })
        check("REQ-007 URL variables come from env files, the app's sources and the workspace packages it depends on",
              Set(byName.keys) == ["CORE_URL", "NEXT_PUBLIC_SUPABASE_URL"], byName.keys.sorted().joined(separator: ","))
        check("REQ-007 a registry's default address names the service", byName["CORE_URL"]?.origin == "http://core:3045"
              && byName["CORE_URL"]?.basePath == "" && byName["CORE_URL"]?.foundIn == "packages/bff/src/services.ts:6",
              "\(String(describing: byName["CORE_URL"]))")
        check("REQ-007 an env value gives origin and path, without credentials, query or fragment",
              byName["NEXT_PUBLIC_SUPABASE_URL"]?.origin == "https://abc.supabase.co" && byName["NEXT_PUBLIC_SUPABASE_URL"]?.basePath == "/rest"
              && byName["NEXT_PUBLIC_SUPABASE_URL"]?.foundIn == "apps/web/.env.local", "\(String(describing: byName["NEXT_PUBLIC_SUPABASE_URL"]))")
        let skipped = Dictionary(uniqueKeysWithValues: found.notRedirected.map { ($0.variable, $0.reason) })
        return found
    }

    func leftAsTheyAre(_ found: StudioConnectionDiscovery) {
        let byName = Dictionary(uniqueKeysWithValues: found.connections.map { ($0.variable, $0) })
        let skipped = Dictionary(uniqueKeysWithValues: found.notRedirected.map { ($0.variable, $0.reason) })
        check("REQ-007 a variable without any address is left unset", byName["API_URL"] == nil && byName["REPORTS_URL"] == nil
              && skipped["API_URL"]?.contains("no address") == true && skipped["REPORTS_URL"] != nil)
        check("REQ-007 the app's own address, non-HTTP services and databases stay as they are",
              skipped["NEXTAUTH_URL"] != nil && skipped["REDIS_URL"]?.contains("redis:") == true && skipped["INTERNAL_API_URL"] != nil
              && skipped["DATABASE_URL"] != nil && byName["DATABASE_URL"] == nil, skipped.keys.sorted().joined(separator: ","))
    }

    func testSecrets(_ found: StudioConnectionDiscovery) {
        let byName = Dictionary(uniqueKeysWithValues: found.connections.map { ($0.variable, $0) })
        check("REQ-007 tests, other packages and node_modules are not read",
              byName["TEST_ONLY_URL"] == nil && byName["E2E_ONLY_URL"] == nil && byName["OTHER_URL"] == nil && byName["NODE_MODULE_URL"] == nil)
        check("REQ-007 secrets get test values shaped like the real ones",
              found.testValues["API_SECRET"] == "markview-test-api-secret" && found.testValues["STRIPE_SECRET_KEY"] == "sk_test_markview_stripe_secret_key"
              && found.testValues["SUPABASE_ANON_KEY"]?.hasPrefix("eyJ") == true
              && found.testValues["DATABASE_URL"] == nil, found.secrets.joined(separator: ","))
    }

    private func supportedAnonKey(_ value: String) -> Bool {
        let segments = value.split(separator: ".", omittingEmptySubsequences: false)
        return (segments.count == 3 && segments.allSatisfy { !$0.isEmpty })
            || (value.hasPrefix("sb_publishable_") && value.count > "sb_publishable_".count)
    }

    func anonKeys(_ found: StudioConnectionDiscovery) {
        // vivaa's @vivaa/auth isSupportedAnonKey: an auth middleware that rejects its key fails closed and sends every page to
        // the login page (BUG-073).
        let anon = found.testValues["SUPABASE_ANON_KEY"] ?? ""
        check("BUG-073 a JWT secret's test value is a signed JWT that shape checks accept", supportedAnonKey(anon)
              && StudioTestJWT.claims(of: anon)?["role"] == .string("anon") && StudioTestJWT.claims(of: anon)?["exp"] == .number(StudioTestJWT.expires)
              && anon.hasPrefix(StudioTestJWT.base64URL(Data(#"{"alg":"HS256","typ":"JWT"}"#.utf8))), anon)
        for missing in [nil, "", "replace_me"] as [String?] {
            let value = StudioConnections.testValue(for: "NEXT_PUBLIC_SUPABASE_ANON_KEY", real: missing)
            check("a missing or placeholder Supabase anon key produces a valid simulated key", supportedAnonKey(value)
                  && StudioTestJWT.claims(of: value)?["role"] == .string("anon"))
        }
    }

    func serviceKeys() {
        let modernKey = StudioConnections.testValue(for: "NEXT_PUBLIC_SUPABASE_ANON_KEY", real: "sb_publishable_example")
        let namedPublishable = StudioConnections.testValue(for: "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", real: nil)
        let missingService = StudioConnections.testValue(for: "SUPABASE_SERVICE_ROLE_KEY", real: nil)
        check("Supabase publishable and service keys have their expected test formats", supportedAnonKey(modernKey)
              && modernKey.hasPrefix("sb_publishable_") && namedPublishable.hasPrefix("sb_publishable_")
              && StudioTestJWT.claims(of: missingService)?["role"] == .string("service_role"))
    }

    func copiedRoleClaims() {
        let serviceRole = StudioConnections.testValue(for: "SUPABASE_SERVICE_ROLE_KEY", real: StudioTestJWT.make(
            ["role": .string("service_role"), "ref": .string("real-project-ref"), "iss": .string("supabase")]))
        let oddRole = StudioConnections.testValue(for: "SOME_TOKEN", real: StudioTestJWT.make(["role": .string("admin-of-everything")]))
        check("BUG-073 only a known role claim is copied from the real key", StudioTestJWT.claims(of: serviceRole)?["role"] == .string("service_role")
              && !"\(StudioTestJWT.claims(of: serviceRole) ?? [:])".contains("real-project-ref")
              && StudioTestJWT.claims(of: serviceRole)?["iss"] == .string("markview-test")
              && StudioTestJWT.claims(of: oddRole)?["role"] == .string("anon") && supportedAnonKey(serviceRole), serviceRole)
        check("BUG-073 the test value is the same on every start", StudioConnections.testValue(for: "SUPABASE_ANON_KEY", real: "eyJa.eyJb.c")
              == StudioConnections.testValue(for: "SUPABASE_ANON_KEY", real: "eyJa.eyJb.c"))
    }

    func secretsAndOverrides(_ found: StudioConnectionDiscovery) {
        check("REQ-007 no real secret value is kept, only its hash",
              found.secretHashes[StudioConnections.hash("real-secret-value-123")] == "API_SECRET"
              && !"\(found.connections)\(found.testValues)\(found.notRedirected)".contains("real-secret-value-123")
              && !"\(found.connections)".contains("user:pw"))
        check("REQ-007 a known secret is redacted from a request", StudioConnections.redact("Bearer real-secret-value-123, x=1", hashes: found.secretHashes)
              == "Bearer [redacted:API_SECRET], x=1")
        check("REQ-007 code that loads env files over the environment is disclosed",
              found.disclosures.contains { $0.hasPrefix("packages/bff/src/services.ts:2") }, found.disclosures.joined(separator: " "))
        let overrides = StudioConnections.launchOverrides(found, ports: ["CORE_URL": 5001, "NEXT_PUBLIC_SUPABASE_URL": 5002], keptReal: ["STRIPE_SECRET_KEY"])
        check("REQ-007 the server is started with simulated addresses and test secrets",
              overrides["CORE_URL"] == "http://127.0.0.1:5001" && overrides["NEXT_PUBLIC_SUPABASE_URL"] == "http://127.0.0.1:5002/rest"
              && overrides["API_SECRET"] == "markview-test-api-secret" && overrides["STRIPE_SECRET_KEY"] == nil && overrides["API_URL"] == nil,
              overrides.keys.sorted().joined(separator: ","))
    }

    func savedChoicesAndEnvFiles() {
        let saved = [StudioServerConnection(variable: "CORE_URL", origin: "http://core:3045", basePath: "", mode: .real, foundIn: "x")]
        let again = StudioConnections.discover(root: base, appFolder: app, appOrigin: "http://localhost:3000", saved: saved)
        check("REQ-007 a connection the person switched to Real stays real", again.connections.first { $0.variable == "CORE_URL" }?.mode == .real
              && StudioConnections.launchOverrides(again, ports: ["CORE_URL": 5001], keptReal: [])["CORE_URL"] == nil)
        let parsed = StudioConnections.parseEnvFile("export A=1\nB = \"two # three\"\nC=four # comment\n#D=5\nlower=6\nE='x'y\n")
        check("REQ-007 dotenv lines are parsed", parsed.map { "\($0.name)=\($0.value)" } == ["A=1", "B=two # three", "C=four", "E=x"],
              parsed.map { "\($0.name)=\($0.value)" }.joined(separator: " "))
    }

    func writeReadme() {
        // BUG-119: this application's instrumentation hook rejects a missing deployment selector, even after Next prints Ready.
        write("apps/web/src/config.ts", "process.env.APP_ENVIRONMENT;\nprocess.env.USE_MOCKS;\nprocess.env.PATH;\n")
        write("README.md", """
            APP_ENVIRONMENT=prod
            ```js
            APP_ENVIRONMENT=prod
            ```
            ```sh
            # Local setup; these assignments are data, never executed.
            APP_ENVIRONMENT=dev
            USE_MOCKS=true
            API_URL=https://real.example.test
            API_SECRET=do-not-copy-this-example
            PATH=/untrusted
            OTHER_ENV=dev
            ```
            """)
    }

    func developmentValues() {
        let local = StudioConnections.discover(root: base, appFolder: app, appOrigin: "http://localhost:3000")
        let localOverrides = StudioConnections.launchOverrides(local, ports: [:], keptReal: [])
        check("BUG-119 referenced local selectors and mock switches are read from workspace README setup blocks",
              local.developmentValues == ["APP_ENVIRONMENT": "dev", "USE_MOCKS": "true"]
              && localOverrides["APP_ENVIRONMENT"] == "dev" && localOverrides["USE_MOCKS"] == "true"
              && local.disclosures.contains { $0.contains("APP_ENVIRONMENT=dev from README.md") })
        check("BUG-119 README examples never copy secrets, addresses, executable paths or unreferenced settings",
              localOverrides["PATH"] == nil && localOverrides["API_URL"] == nil && localOverrides["OTHER_ENV"] == nil
              && localOverrides["API_SECRET"] != "do-not-copy-this-example"
              && !local.connections.contains { $0.origin.contains("real.example.test") })
        write("apps/web/.env.example", "APP_ENVIRONMENT=test\nUSE_MOCKS=true\n")
        let template = StudioConnections.discover(root: base, appFolder: app, appOrigin: nil)
        check("BUG-119 app-local env templates take precedence over README defaults",
              template.developmentValues["APP_ENVIRONMENT"] == "test")
        write("apps/web/.env.development.local", "APP_ENVIRONMENT=prod\nUSE_MOCKS=false\n")
        let production = StudioConnections.discover(root: base, appFolder: app, appOrigin: nil)
        check("BUG-119 an existing non-development setting is never replaced with an example or copied to launch overrides",
              production.developmentValues.isEmpty)
    }
}

@MainActor
private final class DevServerChecks: StudioAssertionChecking {
    let fm = FileManager.default
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mv-studio-model-" + UUID().uuidString, isDirectory: true)
    let base = ["PATH": "/usr/bin", "HOME": NSHomeDirectory(), "SHELL": "/bin/sh", "OPENAI_API_KEY": "sk-test-not-real",
                "AWS_SECRET_ACCESS_KEY": "not-real", "GITHUB_TOKEN": "not-real", "CLAUDECODE": "1", "LANG": "en_US.UTF-8"]

    init() throws {
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: tmp)
    }

    func stoppedServer() async {
        // A server the session started runs in a process group of its own; stopping it ends what it started too.
        let server = StudioDevServer(command: "sleep 300 & echo child=$!; wait", folder: tmp)
        do { try server.start(environment: ["PATH": "/usr/bin:/bin"]) } catch { check("AC-18 the server starts", false, "\(error)") }
        var child: pid_t = 0
        for _ in 0..<50 where child == 0 {
            if let range = server.output.range(of: #"child=(\d+)"#, options: .regularExpression) {
                child = pid_t(server.output[range].dropFirst(6)) ?? 0
            } else {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        check("AC-18 the server runs in its own process group", server.processID > 0 && getpgid(server.processID) == server.processID,
              "pid \(server.processID) group \(getpgid(server.processID))")
        check("AC-18 a process the server started is in the same group", child > 0 && getpgid(child) == server.processID, "child \(child)")
        check("the server does not share MarkView's process group", getpgid(server.processID) != getpgrp())
        await server.stop(grace: 2)
        try? await Task.sleep(nanoseconds: 300_000_000)
        check("AC-18 stopping the session's server ends the server", server.exitStatus != nil && kill(server.processID, 0) != 0)
        check("AC-18 stopping the session's server ends what it started", child > 0 && kill(child, 0) != 0)
    }

    func exitingServer() async {
        // A server that exits on its own reports its status and leaves nothing behind.
        let events = OSAllocatedUnfairLock(initialState: (output: "", exits: [Int32](), servers: [ObjectIdentifier]()))
        let failing = StudioDevServer(command: "echo broken >&2; exit 3", folder: tmp, onOutput: { text in
            events.withLock { $0.output += text }
        }, onExit: { server, status in
            events.withLock { $0.exits.append(status); $0.servers.append(ObjectIdentifier(server)) }
        })
        try? failing.start(environment: ["PATH": "/usr/bin:/bin"])
        let ended = await failing.waitForExit(timeout: 5)
        for _ in 0..<50 {
            if events.withLock({ !$0.exits.isEmpty && $0.output.contains("broken") }) { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let callbacks = events.withLock { $0 }
        check("server callbacks deliver output and the exiting server exactly once",
              callbacks.output.contains("broken") && callbacks.exits == [3] && callbacks.servers == [ObjectIdentifier(failing)])
        check("a server that fails reports its exit status and output", ended && failing.exitStatus == 3 && failing.output.contains("broken"),
              "\(failing.exitStatus ?? -1) \(failing.output)")
    }

    func launchEnvironment() async {
        // The launch environment carries no production secrets and keeps browsers closed (§11, AC-17).
        let launch = await StudioLaunchEnvironment.make(base: base)
        check("AC-17 secrets of MarkView's environment do not reach the project's processes",
              launch.environment["OPENAI_API_KEY"] == nil && launch.environment["AWS_SECRET_ACCESS_KEY"] == nil
              && launch.environment["GITHUB_TOKEN"] == nil && launch.environment["CLAUDECODE"] == nil,
              launch.environment.keys.sorted().joined(separator: ","))
        check("AC-17 the removed names are listed, never their values", launch.removed.contains("OPENAI_API_KEY") && !launch.removed.contains("sk-test-not-real"))
        check("the project's processes get a usable PATH and no browser", (launch.environment["PATH"] ?? "").contains("/usr/bin")
              && launch.environment["BROWSER"] == "none" && launch.environment["LANG"] == "en_US.UTF-8")
    }

    func simulatedEnvironment() async {
        // REQ-007: simulated addresses and test secrets are set over everything else, never the names that pick programs.
        let simulated = await StudioLaunchEnvironment.make(base: base.merging(["NO_PROXY": "corp.example", "NODE_OPTIONS": "--max-old-space-size=4096"]) { $1 },
                                                          overrides: ["CORE_URL": "http://127.0.0.1:5001", "API_SECRET": "markview-test-api-secret",
                                                                      "PATH": "/tmp/evil", "lower": "x", "TZ": "America/Chicago"],
                                                          nodePreload: "/Applications/MarkView.app/Contents/Resources/markview-ui-studio-node.cjs")
        check("REQ-007 the server gets the simulated addresses and test secrets", simulated.environment["CORE_URL"] == "http://127.0.0.1:5001"
              && simulated.environment["API_SECRET"] == "markview-test-api-secret" && simulated.environment["TZ"] == "America/Chicago"
              && simulated.overridden == ["API_SECRET", "CORE_URL", "TZ"], simulated.overridden.joined(separator: ","))
        check("REQ-007 overrides never change PATH or take invalid names", (simulated.environment["PATH"] ?? "") != "/tmp/evil"
              && simulated.environment["lower"] == nil)
        check("REQ-007 the gateway is reached without a proxy", simulated.environment["NO_PROXY"] == "corp.example,127.0.0.1,localhost"
              && simulated.environment["no_proxy"] == "127.0.0.1,localhost", simulated.environment["NO_PROXY"] ?? "nil")
        check("DEC-006 the clock preload is added to NODE_OPTIONS", simulated.environment["NODE_OPTIONS"]
              == #"--max-old-space-size=4096 --require "/Applications/MarkView.app/Contents/Resources/markview-ui-studio-node.cjs""#,
              simulated.environment["NODE_OPTIONS"] ?? "nil")
    }

    func connectionPolicy() {
        // Connection policy: allowed patterns become anchored filters; dev-server files pass, application data does not.
        check("AC-16 an allowed address becomes an anchored filter", StudioConnectionPolicy.filter(forAllowed: "https://fonts.googleapis.com/*") == #"^https://fonts\.googleapis\.com/"#,
              StudioConnectionPolicy.filter(forAllowed: "https://fonts.googleapis.com/*") ?? "nil")
        check("AC-16 something that is not an address is not allowed", StudioConnectionPolicy.filter(forAllowed: "javascript:alert(1)") == nil
              && StudioConnectionPolicy.filter(forAllowed: "https://evil.com\\@x/") == nil)
        let folder = tmp.appendingPathComponent("app")
        try? fm.createDirectory(at: folder.appendingPathComponent("public/locales"), withIntermediateDirectories: true)
        try? Data("{}".utf8).write(to: folder.appendingPathComponent("public/locales/en.json"))
        func resource(_ path: String) -> Bool { StudioConnectionPolicy.isDevelopmentResource(URL(string: "http://localhost:5173" + path)!, appFolder: folder) }
        check("the development server's own files pass", resource("/src/main.tsx") && resource("/@vite/client") && resource("/assets/logo.svg"))
        check("a JSON file the app folder serves passes", resource("/locales/en.json"))
        check("BUG-079 the dev server's lazy compilation and own routes pass, never simulated",
              resource("/lazy-compilation-using-") && resource("/lazy-compilation-using-abc") && resource("/webpack-dev-server/invalidate")
                && resource("/__parcel_hmr") && resource("/rsbuild-hmr"))
        check("AC-16 application data is never passed through", !resource("/api/projects") && !resource("/api/projects.json") && !resource("/../secret.json"))
    }
}
