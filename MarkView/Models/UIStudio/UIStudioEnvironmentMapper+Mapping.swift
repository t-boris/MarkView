import Foundation

extension StudioEnvironmentMapper {
    // MARK: Mapping

    func runMap(_ context: StudioMapContext, fresh: Bool, retryFailed: Bool) async {
        let start = startingMap(context, fresh: fresh)
        let label = context.appFolder.isEmpty ? "the project" : context.appFolder
        // An older map is inventoried again and extended (REQ-016); its first try has inventory attempts of its own.
        let extending = start.isOutdated(electron: context.electron)
        beginMap(start, context, extending: extending, retryFailed: retryFailed)
        let groupsBefore = map?.groups.count ?? 0
        guard await listEndpoints(context, label: label, extending: extending) else { return }
        if stopped { return stoppedEarly() }

        await prepareResumableGroups(context)
        if stopped { return stoppedEarly() }

        let refilled = await refillAfterMapping(extending: extending, groupsBefore: groupsBefore)
        if stopped { return stoppedEarly() }
        completeMap(refilled: refilled)
    }

    /// Lists the API when the map has no inventory or an outdated one, else resumes it; false when the run ends here.
    private func listEndpoints(_ context: StudioMapContext, label: String, extending: Bool) async -> Bool {
        guard map?.inventoried != true || extending else {
            resume(context, label: label)
            return true
        }
        phase = .inventory
        return await inventory(context, label: label, extending: extending)
    }

    /// The coherence check is about what the map prepared; an inventory that found nothing, or an extension that added no
    /// group, leaves the data as it is.
    private func refillAfterMapping(extending: Bool, groupsBefore: Int) async -> Bool {
        let added = extending && (map?.groups.count ?? 0) > groupsBefore
        if (map?.groups.isEmpty ?? true) || (extending && !added) { return false }
        return await checkAndRefill(requested: false)
    }

    /// The saved map this run goes on with, or a new one when it cannot.
    private func startingMap(_ context: StudioMapContext, fresh: Bool) -> StudioEnvironmentMap {
        let start = fresh ? StudioEnvironmentMap() : (map ?? StudioEnvironmentMap())
        if start.appFolder != context.appFolder || (!start.inventoried && start.status != .failed) { return StudioEnvironmentMap() }
        return start
    }

    private func beginMap(_ start: StudioEnvironmentMap, _ context: StudioMapContext, extending: Bool, retryFailed: Bool) {
        update { map in
            map = start
            map.appFolder = context.appFolder
            map.status = .mapping
            map.message = ""
            map.finished = nil
            if !map.inventoried { map.started = Date() }
            if extending && start.status == .complete { map.inventoryAttempts = 0 }
            if retryFailed {
                for index in map.groups.indices where map.groups[index].status == .failed { map.groups[index].attempts = 0 }
            }
        }
    }

    /// An inventoried map goes on: the services' addresses are those of this session.
    private func resume(_ context: StudioMapContext, label: String) {
        update { map in map.services = StudioMapPlanner.resolve(map.services, connections: context.connections) }
        let left = StudioMapPlanner.resumable(map ?? StudioEnvironmentMap(), sessions: limits.groupSessions).count
        log("Resuming the application's map of \(label): \(left) of \(map?.groups.count ?? 0) groups left")
    }

    private func prepareResumableGroups(_ context: StudioMapContext) async {
        let todo = StudioMapPlanner.resumable(map ?? StudioEnvironmentMap(), sessions: limits.groupSessions)
        update { map in
            for index in map.groups.indices where todo.contains(map.groups[index].id) { map.groups[index].status = .pending }
        }
        total = map?.groups.count ?? 0
        phase = .groups
        done = map?.finishedGroups ?? 0
        await runGroups(todo, context)
    }

    private func completeMap(refilled: Bool) {
        update { map in
            map.status = .complete
            map.finished = Date()
            map.message = ""
        }
        let current = map ?? StudioEnvironmentMap()
        if current.groups.isEmpty {
            log("Mapping finished: the inventory found no HTTP endpoint; requests are prepared as the pages make them")
            return
        }
        let failed = current.groups.filter { $0.status == .failed || $0.status == .unsupported }
        let summary = mapSummary(current, failed: failed)
        log(summary, problem: !failed.isEmpty)
        hooks?.finished(summary + ".", refilled, false)
    }

    private func mapSummary(_ current: StudioEnvironmentMap, failed: [StudioMapGroup]) -> String {
        let rules = current.groups.reduce(0) { $0 + $1.rules.count }
        let spec = hooks?.spec() ?? StudioEnvironmentSpec()
        let uncovered = current.groups.flatMap { group in
            group.endpoints.filter { !StudioMapPlanner.isCovered($0, service: current.service(group.service), rules: spec.rules) }
        }
        return "Mapping finished: \(current.finishedGroups - failed.count) of \(current.groups.count) groups prepared, \(rules) rules"
            + (current.endpointCount > 0 ? ", \(current.endpointCount - uncovered.count) of \(current.endpointCount) endpoints with a rule" : "")
            + (failed.isEmpty ? "" : "; not prepared: " + failed.prefix(4).map(\.id).joined(separator: ", "))
            + (gaps.isEmpty ? "" : "; \(gaps.count) data gap\(gaps.count == 1 ? "" : "s") left")
    }

    // MARK: Inventory

    /// The inventory call; false when the map ends here (failed or stopped). `extending` keeps what an older map prepared
    /// and adds what it misses (REQ-016).
    private func inventory(_ context: StudioMapContext, label: String, extending: Bool = false) async -> Bool {
        guard let assistant else { return false }
        log(extending
            ? "Extending the application's map of \(label) (version \(map?.version ?? 1)): the assistant lists the services and endpoints "
              + "its code calls again, its preload bridge included; the rules and data prepared before stay"
            : "Mapping the application's APIs of \(label): the assistant lists the services and endpoints its code calls")
        update { $0.inventoryAttempts += 1 }
        let begun = Date()
        let request = StudioMapRequest(prompt: StudioMapPrompts.inventoryPrompt(context), timeout: limits.inventoryDeadline + 5, operation: .uiStudioMap)
        let scanned = await scannedRoutes()
        var answer = await StudioPreparationQueue.withDeadline(Date().addingTimeInterval(limits.inventoryDeadline)) {
            try await assistant.inventory(request)
        }
        if stopped { return false }
        if let scanned { answer = completed(answer, with: scanned) }
        let message: String
        switch answer {
        case .value(let inventory):
            if extending {
                extendMap(with: inventory, context, begun: begun)
            } else {
                adoptInventory(inventory, context, begun: begun)
            }
            return true
        case .failed(let reason): message = "The inventory of the application's API failed: \(reason)"
        case .timedOut: message = "The assistant did not list the application's API within \(Int(limits.inventoryDeadline)) s."
        case .cancelled: return false
        }
        update { map in
            map.status = .failed
            map.message = message
        }
        log(message, problem: true)
        return false
    }

    /// The application's own route handlers, read from its folders.
    private func scannedRoutes() async -> StudioMapInventory? {
        guard let scan = routeScanner, let scanned = StudioMapParsing.inventory(routes: await scan()) else { return nil }
        let files = Set(scanned.entries.map(\.endpoint.callSite)).count
        log("Read the application's own route handlers from its code: \(scanned.entries.count) endpoint(s) in \(files) file(s)")
        return scanned
    }

    /// What the code shows is always part of the map: it completes the assistant's list, and it is the list when the assistant
    /// fails or runs out of time, which used to leave the map empty (BUG-090).
    private func completed(_ answer: StudioPreparationQueue.Answer<StudioMapInventory>,
                           with scanned: StudioMapInventory) -> StudioPreparationQueue.Answer<StudioMapInventory> {
        switch answer {
        case .value(let inventory):
            let (merged, added) = StudioMapParsing.merged(inventory, with: scanned)
            if added > 0 { log("The code has \(added) endpoint(s) of the application's server that the assistant's list misses; they are added") }
            return .value(merged)
        case .failed, .timedOut:
            log("The assistant's list is not available; the map is made of the \(scanned.entries.count) endpoints read from the code", problem: true)
            return .value(scanned)
        case .cancelled:
            return answer
        }
    }

    private func extendMap(with inventory: StudioMapInventory, _ context: StudioMapContext, begun: Date) {
        let before = map ?? StudioEnvironmentMap()
        let (next, added) = StudioMapPlanner.extended(before, with: inventory, rules: hooks?.spec().rules ?? [],
                                                      connections: context.connections, limits: limits)
        update { $0 = next }
        log("Inventory after \(Self.seconds(since: begun)): \(inventory.entries.count) endpoints; the map of version \(before.version) is "
            + "extended to version \(next.version) with \(added.reduce(0) { $0 + $1.endpoints.count }) endpoint(s) without a rule in "
            + "\(added.count) new group(s)" + (added.isEmpty ? "" : ": " + added.prefix(6).map(\.id).joined(separator: ", ")))
        for note in inventory.notes.filter({ !before.notes.contains($0) }).prefix(8) { log("Inventory note: " + note) }
        if before.userRoles.isEmpty, !inventory.roles.isEmpty { hooks?.userRoles(inventory.roles, inventory.ordinaryRole) }
    }

    private func adoptInventory(_ inventory: StudioMapInventory, _ context: StudioMapContext, begun: Date) {
        let groups = StudioMapPlanner.groups(inventory, limits: limits)
        update { map in
            map.services = StudioMapPlanner.resolve(inventory.services, connections: context.connections)
            map.groups = groups
            map.notes = inventory.notes
            map.userRoles = inventory.roles
            map.ordinaryRole = inventory.ordinaryRole
            map.inventoried = true
        }
        let services = (map?.services ?? []).map(Self.described)
        log("Inventory after \(Self.seconds(since: begun)): \(map?.services.count ?? 0) services, \(inventory.entries.count) endpoints "
            + "in \(groups.count) groups" + (services.isEmpty ? "" : " — " + services.joined(separator: ", ")))
        for note in inventory.notes.prefix(8) { log("Inventory note: " + note) }
        if !inventory.roles.isEmpty {
            log("Inventory: the code checks the user roles " + inventory.roles.joined(separator: ", ")
                + (inventory.ordinaryRole.isEmpty ? "" : "; an ordinary signed-in user is \(inventory.ordinaryRole)"))
            hooks?.userRoles(inventory.roles, inventory.ordinaryRole)
        }
    }

    /// A service as the log names it: with where it is, or that UI Studio does not know.
    private static func described(_ service: StudioMapService) -> String {
        if service.isApplication { return service.name + " (the application's server)" }
        if let address = service.address { return service.name + (address.isEmpty ? "" : " → \(address)") }
        return service.name + (service.variable.isEmpty ? " (address unknown)" : " (\(service.variable), address unknown)")
    }
}
