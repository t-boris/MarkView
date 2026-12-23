// REQ-014: the application is mapped in the background.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

/// REQ-014 in real sessions: the application is mapped once, in the background, from one inventory call; every group is
/// prepared and registered, with progress; the page works meanwhile; the coherence check's gaps are logged and refilled;
/// the map is saved and not redone; a closed session's map resumes; Cancel stops it; Map Again and Refill Data work.
@MainActor
func environmentMapChecks() async {
    let run = StudioEnvironmentMapChecks()
    await run.prepareMapAssistant()
    defer {
        studioAssistant.mapAnswer = nil
        studioAssistant.answer = run.previousAnswer
    }
    await run.openMappedProject()
    defer { try? run.fm.removeItem(at: run.root) }
    defer { run.assistant.releaseGroups() }
    await run.checkPageWorksWhileMapping()
    run.checkRequestWaitsForGroup()
    run.checkInventoryCall()
    run.checkTestUserAndGroups()
    run.checkEndpointCoverage()
    run.checkProgressLog()
    await run.checkGapRefillAndSave()
    await run.checkMapAgain()
    await run.checkRefillData()
    await run.checkCompletedMapNotRedone()
    await run.checkInterruptedMapIsLeft()
    defer { try? run.fm.removeItem(at: run.resumeRoot) }
    await run.checkResumeAfterRestart()
    await run.startMappingToCancel()
    defer { try? run.fm.removeItem(at: run.cancelRoot) }
    await run.checkCancelStopsMapping()
}

@MainActor
final class StudioEnvironmentMapChecks {
    var fm: FileManager!
    var previousAnswer: UIStudioAssistantFixture.Handler!
    var assistant: MapAssistant!
    var root: URL!
    var web: URL!
    var mapsBefore: Int = 0
    var preparesBefore: Int = 0
    var session: StudioSession!
    var progress: [String] = []
    var mappingWhileReady: Bool = false
    var user: String = ""
    var categories: String = ""
    var map: StudioEnvironmentMap?
    var log: [String] = []
    var resumeRoot: URL!
    var resumeWeb: URL!
    var cancelRoot: URL!
    var cancelled: StudioSession!
    var preparing: Bool = false
    var banner: String = ""
    var callsAtCancel: Int = 0

    func mapCalls(since start: Int, _ label: String) -> [CLICompletion.Request] {
        studioAssistant.mapRequests.dropFirst(start).filter { $0.label == label }
    }

    func open(_ root: URL, web: URL) -> StudioSession {
        let session = StudioSession(root: root)
        session.mapping.limits.groupSize = 2
        let port = studioFreePort()
        session.start(WebAppTarget(folder: web, label: "map", command: "python3 -m http.server \(port) --bind 127.0.0.1", ports: [port]))
        return session
    }

    func logText(_ session: StudioSession) -> [String] { session.sessionLog.entries.filter { $0.kind == .preparation }.map(\.text) }

    func done(_ session: StudioSession) -> Bool { session.mapping.map?.status == .complete && !session.mapping.isRunning }

    func text(_ id: String) async -> String {
        ((try? await session.call("return document.getElementById('\(id)').textContent;")) as? String) ?? ""
    }
}

extension StudioEnvironmentMapChecks {
    func prepareMapAssistant() async {
        watchdog.reached("REQ-014 the application is mapped in the background")
        fm = FileManager.default
        previousAnswer = studioAssistant.answer
        assistant = MapAssistant()
        let assistant: MapAssistant = self.assistant
        studioAssistant.mapAnswer = { request in try await assistant.respond(request) }
        // The page's own requests are prepared one by one: /api/session comes before its group's turn.
        studioAssistant.answer = { _ in
            try await Task.sleep(nanoseconds: 300_000_000)
            return try CLICompletion.Result(text: "", structured: mapGroupAnswer("app/session"), inputTokens: 10, outputTokens: 5, costUSD: 0)
        }
    }

    func openMappedProject() async {
        root = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-map-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        web = mapFixture(root, manualCategories: true)
        assistant.set(["catalog/bundles": 4, "catalog/categories+cities": 2, "catalog/orders": 0.5])
        assistant.hold(["catalog/bundles", "catalog/categories+cities"])
        mapsBefore = studioAssistant.mapRequests.count
        preparesBefore = studioAssistant.requests.count
        session = open(root, web: web)
        progress = []
        _ = await studioWaitUntil(60) {
            if session.mapping.phase == .groups, progress.last != session.mapping.progressText { progress.append(session.mapping.progressText) }
            return [.ready, .degraded, .failed].contains(session.state) && session.busy == nil
        }
        mappingWhileReady = session.mapping.isRunning
        user = ""
        for _ in 0..<30 where user != "Dana" {
            user = await text("user")
            if user != "Dana" { try? await Task.sleep(nanoseconds: 200_000_000) }
        }
    }

    func checkPageWorksWhileMapping() async {
        studioCheck("REQ-014 the page works while the application is mapped: it is ready and its first request is prepared one by one",
              mappingWhileReady && user == "Dana", "mapping=\(mappingWhileReady) user=\(user) \(session.state) \(session.stateDetail)")
        let groupStarted = await studioWaitUntil(30) { assistant.calls().contains("catalog/categories+cities") }
        studioCheck("REQ-014 the categories group is in progress before its page request", groupStarted)
        _ = try? await session.call("loadCategories(); return true;")
        let requestWaiting = await studioWaitUntil(15) {
            session.requests.contains { $0.url.contains("/categories") && $0.outcome == "preparing" }
        }
        studioCheck("REQ-014 the categories request waits for its group", requestWaiting)
        assistant.releaseGroups()
        _ = await studioWaitUntil(40) {
            if session.mapping.phase == .groups, progress.last != session.mapping.progressText { progress.append(session.mapping.progressText) }
            return done(session)
        }
        categories = await text("categories")
    }

    func checkRequestWaitsForGroup() {
        let prepares = studioAssistant.requests.dropFirst(preparesBefore).filter { $0.label == "ui-studio:prepare" }
        studioCheck("REQ-014 a request whose group is being prepared waits for it and is answered by its rule, with no call of its own",
              categories == "Spa,Food,Tours"
              && !prepares.contains { $0.prompt.contains("Unknown request seen by MarkView UI Studio: GET http://catalog.example.test/v1/categories") }
              && prepares.contains { $0.prompt.contains("/api/session") },
              "categories=\(categories) prepares=\(prepares.map { String($0.prompt.prefix(90)) })")
    }

    func checkInventoryCall() {
        let inventories = mapCalls(since: mapsBefore, "ui-studio:map")
        studioCheck("REQ-014 one inventory call, read-only and structured, for browser and server code and the project's own clients",
              inventories.count == 1 && inventories.first?.jsonSchema != nil && inventories.first?.allowWeb == false
              && inventories.first?.prompt.contains("`web`") == true && inventories.first?.systemPrompt?.contains("serviceFetch") == true
              && inventories.first?.systemPrompt?.contains("route handlers") == true, "\(inventories.count) calls")
    }

    func checkTestUserAndGroups() {
        let environment = StudioStore.loadEnvironment(root)
        studioCheck("REQ-014 the test user gets the ordinary role the code checks, saved in the environment and logged",
              session.spec.testUserRole == "customer" && environment?.testUserRole == "customer" && session.scenario.role.roleName == "customer"
              && session.mapping.map?.userRoles == ["customer", "master", "admin"]
              && logText(session).contains { $0.hasPrefix("The test user's role member is not one the application checks (customer, master, admin)") }
              && assistant.prompt("catalog/orders").contains("User roles the code checks: customer, master, admin. The scenario's test user has the role customer"),
              "role=\(String(describing: session.spec.testUserRole)) scenario=\(session.scenario.role.roleName ?? "nil")")
        map = session.mapping.map
        studioCheck("REQ-014 the inventory is split into groups that are all prepared",
              map?.groups.map(\.id) == ["catalog/bundles", "catalog/categories+cities", "catalog/orders", "app/session"]
              && map?.groups.allSatisfy { $0.status == .done } == true && map?.status == .complete,
              "\(map?.groups.map { "\($0.id) \($0.status) \($0.message)" } ?? [])")
    }

    func checkEndpointCoverage() {
        let uncovered = (map?.groups ?? []).flatMap { group in
            group.endpoints.filter { !StudioMapPlanner.isCovered($0, service: map?.service(group.service), rules: session.spec.rules) }
                .map { "\($0.method) \($0.path)" }
        }
        studioCheck("REQ-014 every endpoint of the map has a registered rule", uncovered.isEmpty
              && ["search-bundles", "get-bundle", "list-categories", "list-cities", "list-orders", "session"].allSatisfy { id in
                  session.spec.rules.contains { $0.id == id } },
              "uncovered: \(uncovered) rules: \(session.spec.rules.map(\.id))")
        studioCheck("REQ-014 a group whose endpoints got their rules meanwhile asks nothing",
              assistant.calls().count == 3 && Set(assistant.calls()) == ["catalog/bundles", "catalog/categories+cities", "catalog/orders"], "\(assistant.calls())")
        let ordersPrompt = assistant.prompt("catalog/orders")
        studioCheck("REQ-014 a group's prompt lists the entities other groups registered, with their records' ids",
              ordersPrompt.contains("categories (id id)") && ordersPrompt.contains("c2 \"Food\"") && ordersPrompt.contains("tlv \"Tel Aviv\"")
              && ordersPrompt.contains("rule path `http://catalog.example.test/v1/orders`") && ordersPrompt.contains("2-4 records"),
              String(ordersPrompt.prefix(600)))
    }

    func checkProgressLog() {
        log = logText(session)
        studioCheck("REQ-014 the progress is shown and logged group by group",
              progress.contains { $0.hasPrefix("Mapping the application's APIs: ") && $0.hasSuffix(" of 4 groups") }
              && log.contains { $0.hasPrefix("Inventory after") && $0.contains("2 services, 6 endpoints in 4 groups") }
              && log.contains { $0.hasPrefix("Map group catalog/categories+cities: 2 rules after") && $0.hasSuffix("of 4 groups") }
              && log.contains { $0.hasPrefix("Map group app/session: every endpoint already had a rule") },
              "progress=\(progress) log=\(log)")
        studioCheck("REQ-014 the coherence check's gaps are logged",
              log.contains { $0.hasPrefix("Coherence check: 2 gaps") } && log.contains { $0.contains("bundles.cityId points at cities that do not exist: haifa") }
              && log.contains { $0.contains("No bundles with categoryId c2 (Food), c3 (Tours)") }, log.joined(separator: "\n"))
    }

    func checkGapRefillAndSave() async {
        let bundles = session.spec.seed["bundles"] ?? []
        studioCheck("REQ-014 the entity with gaps is refilled once and the check is clean after it",
              mapCalls(since: mapsBefore, "ui-studio:map-refill").count == 1 && log.contains { $0.hasPrefix("Refilled bundles: 6 records") }
              && log.contains { $0.hasPrefix("Coherence check after the refill: no gaps") }
              && Set(bundles.compactMap { $0["categoryId"]?.stringValue }) == ["c1", "c2", "c3"] && session.notice?.contains("Reset shows it") == true,
              "\(log.suffix(6)) notice=\(session.notice ?? "nil")")
        _ = await studioWaitUntil(5) { StudioStore.loadEnvironment(root)?.map?.status == .complete }
        let saved = StudioStore.loadEnvironment(root)?.map
        studioCheck("REQ-014 the map is saved in the environment", saved?.status == .complete && saved?.groups.count == 4 && saved?.gaps.isEmpty == true
              && saved?.inventoryAttempts == 1 && saved?.services.first { $0.name == "catalog" }?.address == "http://catalog.example.test/v1",
              "\(String(describing: saved))")
    }

    func checkMapAgain() async {
        watchdog.reached("REQ-014 Map Again and Refill Data")
        let againStart = studioAssistant.mapRequests.count
        assistant.set([:], other: 0.3)
        session.mapAgain()
        let removed = !session.spec.rules.contains { $0.id == "search-bundles" } && session.spec.map == nil
        _ = await studioWaitUntil(40) { done(session) && session.busy == nil }
        studioCheck("REQ-014 Map Again removes the prepared rules and maps from the start", removed
              && mapCalls(since: againStart, "ui-studio:map").count == 1 && session.mapping.map?.groups.allSatisfy { $0.status == .done } == true
              && session.spec.rules.contains { $0.id == "search-bundles" } && logText(session).contains { $0.hasPrefix("Mapping the application again:") },
              "removed=\(removed) \(session.mapping.map?.groups.map { "\($0.id) \($0.status)" } ?? [])")
    }

    func checkRefillData() async {
        let refillStart = studioAssistant.mapRequests.count
        session.refillData()
        _ = await studioWaitUntil(40) { !session.mapping.isRunning && session.busy == nil }
        let refills = mapCalls(since: refillStart, "ui-studio:map-refill")
        let names = (session.spec.seed["categories"] ?? []).compactMap { $0["name"]?.stringValue }
        studioCheck("REQ-014 Refill Data writes new records for every entity, keeps the rules and resets the scenario",
              refills.count == 4 && names == ["Spa days", "Food tours", "City tours"] && session.spec.rules.contains { $0.id == "search-bundles" }
              && logText(session).contains { $0.contains("The scenario is reset to show the refilled data") },
              "\(refills.count) calls, categories \(names), log \(logText(session).suffix(5))")
        await session.close()
    }

    func checkCompletedMapNotRedone() async {
        watchdog.reached("REQ-014 a completed map is not redone")
        let secondStart = studioAssistant.mapRequests.count
        let second = open(root, web: web)
        _ = await studioWaitUntil(60) { [.ready, .degraded, .failed].contains(second.state) && second.busy == nil }
        try? await Task.sleep(nanoseconds: 500_000_000)
        studioCheck("REQ-014 a second session does not map the application again, and its test user starts with the saved role",
              studioAssistant.mapRequests.count == secondStart && !second.mapping.isRunning && second.mapping.map?.status == .complete
              && second.scenario.role.roleName == "customer",
              "\(studioAssistant.mapRequests.count - secondStart) map calls, \(String(describing: second.mapping.map?.status))")
        await second.close()
    }

    func checkInterruptedMapIsLeft() async {
        watchdog.reached("REQ-014 a restart resumes the unfinished groups")
        resumeRoot = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-map-resume-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: resumeRoot, withIntermediateDirectories: true)
        resumeWeb = mapFixture(resumeRoot)
        assistant.set(["catalog/bundles": 60], other: 0.3)
        let interrupted = open(resumeRoot, web: resumeWeb)
        _ = await studioWaitUntil(40) {
            let groups = interrupted.mapping.map?.groups ?? []
            return groups.count == 4 && groups.filter { $0.status == .done }.count == 3 && groups.first?.status == .preparing
        }
        _ = await studioWaitUntil(5) { StudioStore.loadEnvironment(resumeRoot)?.map?.groups.filter { $0.status == .done }.count == 3 }
        await interrupted.close()
        let left = StudioStore.loadEnvironment(resumeRoot)?.map
        studioCheck("REQ-014 a session that closes while mapping leaves the map to resume",
              left?.status == .mapping && left?.inventoried == true && left?.groups.first?.status == .preparing
              && left?.groups.dropFirst().allSatisfy { $0.status == .done } == true, "\(left?.groups.map { "\($0.id) \($0.status)" } ?? [])")
    }

    func checkResumeAfterRestart() async {
        let resumeStart = studioAssistant.mapRequests.count
        let callsBefore = assistant.calls().count
        assistant.set([:], other: 0.3)
        let resumed = open(resumeRoot, web: resumeWeb)
        _ = await studioWaitUntil(40) { done(resumed) }
        studioCheck("REQ-014 a restart resumes only the unfinished groups, without a new inventory",
              mapCalls(since: resumeStart, "ui-studio:map").isEmpty && Array(assistant.calls().dropFirst(callsBefore)) == ["catalog/bundles"]
              && resumed.mapping.map?.groups.allSatisfy { $0.status == .done } == true
              && logText(resumed).contains { $0.hasPrefix("Resuming the application's map of web: 1 of 4 groups left") },
              "\(Array(assistant.calls().dropFirst(callsBefore))) \(logText(resumed).prefix(3))")
        await resumed.close()
    }

    func startMappingToCancel() async {
        watchdog.reached("REQ-014 Cancel stops mapping")
        cancelRoot = fm.temporaryDirectory.appendingPathComponent("markview-ui-studio-map-cancel-\(UUID().uuidString)").resolvingSymlinksInPath()
        try? fm.createDirectory(at: cancelRoot, withIntermediateDirectories: true)
        let cancelWeb = mapFixture(cancelRoot)
        assistant.set(["catalog/bundles": 60, "catalog/categories+cities": 60], other: 0.3)
        let callsBeforeCancelTest = assistant.calls().count
        cancelled = open(cancelRoot, web: cancelWeb)
        preparing = await studioWaitUntil(40) {
            (cancelled.mapping.map?.groups ?? []).filter { $0.status == .preparing }.count == 2
                && assistant.calls().count >= callsBeforeCancelTest + 2
        }
        banner = cancelled.mapping.progressText
        callsAtCancel = assistant.calls().count
        cancelled.cancelMapping()
        _ = await studioWaitUntil(10) { !cancelled.mapping.isRunning }
        try? await Task.sleep(nanoseconds: 1_000_000_000)
    }

    func checkCancelStopsMapping() async {
        let stopped = StudioStore.loadEnvironment(cancelRoot)?.map
        studioCheck("REQ-014 Cancel stops mapping: no group is prepared after it, and the map waits for Resume",
              preparing && banner == "Mapping the application's APIs: 0 of 4 groups" && !cancelled.mapping.isRunning && assistant.calls().count == callsAtCancel
              && stopped?.status == .cancelled && stopped?.groups.allSatisfy { $0.status == .pending } == true && cancelled.mapping.canResume
              && logText(cancelled).contains { $0.hasPrefix("Mapping cancelled: 0 of 4 groups are prepared") },
              "banner=\(banner) calls=\(assistant.calls().count - callsAtCancel) \(stopped?.groups.map { "\($0.id) \($0.status)" } ?? [])")
        assistant.set([:], other: 0.2)
        cancelled.resumeMapping()
        _ = await studioWaitUntil(40) { done(cancelled) }
        _ = await studioWaitUntil(5) { StudioStore.loadEnvironment(cancelRoot)?.map?.status == .complete }
        studioCheck("REQ-014 Resume prepares the groups that were left", cancelled.mapping.map?.groups.allSatisfy { $0.status == .done } == true
              && StudioStore.loadEnvironment(cancelRoot)?.map?.status == .complete, "\(cancelled.mapping.map?.groups.map { "\($0.id) \($0.status)" } ?? [])")
        await cancelled.close()
    }
}
