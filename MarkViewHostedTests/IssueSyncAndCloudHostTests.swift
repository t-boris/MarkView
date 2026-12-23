import Foundation
import MarkViewCore
import XCTest
@testable import MarkView


extension EditorHostTests {
    func testIssueReferenceAndOutcomeParsingOffline() {
        checkExplicitIssueReferences()
        checkProseInIssueFields()
        checkIssueNumbersWithSuffixes()
        let plan = checkedIssueSyncPlan()
        checkIssueSyncEligibility()
        checkGitHubAnswers()
        checkIssueSyncReport(of: plan)
        checkIssueSyncRoles()
    }

    func testCloudServiceParsingOffline() {
        let now = CloudServices.date("2026-10-12T12:00:00Z")!

        checkCloudQueries()
        checkFirebaseFunctions(now: now)
        checkFirebaseChannels(now: now)
        checkFlyApp(now: now)
        let machines = checkedFlyMachines(now: now)
        let deployments = checkedVercelDeployments(now: now)
        checkCloudTotalsAndProbe(machines: machines, deployments: deployments)
        checkUnreadableCloudOutput(now: now)
    }
}

private let syncOrigin = "t-boris/MarkView"
private let firebaseFunctionsQuery = CloudQuery(id: "functions", group: "Functions", command: "")

private func syncTarget(_ number: Int, _ repo: String? = nil) -> IssueSyncTarget { IssueSyncTarget(repo: repo ?? syncOrigin, number: number) }

private func syncFeature(_ id: String, _ status: String, fields: [String] = [], texts: [String] = []) -> IssueSyncItem {
    IssueSyncItem(kind: .feature, id: id, title: id, status: status, fieldValues: fields, texts: texts)
}

private func syncBug(_ id: String, _ status: String, fields: [String] = [], texts: [String] = []) -> IssueSyncItem {
    IssueSyncItem(kind: .bug, id: id, title: id, status: status, fieldValues: fields, texts: texts)
}

private func syncTargets(_ item: IssueSyncItem) -> [IssueSyncTarget] { IssueSyncLinks.references(of: item, origin: syncOrigin).map(\.target) }

private func fieldTargets(_ value: String) -> [IssueSyncTarget] { syncTargets(syncFeature("f", "", fields: [value])) }

private extension EditorHostTests {
    /// Explicit references (REQ-002, DEC-001, DEC-006)
    func checkExplicitIssueReferences() {
        let origin = syncOrigin
        expectTrue("field #n resolves to origin", syncTargets(syncFeature("f", "", fields: ["#36"])) == [syncTarget(36)])
        expectTrue("field bare number resolves to origin", syncTargets(syncFeature("f", "", fields: ["12"])) == [syncTarget(12)])
        expectTrue("field owner/repo#n", syncTargets(syncFeature("f", "", fields: ["t-boris/MarkView#7"])) == [syncTarget(7)])
        expectTrue("field full issue URL", syncTargets(syncFeature("f", "", fields: ["https://github.com/t-boris/MarkView/issues/9"])) == [syncTarget(9)])
        expectTrue("field several values in one string", syncTargets(syncFeature("f", "", fields: ["#1, #2"])) == [syncTarget(1), syncTarget(2)])
        expectTrue("repository compared without case", syncTarget(5, "T-Boris/markview") == syncTarget(5))
        expectTrue("text issue URL resolves", syncTargets(syncFeature("f", "", texts: ["See https://github.com/t-boris/MarkView/issues/40 here"])) == [syncTarget(40)])
        expectTrue("text URL with comment anchor", syncTargets(syncFeature("f", "", texts: ["https://github.com/t-boris/MarkView/issues/41#issuecomment-1"])) == [syncTarget(41)])
        expectTrue("text 'issue #n' is not a link", syncTargets(syncFeature("f", "", texts: ["Fixes issue #12 and #13"])).isEmpty)
        expectTrue("text PR URL is not an issue reference", syncTargets(syncFeature("f", "", texts: ["https://github.com/t-boris/MarkView/pull/51"])).isEmpty)
        expectTrue("duplicates across fields and text kept once",
              syncTargets(syncFeature("f", "", fields: ["#3", "3"], texts: ["https://github.com/t-boris/MarkView/issues/3"])) == [syncTarget(3)])
        expectTrue("item linked to several issues keeps each",
              syncTargets(syncFeature("f", "", fields: ["#1", "#2"], texts: ["https://github.com/t-boris/MarkView/issues/4"])) == [syncTarget(1), syncTarget(2), syncTarget(4)])
        let pullField = IssueSyncLinks.fieldReferences(["https://github.com/t-boris/MarkView/pull/8"], origin: origin)
        expectTrue("field PR URL is a pull link", pullField.count == 1 && pullField[0].isPullLink && pullField[0].target == syncTarget(8))
    }

    /// Explicit fields hold references, not prose (BUG-033, REQ-002)
    /// Sync closes issues without a preview, so a number inside an anchor, a version or a sentence must
    /// never become a link. A field value is either a list of references or prose; in prose only full
    /// issue and pull request URLs count.
    func checkProseInIssueFields() {
        let origin = syncOrigin
        let home = "https://github.com/t-boris/MarkView"
        expectTrue("field URL with comment anchor links only its issue", fieldTargets("\(home)/issues/41#issuecomment-1234") == [syncTarget(41)])
        expectTrue("field URL with query links only its issue", fieldTargets("\(home)/issues/9?notification_referrer_id=77") == [syncTarget(9)])
        expectTrue("field URL with trailing slash", fieldTargets("\(home)/issues/9/") == [syncTarget(9)])
        expectTrue("field URL without scheme", fieldTargets("github.com/t-boris/MarkView/issues/9") == [syncTarget(9)])
        let anchoredPull = IssueSyncLinks.fieldReferences(["\(home)/pull/8#issuecomment-5"], origin: origin)
        expectTrue("field PR URL with anchor is one pull link", anchoredPull.count == 1 && anchoredPull[0].isPullLink && anchoredPull[0].target == syncTarget(8))
        expectTrue("field URL followed by letters is not a link", fieldTargets("\(home)/issues/41abc").isEmpty)
        expectTrue("field sentence with a bare number is not a link", fieldTargets("see issue 12 in v2.3").isEmpty)
        expectTrue("field version is not a link", fieldTargets("v2.3").isEmpty && fieldTargets("2.3").isEmpty && fieldTargets("1.0.4").isEmpty)
        expectTrue("field sentence with #n is not a link", fieldTargets("see #12 for details").isEmpty)
        expectTrue("field #n with a note is not a link", fieldTargets("#36 (main)").isEmpty)
        expectTrue("field words between references make it prose", fieldTargets("#1 and #2").isEmpty)
        expectTrue("field owner/repo#n inside prose is not a link", fieldTargets("part of t-boris/MarkView#7").isEmpty)
        expectTrue("field owner/repo#n with a suffix is not a link", fieldTargets("t-boris/MarkView#7.1").isEmpty)
    }

    func checkIssueNumbersWithSuffixes() {
        let origin = syncOrigin
        let home = "https://github.com/t-boris/MarkView"
        expectTrue("field number with a suffix is not a link", fieldTargets("12abc").isEmpty && fieldTargets("#12abc").isEmpty && fieldTargets("12.").isEmpty)
        expectTrue("field URL inside prose still links", fieldTargets("fixed in \(home)/issues/41, released in v2.3") == [syncTarget(41)])
        expectTrue("field list separators", fieldTargets("#1; #2") == [syncTarget(1), syncTarget(2)] && fieldTargets("1 2") == [syncTarget(1), syncTarget(2)]
              && fieldTargets("1, 2,") == [syncTarget(1), syncTarget(2)] && fieldTargets("t-boris/MarkView#3, 4") == [syncTarget(3), syncTarget(4)])
        expectTrue("field mixed list keeps its order", fieldTargets("#1, \(home)/issues/2#issuecomment-5, 3") == [syncTarget(1), syncTarget(2), syncTarget(3)])
        expectTrue("separate field values are judged apart", syncTargets(syncFeature("f", "", fields: ["#5", "see issue 12", "#6"])) == [syncTarget(5), syncTarget(6)])
        expectTrue("field with prose only leaves the item unlinked",
              IssueSyncPlan(items: [syncFeature("f", "implemented", fields: ["see issue 12 in v2.3"])], origin: origin).pairs.map(\.target) == [nil])
    }

    /// Plan: other repositories, pull links, unlinked (DEC-006, DEC-010)
    func checkedIssueSyncPlan() -> IssueSyncPlan {
        let origin = syncOrigin
        let plan = IssueSyncPlan(items: [
            syncFeature("done-a", "implemented", fields: ["#10"]),
            syncFeature("wip", "implementing", fields: ["#10", "#11"]),
            syncBug("BUG-001", "fixed", fields: ["#12"]),
            syncBug("BUG-002", "closed", fields: ["upstream/MarkView#5"]),
            syncFeature("text-only", "verified", texts: ["issue #99"]),
            syncFeature("pr-link", "archived", fields: ["https://github.com/t-boris/MarkView/pull/20"]),
            syncFeature("fork", "implemented", texts: ["https://github.com/someone/MarkView/issues/3"]),
        ], origin: origin)
        expectTrue("lookups are unique origin issues in order", plan.lookups == [syncTarget(10), syncTarget(11), syncTarget(12)])
        expectTrue("other repository skipped", plan.known[syncTarget(5, "upstream/MarkView")] == .otherRepository)
        expectTrue("fork is another repository", plan.known[syncTarget(3, "someone/MarkView")] == .otherRepository)
        expectTrue("PR link skipped as pull request", plan.known[syncTarget(20)] == .pullRequest)
        let unlinkedPairs = plan.pairs.filter { $0.target == nil }.map { plan.items[$0.item].id }
        expectTrue("text-only item is the only unlinked one", unlinkedPairs == ["text-only"])
        expectTrue("rejected-only items get no unlinked row", !unlinkedPairs.contains("BUG-002") && !unlinkedPairs.contains("pr-link"))
        return plan
    }

    /// Eligibility (REQ-003, DEC-005, owner answer on bugs)
    func checkIssueSyncEligibility() {
        expectTrue("feature statuses done", ["implemented", "verified", "archived", "done", " Implemented ", " Done "].allSatisfy { syncFeature("f", $0).isDone })
        expectTrue("feature earlier statuses not done", ["", "idea", "ready", "implementing"].allSatisfy { !syncFeature("f", $0).isDone })
        expectTrue("bug fixed/closed done", syncBug("b", "fixed").isDone && syncBug("b", "closed").isDone)
        expectTrue("bug open/fixing not done", !syncBug("b", "open").isDone && !syncBug("b", "fixing").isDone)
        expectTrue("a number that is a PR settles as a pull request", IssueSyncRemote.pullRequest.settledOutcome == .pullRequest)
        expectTrue("a missing issue settles as not found", IssueSyncRemote.notFound.settledOutcome == .notFound)
        expectTrue("a lookup failure settles as failed with its message", IssueSyncRemote.failed("HTTP 403").settledOutcome == IssueSyncOutcome(kind: .failed, detail: "HTTP 403"))
        expectTrue("an answer about a real issue settles nothing: the lifecycle decides", IssueSyncRemote.issue(open: true).settledOutcome == nil && IssueSyncRemote.issue(open: false).settledOutcome == nil)
    }

    func checkGitHubAnswers() {
        let origin = syncOrigin
        expectTrue("open issue parsed", IssueSyncRemote.parse(json: #"{"number":1,"state":"open"}"#) == .issue(open: true))
        expectTrue("closed issue parsed", IssueSyncRemote.parse(json: #"{"number":1,"state":"closed","state_reason":"completed"}"#) == .issue(open: false))
        expectTrue("pull request parsed", IssueSyncRemote.parse(json: #"{"number":1,"state":"open","pull_request":{"url":"x"}}"#) == .pullRequest)
        expectTrue("garbage is a failure", { if case .failed = IssueSyncRemote.parse(json: "<html>") { return true }; return false }())
        expectTrue("404 is not found", IssueSyncRemote.failure(message: "gh: Not Found (HTTP 404)") == .notFound)
        expectTrue("410 is not found", IssueSyncRemote.failure(message: "gh: This issue was deleted (HTTP 410)") == .notFound)
        expectTrue("403 is a failure, not 'not found'",
              IssueSyncRemote.failure(message: "gh: Resource not accessible by integration (HTTP 403)") != .notFound)
        expectTrue("403 message kept", IssueSyncRemote.failure(message: "HTTP 403: Forbidden") == .failed("HTTP 403: Forbidden"))
        expectTrue("write access allows closing", IssueSyncPreflight.permissionProblem(json: #"{"viewerPermission":"WRITE"}"#, repo: origin) == nil)
        expectTrue("triage access allows closing", IssueSyncPreflight.permissionProblem(json: #"{"viewerPermission":"TRIAGE"}"#, repo: origin) == nil)
        expectTrue("read access blocks the run", IssueSyncPreflight.permissionProblem(json: #"{"viewerPermission":"READ"}"#, repo: origin) != nil)
    }

    /// Report (REQ-004, DEC-008, DEC-010)
    func checkIssueSyncReport(of plan: IssueSyncPlan) {
        let origin = syncOrigin
        var outcomes = plan.known
        outcomes[syncTarget(10)] = IssueSyncOutcome(kind: .skipped, detail: "not done yet: wip (implementing)")
        outcomes[syncTarget(11)] = .alreadyClosed
        outcomes[syncTarget(12)] = .closed
        let report = IssueSyncReport(plan: plan, outcomes: outcomes)
        expectTrue("one row per item–issue pair plus unlinked", report.rows.count == plan.pairs.count && report.rows.count == 8)
        expectTrue("shared issue counted once", report.count(.skipped) == 4)  // #10, #20, upstream#5, someone#3
        expectTrue("closed counted", report.count(.updated) == 1)
        expectTrue("unchanged counted", report.count(.unchanged) == 1)
        expectTrue("unlinked counted apart", report.unlinkedCount == 1)
        expectTrue("both items of a shared issue have rows", report.rows.filter { $0.target == syncTarget(10) }.map(\.item.id) == ["done-a", "wip"])
        expectTrue("closed rows come first after failures", report.linkedRows.first?.outcome == .closed)
        expectTrue("summary", report.summary == "1 closed · 1 unchanged · 4 skipped · 1 unlinked")
        expectTrue("preflight error report has no rows", IssueSyncReport(origin: origin, error: "Not signed in").rows.isEmpty)
        expectTrue("label in origin is #n", syncTarget(12).label(origin: origin) == "#12")
        expectTrue("label elsewhere names the repo", syncTarget(5, "upstream/MarkView").label(origin: origin) == "upstream/markview#5")
    }

    /// The role of the status in the project's workflow decides whether an item is done (feature-3).
    func checkIssueSyncRoles() {
        func roled(_ item: IssueSyncItem, _ role: LifecycleRole) -> IssueSyncItem { var copy = item; copy.role = role; return copy }
        expectTrue("a completed role is done under any name", roled(syncFeature("f", "shipped"), .completed).isDone && roled(syncBug("b", "accepted"), .completed).isDone)
        expectTrue("a cancelled role is done", roled(syncFeature("f", "shelved"), .cancelled).isDone)
        expectTrue("an active or not-started role is not done, even under a finished-sounding name", !roled(syncFeature("f", "implemented"), .active).isDone && !roled(syncBug("b", "closed"), .notStarted).isDone)
        expectTrue("a status without a role is read by name", syncFeature("f", "verified").isDone && syncBug("b", "fixed").isDone && !syncBug("b", "fixing").isDone)
    }

    /// Scope and queries
    func checkCloudQueries() {
        let commands = [CloudCommand(id: "a", title: "", command: "firebase hosting:sites:list --project demo-dev"), CloudCommand(id: "b", title: "", command: "fly status -a my-api")]
        let scope = CloudServices.scope(of: commands)
        expectTrue(scope.project == "demo-dev" && scope.app == "my-api", "the project and the app are read from the commands")
        expectTrue(CloudServices.scope(of: [CloudCommand(id: "x", title: "", command: "firebase x --project a;rm")]).project == nil, "a project name with shell characters is refused")
        expectTrue(CloudServices.queries(provider: "firebase", scope: scope).map(\.id) == ["hosting", "functions"], "firebase: hosting and functions")
        expectTrue(CloudServices.queries(provider: "firebase", scope: CloudScope()).isEmpty, "firebase without a project asks nothing")
        expectTrue(CloudServices.queries(provider: "fly", scope: scope).map(\.command) == ["fly status -a my-api --json", "fly machines list -a my-api --json"], "fly: app and machines")
        expectTrue(CloudServices.queries(provider: "vercel", scope: CloudScope()).map(\.id) == ["deployments"], "vercel: deployments")
        expectTrue(CloudServices.queries(provider: "aws", scope: scope).isEmpty, "other providers: none yet")
        let all = CloudServices.queries(provider: "firebase", scope: scope) + CloudServices.queries(provider: "fly", scope: scope) + CloudServices.queries(provider: "vercel", scope: scope)
        expectTrue(all.allSatisfy { CommandPolicy.classify($0.command).isReadOnly }, "every query is read-only: \(all.filter { !CommandPolicy.classify($0.command).isReadOnly }.map(\.command))")
    }

    func checkFirebaseFunctions(now: Date) {
        let functionsJSON = """
        Warning: something printed before the JSON
        {"status":"success","result":[
         {"id":"zeta","region":"us-central1","runtime":"nodejs22","availableMemoryMb":256,"callableTrigger":{},"environmentVariables":{"STRIPE_KEY":"sk_live_SECRET"},"uri":"https://zeta-x.a.run.app"},
         {"id":"alpha","region":"europe-west1","runtime":"nodejs22","availableMemoryMb":512,"httpsTrigger":{},"uri":"https://alpha-x.a.run.app"},
         {"id":"nightly","region":"us-central1","runtime":"nodejs22","scheduleTrigger":{"schedule":"every 24 hours"}},
         {"id":"bad name; rm -rf","region":"us-central1","callableTrigger":{}}
        ]}
        """
        let functions = CloudServices.parse(firebaseFunctionsQuery, provider: "firebase", scope: CloudScope(project: "demo-dev", app: nil), output: functionsJSON, now: now)
        expectTrue(functions.map(\.name) == ["alpha", "bad name; rm -rf", "nightly", "zeta"], "functions are listed by name: \(functions.map(\.name))")
        let alpha = functions.first { $0.name == "alpha" }!, zeta = functions.first { $0.name == "zeta" }!
        expectTrue(alpha.details == ["https", "nodejs22", "europe-west1", "512 MB"], "details: trigger, runtime, region, memory")
        expectTrue(alpha.openURL == "https://alpha-x.a.run.app" && zeta.openURL == nil, "an https function can be opened, a callable one cannot")
        expectTrue(alpha.logCommand == "firebase functions:log --project demo-dev --only alpha --lines 100" && CommandPolicy.classify(alpha.logCommand!).isReadOnly, "the log command is the function's own and read-only")
        expectTrue(functions.first { $0.name.hasPrefix("bad") }?.logCommand == nil, "a function name with shell characters gets no command")
        expectTrue(functions.first { $0.name == "nightly" }?.details.first == "scheduled", "a scheduled trigger")
        let dump = functions.map { "\($0)" }.joined()
        expectTrue(!dump.contains("SECRET") && !dump.contains("STRIPE"), "environment variables are never read")
        expectTrue(zeta.consoleURL == "https://console.firebase.google.com/project/demo-dev/functions", "console page of the functions")
    }

    func checkFirebaseChannels(now: Date) {
        let channelsJSON = """
        {"status":"success","result":{"channels":[
         {"name":"projects/demo-dev/sites/demo-dev/channels/live","url":"https://demo-dev.web.app","updateTime":"2026-10-09T12:00:00.123Z"},
         {"name":"projects/demo-dev/sites/demo-dev/channels/pr-7","url":"https://demo-dev--pr-7-abc.web.app","updateTime":"2026-10-12T11:00:00Z","expireTime":"2026-10-14T12:00:00Z"}
        ]}}
        """
        let channels = CloudServices.parse(CloudQuery(id: "hosting", group: "Hosting", command: ""), provider: "firebase", scope: CloudScope(project: "demo-dev", app: nil), output: channelsJSON, now: now)
        expectTrue(channels.count == 2 && channels[0].name == "demo-dev · live" && channels[0].probe && channels[0].openURL == "https://demo-dev.web.app", "hosting: a channel per row, to open and to probe")
        expectTrue(channels[0].details == ["updated 3 d ago", "never expires"], "hosting: age and expiry: \(channels[0].details)")
        expectTrue(channels[1].details == ["updated 1 h ago", "expires in 2 d"], "hosting: a preview channel expires: \(channels[1].details)")
        expectTrue(channels[0].consoleURL == "https://console.firebase.google.com/project/demo-dev/hosting/sites/demo-dev", "hosting: console page")
    }

    func checkFlyApp(now: Date) {
        let appJSON = #"{"Name":"my-api","Status":"suspended","Hostname":"my-api.fly.dev","Version":7,"Secrets":[{"Name":"DATABASE_URL"}]}"#
        let flyApp = CloudServices.parse(CloudQuery(id: "app", group: "App", command: ""), provider: "fly", scope: CloudScope(project: nil, app: "my-api"), output: appJSON, now: now)
        expectTrue(flyApp.count == 1 && flyApp[0].state == "suspended" && flyApp[0].level == .warn && flyApp[0].openURL == "https://my-api.fly.dev" && !flyApp[0].probe, "fly app: state, address, never probed (a call would wake it)")
        expectTrue(flyApp[0].logCommand == "fly logs -a my-api --no-tail" && CommandPolicy.classify(flyApp[0].logCommand!).isReadOnly && !"\(flyApp)".contains("DATABASE_URL"), "fly app: read-only log command, secrets untouched")
    }

    func checkedFlyMachines(now: Date) -> [CloudService] {
        let machinesJSON = #"""
        [{"id":"148e1","name":"a-machine","state":"started","region":"fra","updated_at":"2026-10-12T11:30:00Z","image_ref":{"repository":"my-org/my-api","tag":"deployment-1"},"config":{"env":{"TOKEN":"SECRETVALUE"}},"checks":[{"name":"http","status":"passing"}]},
         {"id":"287f2","name":"b-machine","state":"started","region":"ams","checks":[{"name":"http","status":"critical"}]},
         {"id":"391a3","name":"c-machine","state":"stopped","region":"fra"}]
        """#
        let machines = CloudServices.parse(CloudQuery(id: "machines", group: "Machines", command: ""), provider: "fly", scope: CloudScope(project: nil, app: "my-api"), output: machinesJSON, now: now)
        expectTrue(machines.map(\.name) == ["b-machine", "a-machine", "c-machine"], "fly machines: problems first: \(machines.map(\.name))")
        expectTrue(machines[0].level == .bad && machines[1].level == .ok && machines[2].level == .unknown, "fly machines: a critical check is bad, started is ok, stopped is quiet")
        expectTrue(machines[1].details == ["fra", "my-api", "updated 30 min ago"], "fly machines: details: \(machines[1].details)")
        expectTrue(machines[1].logCommand == "fly logs -a my-api --machine 148e1 --no-tail" && CommandPolicy.classify(machines[1].logCommand!).isReadOnly, "fly machines: the machine's own log")
        expectTrue(!"\(machines)".contains("SECRETVALUE"), "fly machines: environment is never read")
        return machines
    }

    func checkedVercelDeployments(now: Date) -> [CloudService] {
        let vercelJSON = #"""
        {"contextName":"team","deployments":[
         {"name":"web","url":"web-abc123.vercel.app","state":"READY","target":"production","createdAt":1791806400000},
         {"name":"web","url":"web-def456.vercel.app","state":"ERROR","createdAt":1791802800000},
         {"name":"web","url":"web-ghi789.vercel.app","state":"BUILDING","target":null,"createdAt":1791806100000}],"pagination":{}}
        """#
        let deployments = CloudServices.parse(CloudQuery(id: "deployments", group: "Deployments", command: ""), provider: "vercel", scope: CloudScope(), output: vercelJSON, now: now)
        expectTrue(deployments.map(\.state) == ["ready", "error", "building"], "vercel: states: \(deployments.map { $0.state ?? "-" })")
        expectTrue(deployments.map(\.level) == [.ok, .bad, .warn], "vercel: ready is ok, error bad, building warn")
        expectTrue(deployments[0].details.first == "production" && deployments[1].details.first == "preview", "vercel: production or preview")
        expectTrue(deployments[0].openURL == "https://web-abc123.vercel.app" && deployments[0].logCommand == "vercel inspect web-abc123.vercel.app --logs" && CommandPolicy.classify(deployments[0].logCommand!).isReadOnly, "vercel: open and a read-only build log")
        return deployments
    }

    /// Totals and probe
    func checkCloudTotalsAndProbe(machines: [CloudService], deployments: [CloudService]) {
        let totals = CloudServices.totals(machines + deployments)
        expectTrue(totals.map(\.group) == ["Machines", "Deployments"] && totals[0].bad == 1 && totals[0].ok == 1 && totals[0].count == 3 && totals[1].warn == 1, "totals per group: \(totals)")
        expectTrue(CloudServices.probeResult(code: 200, seconds: 0.4).level == .ok && CloudServices.probeResult(code: 200, seconds: 5).level == .warn, "probe: 200 is ok, slow is a warning")
        expectTrue(CloudServices.probeResult(code: 404, seconds: 0.2).level == .warn && CloudServices.probeResult(code: 503, seconds: 0.2).level == .bad && CloudServices.probeResult(code: nil, seconds: 8).state == "unreachable", "probe: 404 warns, 5xx and no answer are bad")
    }

    func checkUnreadableCloudOutput(now: Date) {
        expectTrue(CloudServices.parse(firebaseFunctionsQuery, provider: "firebase", scope: CloudScope(project: "p", app: nil), output: "Error: Failed to authenticate", now: now).isEmpty, "output that is not JSON gives nothing")
        expectTrue(CloudServices.parse(firebaseFunctionsQuery, provider: "firebase", scope: CloudScope(project: "p", app: nil), output: "{\"status\":\"success\",\"result\":{}}", now: now).isEmpty, "an unexpected shape gives nothing")
    }
}
