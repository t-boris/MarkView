import Foundation
import MarkViewCore
import XCTest
@testable import MarkView


private let sshFixtureConfig = """
Host prod
    HostName 203.0.113.10
    User deploy
    Port 2222
    IdentityFile ~/.ssh/prod_ed25519
Host staging stage
  HostName staging.example.net
  User ubuntu
Host *
  ServerAliveInterval 30
Host unrelated
  HostName 198.51.100.7
"""

private let sshMentionDocs = """
Deploy with `ssh deploy@203.0.113.10 'cd /srv/app && git pull'`.
Then `scp build.tar.gz deploy@staging.example.net:/srv/` and rsync -av out/ deploy@staging.example.net:/srv/app.
Clone with git@github.com:me/app.git (ssh git@github.com).
Use ssh user@host as a template, and ssh keys are in 1Password. Connect via ssh into the box.
"""

private let composeFixture = """
version: "3"
services:
  web:
    image: nginx
  db:
    image: postgres:16
    volumes:
      - data:/var/lib/postgresql/data
volumes:
  data:
"""

extension EditorHostTests {
    func testDeploymentLogPlansOffline() {
        checkLogSuggestions()
        checkLogSuggestionsElsewhere()
        checkEvidencePlan()
    }

    func testDeploymentDiscoveryOnTemporaryFixtures() throws {
        checkSSHConfigAndMentions()

        // a project
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("discovery-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try writeDeployingProject(ScratchFolder(root: root))
        checkDiscoveredProject(root: root)

        try checkDiscoveredManagedServices()
        checkDiscoveredLocalRuns()
        checkProviderHints()
    }
}

private extension EditorHostTests {
    func checkLogSuggestions() {
        var server = DeploymentEnvironment(id: "p", name: "Prod", kind: .ssh, host: "web-1.example.com")
        server.checks = [DeploymentCheck(id: "n", title: "nginx", kind: .systemd, target: "nginx"), DeploymentCheck(id: "d", title: "db", kind: .docker, target: "db")]
        let before = DeploymentLogs.suggestions(for: server, snapshot: nil)
        expectTrue(before.map(\.title) == ["System journal", "Errors only", "Service nginx", "Container db"], "before the first look: the journal, errors, and what the checks name: \(before.map(\.title))")
        expectTrue(before.allSatisfy { CommandPolicy.classify($0.command).isReadOnly }, "every suggested command is read-only: \(before.filter { !CommandPolicy.classify($0.command).isReadOnly }.map(\.command))")

        var snap = SystemSnapshot()
        snap.os = "Linux"
        snap.containers = [.init(name: "web", status: "Up", image: "nginx"), .init(name: "db", status: "Up", image: "postgres")]
        snap.failedUnits = ["backup.service"]
        let after = DeploymentLogs.suggestions(for: server, snapshot: snap)
        expectTrue(after.map(\.title).contains("Container web") && after.map(\.title).contains("Service backup.service") && after.filter { $0.title == "Container db" }.count == 1, "after a look: containers and failed services are added once: \(after.map(\.title))")

        server.logSources = [LogSource(id: "mine", title: "App", command: "journalctl -u nginx -n 200 --no-pager")]
        let merged = DeploymentLogs.all(for: server, snapshot: snap)
        expectTrue(merged.first?.id == "mine" && merged.filter { $0.command == "journalctl -u nginx -n 200 --no-pager" }.count == 1, "own sources come first and are not repeated")
    }

    func checkLogSuggestionsElsewhere() {
        let mac = DeploymentEnvironment(id: "m", name: "Mac", kind: .local)
        let macLogs = DeploymentLogs.suggestions(for: mac, snapshot: nil)
        expectTrue(macLogs.first?.command.hasPrefix("log show") == true && !macLogs.contains { $0.command.contains("journalctl") }, "this Mac gets the unified log, not the journal")
        expectTrue(DeploymentLogs.suggestions(for: DeploymentEnvironment(id: "c", name: "C", kind: .cloud, provider: "fly"), snapshot: nil).isEmpty, "a cloud service has none (its commands show logs)")
        var hostile = DeploymentEnvironment(id: "h", name: "H", kind: .ssh, host: "h.example.com")
        hostile.checks = [DeploymentCheck(id: "x", title: "x", kind: .systemd, target: "a; reboot"), DeploymentCheck(id: "y", title: "y", kind: .docker, target: "$(id)")]
        expectTrue(!DeploymentLogs.suggestions(for: hostile, snapshot: nil).contains { $0.command.contains("reboot") || $0.command.contains("$(") }, "a hostile name never reaches a command")
    }

    /// What is read before answering a question.
    func checkEvidencePlan() {
        var box = DeploymentEnvironment(id: "b", name: "Box", kind: .ssh, host: "b.example.com")
        box.logSources = [LogSource(id: "mine", title: "App", command: "tail -n 200 /var/log/app.log")]
        var seen = SystemSnapshot(); seen.os = "Linux"
        seen.containers = [.init(name: "web", status: "Up 3 days", image: "nginx"), .init(name: "pg", status: "Up 3 days", image: "postgres:16"), .init(name: "worker", status: "Restarting (1) 5 seconds ago", image: "app"), .init(name: "cache", status: "Up 2 days", image: "redis:7")]
        seen.failedUnits = ["backup.service"]
        let plan = DeploymentLogs.evidencePlan(question: "Is it healthy?", env: box, snapshot: seen).map(\.title)
        expectTrue(plan.first == "Errors only" && plan.contains("Service backup.service") && plan.contains("Container worker"), "errors, failed services and containers that are not up come first: \(plan)")
        expectTrue(plan.count <= 6 && Set(plan).count == plan.count, "no more than six, none twice")
        let dbPlan = DeploymentLogs.evidencePlan(question: "Is the database fine?", env: box, snapshot: seen).map(\.title)
        expectTrue(dbPlan.contains("Container pg") && !dbPlan.contains("Container cache") || dbPlan.count == 6, "a question about the database reads the database container: \(dbPlan)")
        expectTrue(DeploymentLogs.evidencePlan(question: "?", env: box, snapshot: seen).contains { $0.title == "App" }, "the person's own log is read too")
        expectTrue(DeploymentLogs.evidencePlan(question: "?", env: DeploymentEnvironment(id: "q", name: "Q", kind: .ssh, host: "q.example.com"), snapshot: nil).count >= 2, "before a first look it still reads the journal")
        expectTrue(DeploymentLogs.evidencePlan(question: "?", env: DeploymentEnvironment(id: "c", name: "C", kind: .cloud, provider: "fly"), snapshot: nil).isEmpty, "a cloud service has nothing to read this way")
        expectTrue(DeploymentLogs.evidencePlan(question: "x", env: box, snapshot: seen).allSatisfy { CommandPolicy.classify($0.command).isReadOnly }, "everything read is read-only")
    }

    func checkSSHConfigAndMentions() {
        let config = sshFixtureConfig
        let hosts = DeploymentDiscovery.parseSSHConfig(config)
        expectTrue(hosts.map(\.alias) == ["prod", "staging", "stage", "unrelated"], "ssh config hosts, wildcards left out: \(hosts.map(\.alias))")
        expectTrue(hosts[0].hostName == "203.0.113.10" && hosts[0].user == "deploy" && hosts[0].port == 2222 && hosts[0].identityFile == "~/.ssh/prod_ed25519", "ssh config fields")
        expectTrue(hosts[1].hostName == "staging.example.net" && hosts[2].user == "ubuntu", "one block, several aliases")

        // ssh mentions in docs
        let docs = sshMentionDocs
        let targets = DeploymentDiscovery.sshTargets(in: docs)
        expectTrue(targets.map(\.host).contains("203.0.113.10") && targets.map(\.host).contains("staging.example.net"), "real hosts are found: \(targets.map(\.host))")
        let prose = DeploymentDiscovery.sshTargets(in: "Then ssh git@github to test. Run `ssh apt-get install x`. After 109 steps ssh 109 is a number. Real: ssh deploy@10.0.0.5 and ssh root@db-1")
        expectTrue(prose.map(\.host) == ["10.0.0.5", "db-1"], "prose words and bare numbers are not machines: \(prose.map(\.host))")
        expectTrue(!targets.map(\.host).contains("github.com") && !targets.map(\.host).contains("host") && !targets.map(\.host).contains("keys") && !targets.map(\.host).contains("into"), "code hosts, placeholders and prose are not: \(targets.map(\.host))")
        expectTrue(targets.first { $0.host == "203.0.113.10" }?.user == "deploy", "the user is read")

        // compose
        let composeText = composeFixture
        expectTrue(DeploymentDiscovery.composeServices(composeText) == ["web", "db"], "compose services: \(DeploymentDiscovery.composeServices(composeText))")
    }

    func writeDeployingProject(_ folder: ScratchFolder) throws {
        let docs = sshMentionDocs
        let composeText = composeFixture
        try writeDeployWorkflows(folder)
        try folder.write("docker-compose.yml", composeText)
        try folder.write("README.md", docs)
        try folder.write("node_modules/x/README.md", "ssh deploy@evil.example.org")
        try folder.write("src/main.swift", "print(1)")
    }

    func writeDeployWorkflows(_ folder: ScratchFolder) throws {
        try folder.write(".github/workflows/deploy.yml", """
        name: Deploy
        on: push
        jobs:
          prod:
            runs-on: ubuntu-latest
            environment: production
            steps:
              - uses: appleboy/ssh-action@v1
                with:
                  host: ${{ secrets.PROD_HOST }}
                  username: deploy
          stage:
            environment: staging
            steps:
              - run: rsync -av . ${{ secrets.STAGING_HOST }}:/srv
        """)
        try folder.write("fly.toml", "app = \"my-api\"\n[http_service]\n")
        try folder.write("vercel.json", "{}")
        try folder.write("firebase.json", #"{"hosting":{"public":"web/dist"},"functions":[{"source":"functions"}],"firestore":{"rules":"firestore.rules"}}"#)
        try folder.write(".firebaserc", #"{"projects":{"default":"demo-dev","prod":"demo-prod"}}"#)
        try folder.write(".github/workflows/firebase-deploy.yml", """
        name: Deploy to Firebase
        on: { push: { branches: [main] } }
        jobs:
          deploy:
            steps:
              - run: npx -y firebase-tools deploy --non-interactive
                env:
                  FIREBASE_TOKEN: ${{ secrets.FIREBASE_TOKEN }}
                  STRIPE_SECRET_KEY: ${{ secrets.STRIPE_SECRET_KEY }}
        """)
    }

    func checkDiscoveredProject(root: URL) {
        let config = sshFixtureConfig
        let found = DeploymentDiscovery.scan(root: root, sshConfig: config)
        let byId = Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0) })
        checkDiscoveredProviders(found, byId: byId)
        checkDiscoveredFirebase(found, byId: byId)
        checkDiscoveredDocsServer(found)
        checkSuggestionToEnvironment(byId: byId)
    }

    func checkDiscoveredProviders(_ found: [DeploymentSuggestion], byId: [String: DeploymentSuggestion]) {
        expectTrue(byId["production"]?.kind == .ssh && byId["production"]?.missing.joined().contains("PROD_HOST") == true, "workflow: production, host is a secret: \(found.map(\.id))")
        expectTrue(byId["staging"]?.kind == .ssh, "workflow: staging")
        expectTrue(byId["fly"]?.provider == "fly" && byId["fly"]?.cloudCommands.first?.command == "fly status -a my-api", "fly.toml: app and commands")
        expectTrue(byId["fly"]?.cloudCommands.allSatisfy { CommandPolicy.classify($0.command).isReadOnly } == true, "every suggested fly command is read-only")
        expectTrue(byId["vercel"]?.provider == "vercel" && byId["vercel"]?.cloudCommands.allSatisfy { CommandPolicy.classify($0.command).isReadOnly } == true, "vercel.json: read-only commands")
    }

    func checkDiscoveredFirebase(_ found: [DeploymentSuggestion], byId: [String: DeploymentSuggestion]) {
        let dev = byId["firebase-demo-dev"], prod = byId["firebase-demo-prod"]
        expectTrue(dev?.provider == "firebase" && prod?.provider == "firebase", "firebase.json + .firebaserc: one place per project: \(found.map(\.id))")
        expectTrue(dev?.cloudCommands.contains { $0.command == "firebase functions:list --project demo-dev" } == true && dev?.checks.first?.target == "https://demo-dev.web.app", "firebase: commands and hosting check name the project")
        expectTrue([dev, prod].compactMap { $0 }.allSatisfy { $0.cloudCommands.allSatisfy { $0.command.contains("--project demo-") && !$0.command.contains("projects:list") } }, "firebase: every command is scoped to its project, none lists the whole account")
        expectTrue(dev?.logSources.first?.command == "firebase functions:log --project demo-dev --lines 100", "firebase: functions log")
        expectTrue(dev?.evidence.contains { $0.contains("firebase-deploy.yml") } == true && byId["firebase"] == nil, "firebase: the workflow's evidence joins the projects, no bare duplicate")
        expectTrue(([dev, prod].compactMap { $0 }.flatMap { $0.cloudCommands.map(\.command) + $0.logSources.map(\.command) }).allSatisfy { CommandPolicy.classify($0).isReadOnly }, "every suggested firebase command is read-only")
        expectTrue(!CommandPolicy.classify("firebase deploy --project demo-dev").isReadOnly && !CommandPolicy.classify("firebase functions:log --follow").isReadOnly && !CommandPolicy.classify("firebase use prod").isReadOnly, "firebase deploy, following logs and use are not")
        expectTrue(ProviderHints.advice(command: "firebase projects:list", stderr: "Error: Failed to authenticate, have you run firebase login?", status: 1)?.contains("firebase login") == true, "a signed-out firebase says how to sign in")
        expectTrue(!found.contains { $0.id.contains("stripe") }, "a secret that merely contains the letters IP (STRIPE_SECRET_KEY) is not a host")
    }

    func checkDiscoveredDocsServer(_ found: [DeploymentSuggestion]) {
        let server = found.first { $0.host == "203.0.113.10" }
        expectTrue(server?.user == "deploy" && server?.port == 2222 && server?.identityFile == "~/.ssh/prod_ed25519", "the docs' host picks up its ssh config entry")
        for f in found { print("   found", f.id, f.kind, f.host, f.confidence, f.checks.map(\.id)) }
        expectTrue(server?.checks.contains { $0.kind == .docker && $0.target == "web" } == true || found.contains { $0.id == "docker-host" && $0.checks.contains { $0.target == "web" } }, "compose services become container checks (on the only server, or on their own entry)")
        expectTrue(found.first { $0.host == "staging.example.net" } != nil, "a second host from the docs")
        expectTrue(!found.contains { $0.host.contains("evil") }, "node_modules is not read")
        expectTrue(!found.contains { $0.host == "198.51.100.7" }, "an unrelated ssh config host is left out")
        expectTrue(found.sorted { $0.confidence > $1.confidence } == found, "sorted by confidence")
    }

    func checkSuggestionToEnvironment(byId: [String: DeploymentSuggestion]) {
        let env = byId["fly"]!.makeEnvironment(existing: ["fly-io-my-api"])
        expectTrue(env.id == "fly-io-my-api-2" && env.kind == .cloud && env.problems.isEmpty, "a suggestion becomes an environment with a free id")
        expectTrue(DeploymentEnvironment(id: "a", name: "a", kind: .ssh, host: "-oProxyCommand=evil").problems.contains { $0.contains("characters") }, "an option-like host is refused")
        expectTrue(DeploymentEnvironment(id: "a", name: "a", kind: .ssh, host: "web-1.example.com", user: "deploy").problems.isEmpty, "a normal ssh environment is fine")
        expectTrue(DeploymentEnvironment(id: "a", name: "a", kind: .ssh, host: "::1").problems.isEmpty && DeploymentEnvironment.isSafeToken("fe80::1%en0"), "ipv6 fits")
    }

    /// A project that keeps its database in a managed service (as docs write it down) and its servers at a hosting vendor.
    func checkDiscoveredManagedServices() throws {
        let root2 = FileManager.default.temporaryDirectory.appendingPathComponent("discovery2-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root2) }
        try writeManagedServiceProject(ScratchFolder(root: root2))
        let managed = DeploymentDiscovery.scan(root: root2)
        let neon = managed.first { $0.id == "neon" }
        expectTrue(neon?.kind == .cloud && neon?.provider == "neon", "a Neon database is found: \(managed.map(\.id))")
        expectTrue(neon?.checks.map(\.target).sorted() == ["ep-billowing-paper-as15eck5-pooler.c-4.eu-central-1.aws.neon.tech:5432", "ep-bitter-bird-as7ypdhk-pooler.c-4.eu-central-1.aws.neon.tech:5432"], "its two endpoints become reachability checks: \(neon?.checks.map(\.target) ?? [])")
        expectTrue(neon?.checks.contains { $0.title.contains("(production)") } == true && neon?.checks.contains { $0.title.contains("(dev)") } == true, "labelled production and dev from the docs' lines")
        expectTrue(neon?.cloudCommands.contains { $0.command == "neonctl branches list --project-id flat-dawn-39185109" } == true, "the project id gives neonctl commands: \(neon?.cloudCommands.map(\.command) ?? [])")
        expectTrue(neon?.cloudCommands.allSatisfy { CommandPolicy.classify($0.command).isReadOnly } == true, "every Neon command is read-only")
        expectTrue(neon?.missing.joined().contains("never shows or saves it") == true, "it says the connection URL is never shown or saved")
        expectTrue(!managed.flatMap { $0.evidence + $0.missing + $0.checks.map(\.target) }.joined().contains("SuperSecret") && !managed.contains { $0.evidence.joined().contains("ep-secret-host") }, ".env is never read")
        let servers = managed.filter { $0.kind == .ssh }
        expectTrue(servers.map(\.name).contains("Dev (Contabo)") && servers.map(\.name).contains("Production (Contabo)") && servers.allSatisfy { $0.host.isEmpty && !$0.missing.isEmpty }, "the hosting vendor and environments from the docs become servers still missing a host: \(servers.map(\.name))")
        try checkDiscoveryFromDependencyAlone()
    }

    func writeManagedServiceProject(_ folder: ScratchFolder) throws {
        try folder.write("docs/deployment/environments.md", """
        # Environments

        | | local | dev | production |
        |---|---|---|---|
        | Business DB | local postgres | **Neon** branch `dev` | **Neon** branch `production` |

        > Neon provisioned: project `flat-dawn-39185109`, region aws-eu-central-1. Host (pooled): `ep-billowing-paper-as15eck5-pooler.c-4.eu-central-1.aws.neon.tech`.
        | production | `production` | `br-frosty-queen-aswnplte` | `ep-billowing-paper-as15eck5-pooler.c-4.eu-central-1.aws.neon.tech` |
        | dev | `dev` | `br-mute-sun-asvtz0qs` | `ep-bitter-bird-as7ypdhk-pooler.c-4.eu-central-1.aws.neon.tech` |
        Variant A: dev and production each run on a single Contabo box with docker-compose.app.yml.
        The full connection string goes only in infrastructure/.env, never commit it.
        """)
        try folder.write("package.json", "{\"dependencies\": {\"@neondatabase/serverless\": \"^0.9\", \"next\": \"15\"}}")
        try folder.write(".env", "DATABASE_URL=postgres://neondb_owner:SuperSecretPassw0rd@ep-secret-host-123456.us-east-2.aws.neon.tech/db")
    }

    func checkDiscoveryFromDependencyAlone() throws {
        let packageRoot = FileManager.default.temporaryDirectory.appendingPathComponent("discovery3-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: packageRoot) }
        try FileManager.default.createDirectory(at: packageRoot, withIntermediateDirectories: true)
        try "{\"dependencies\":{\"@supabase/supabase-js\":\"2\"}}".write(to: packageRoot.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        let onlyPackage = DeploymentDiscovery.scan(root: packageRoot)
        expectTrue(onlyPackage.first?.provider == "supabase" && onlyPackage.first?.name.contains("library found") == true && onlyPackage.first?.checks.isEmpty == true && onlyPackage.first?.cloudCommands.first?.command == "supabase projects list", "a dependency alone suggests the service, without inventing a host")
    }

    /// A project that runs locally: console script + port named in the README.
    func checkDiscoveredLocalRuns() {
        let localRoot = FileManager.default.temporaryDirectory.appendingPathComponent("discovery-local-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: localRoot) }
        try? FileManager.default.createDirectory(at: localRoot.appendingPathComponent(".venv/bin"), withIntermediateDirectories: true)
        try? "[project]\nname = \"app\"\n[project.scripts]\ntitanium-platform = \"app.cli:main\"\ntitanium-research-mcp = \"app.mcp:main\"\n[tool.pytest]\n".write(to: localRoot.appendingPathComponent("pyproject.toml"), atomically: true, encoding: .utf8)
        try? "Run `.venv/bin/titanium-platform`, then open http://127.0.0.1:8765/#/research. Postgres on localhost:5432.\n".write(to: localRoot.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let local = DeploymentDiscovery.scan(root: localRoot).first { $0.id == "this-mac" }
        expectTrue(local?.kind == .local && local?.checks.contains { $0.kind == .http && $0.target == "http://127.0.0.1:8765/" } == true, "a localhost port in the README becomes a local http check: \(String(describing: local?.checks.map(\.target)))")
        expectTrue(local?.checks.allSatisfy { !$0.target.contains("5432") } == true, "a database port is not the app")
        expectTrue(local?.missing.first?.contains("`.venv/bin/titanium-platform`") == true && local?.missing.first?.contains("mcp") == false, "start command from console scripts, the MCP server left out: \(String(describing: local?.missing))")
        checkDiscoveredNodeRuns()
    }

    func checkDiscoveredNodeRuns() {
        let nodeRoot = FileManager.default.temporaryDirectory.appendingPathComponent("discovery-node-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: nodeRoot, withIntermediateDirectories: true)
        try? "{\"scripts\":{\"dev\":\"vite --port 4321\",\"build\":\"vite build\"}}".write(to: nodeRoot.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        let node = DeploymentDiscovery.scan(root: nodeRoot).first { $0.id == "this-mac" }
        expectTrue(node?.missing.first?.contains("npm run dev") == true && node?.checks.first?.target == "http://127.0.0.1:4321/", "package.json dev script and its --port")
        let plain = FileManager.default.temporaryDirectory.appendingPathComponent("discovery-plain-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        expectTrue(DeploymentDiscovery.scan(root: plain).first { $0.id == "this-mac" } == nil, "nothing to run, nothing suggested")
    }

    /// Hints for a missing CLI.
    func checkProviderHints() {
        expectTrue(ProviderHints.tool(of: "sudo -n neonctl projects list") == "neonctl", "the tool of a command")
        expectTrue(ProviderHints.advice(command: "neonctl projects list", stderr: "sh: neonctl: command not found", status: 127)?.contains("brew install neonctl") == true, "a missing CLI says how to install it")
        expectTrue(ProviderHints.advice(command: "vercel ls", stderr: "Error: No existing credentials found. Please log in", status: 1)?.contains("vercel login") == true, "a signed-out CLI says how to sign in")
        expectTrue(ProviderHints.hints["neonctl"]?.installCommand == "brew install neonctl" && ProviderHints.hints["vercel"]?.installCommand == "npm i -g vercel", "the install command is the one the hint names")
        expectTrue(ProviderHints.hints.values.allSatisfy { $0.tool == "docker" || !CommandPolicy.classify($0.installCommand).isReadOnly }, "an install always asks first")
        expectTrue(ProviderHints.problem(command: "fly status", stderr: "sh: fly: command not found", status: 127)?.problem == .missing && ProviderHints.problem(command: "vercel ls", stderr: "Please log in", status: 1)?.problem == .signedOut, "missing or signed out")
        expectTrue(ProviderHints.advice(command: "uptime", stderr: "command not found", status: 127) == nil && ProviderHints.advice(command: "fly status", stderr: "app not found", status: 1) == nil, "other failures get no advice")
    }
}
