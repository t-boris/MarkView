import Foundation

// End-to-End QA: what is wrong with a scenario, so that it can be told before a run.

/// The problems of one part of a scenario, in the order they are found.
private struct QAProblemList {
    var found: [QAProblem] = []

    mutating func add(_ kind: QAProblem.Kind, _ subject: String, _ message: String) {
        found.append(QAProblem(kind: kind, subject: subject, message: message))
    }
}

extension QAScenario {
    // MARK: Problems

    /// An id of a step, an actor or an application: plain letters, digits, - and _.
    static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 40 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    /// What stops the scenario from being run. A scenario with problems can still be saved while it is being edited.
    func problems() -> [QAProblem] {
        var found = stepProblems()
        if let baseline { found += QAScenario.conditionProblems(baseline, node: "baseline") }
        found += applicationProblems()
        found += actorProblems()
        found += graphProblems()
        if targets.isEmpty { found.append(QAProblem(kind: .noTarget, subject: id, message: "The scenario has no target.")) }
        for target in targets { found += QAScenario.targetProblems(target, apps: apps, appKind: appKind) }
        found += selectionProblems()
        return found
    }

    private func stepProblems() -> [QAProblem] {
        var found: [QAProblem] = []
        var seenNodes = Set<String>()
        for node in nodes {
            var list = QAProblemList()
            if !QAScenario.isValidID(node.id) { list.add(.badID, node.id, "Step id \"\(node.id)\" may use only letters, digits, - and _.") }
            if !seenNodes.insert(node.id).inserted { list.add(.duplicateNode, node.id, "Two steps share the id \(node.id).") }
            found += list.found
            found += textAndPlayerProblems(node)
            if let condition = node.condition { found += QAScenario.conditionProblems(condition, node: node.id) }
            if appKind == .api { found += apiProblems(node) }
        }
        return found
    }

    private func textAndPlayerProblems(_ node: QANode) -> [QAProblem] {
        var list = QAProblemList()
        if node.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { list.add(.emptyTitle, node.id, "Step \(node.id) has no title.") }
        if node.kind == .check && node.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            list.add(.missingExpectation, node.id, "Check \(node.id) does not say what must hold.")
        }
        if let actor = node.actor, !actors.contains(where: { $0.id == actor }) { list.add(.unknownActor, node.id, "Step \(node.id) names the unknown actor \(actor).") }
        if (node.kind == .action || node.kind == .check) && node.actor == nil && actors.count > 1 {
            list.add(.ambiguousActor, node.id, "Step \(node.id) does not say which of the \(actors.count) actors does it.")
        }
        if let app = node.app, self.app(app) == nil { list.add(.unknownApp, node.id, "Step \(node.id) names the unknown application \(app).") }
        return list.found
    }

    private func apiProblems(_ node: QANode) -> [QAProblem] {
        var list = QAProblemList()
        if let api = node.api {
            for message in api.problems { list.add(.invalidAPI, node.id, "Step \(node.id): \(message)") }
            if mutatesWhereItOnlyReads(api, node) {
                list.add(.invalidAPI, node.id, "A mutating HTTP request must be an action marked as changing data.")
            }
        } else if node.kind == .action || node.kind == .check {
            list.add(.invalidAPI, node.id, "Step \(node.id) needs an API request or a previous-response check.")
        }
        if let condition = node.condition, condition.kind == .networkFault || condition.kind == .delay {
            list.add(.invalidAPI, node.id, "API faults must be produced by real service requests or manual preparation.")
        }
        return list.found
    }

    private func mutatesWhereItOnlyReads(_ api: QAAPIRequest, _ node: QANode) -> Bool {
        let readsOnly = node.changesData == .no || node.kind == .check || node.kind == .failure
        return readsOnly && !api.path.isEmpty && !["GET", "HEAD", "OPTIONS"].contains(api.method)
    }

    private func applicationProblems() -> [QAProblem] {
        var list = QAProblemList()
        var seenApps = Set<String>()
        for app in apps {
            if !QAScenario.isValidID(app.id) { list.add(.badID, app.id, "Application id \"\(app.id)\" may use only letters, digits, - and _.") }
            if !seenApps.insert(app.id).inserted { list.add(.duplicateApp, app.id, "Two applications share the id \(app.id).") }
        }
        if apps.isEmpty { list.add(.noApp, id, "The scenario has no application.") }
        return list.found
    }

    private func actorProblems() -> [QAProblem] {
        var list = QAProblemList()
        list.found = actors.flatMap { setupProblems(of: $0) }
        var seenActors = Set<String>()
        for actor in actors where !seenActors.insert(actor.id).inserted { list.add(.duplicateActor, actor.id, "Two actors share the id \(actor.id).") }
        if actors.isEmpty { list.add(.noActor, id, "The scenario has no actor.") }
        return list.found
    }

    /// How one actor signs in and which application they use.
    private func setupProblems(of actor: QAActor) -> [QAProblem] {
        var list = QAProblemList()
        if appKind == .api && actor.createTestAccount { list.add(.invalidAPI, actor.id, "API accounts and authentication must be explicit request steps; turn off automatic test account creation.") }
        if let app = actor.app, self.app(app) == nil { list.add(.unknownApp, actor.id, "Actor \(actor.id) uses the unknown application \(app).") }
        if actor.app == nil && apps.count > 1 && nodes.contains(where: { $0.actor == actor.id && $0.app == nil }) {
            list.add(.ambiguousApp, actor.id, "Actor \(actor.id) does not say which of the \(apps.count) applications they use.")
        }
        return list.found
    }

    /// The start, the steps it does not lead to, the connections to nowhere and the loops.
    private func graphProblems() -> [QAProblem] {
        var list = QAProblemList()
        let known = Set(nodes.map(\.id))
        if let start, known.contains(start) {
            let reached = reachedSteps(from: start, known: known)
            for node in nodes where !reached.contains(node.id) { list.add(.unreachableNode, node.id, "Step \(node.id) cannot be reached from the start.") }
        } else {
            list.add(.missingStart, start ?? "", "The scenario has no valid start step.")
        }
        for edge in edges {
            if !known.contains(edge.from) { list.add(.unknownNode, edge.from, "A connection starts at the unknown step \(edge.from).") }
            if !known.contains(edge.to) { list.add(.unknownNode, edge.to, "A connection ends at the unknown step \(edge.to).") }
        }
        if let loop = firstCycleNode() { list.add(.cycle, loop, "The steps lead back to \(loop); a branch must not loop.") }
        return list.found
    }

    private func reachedSteps(from start: String, known: Set<String>) -> Set<String> {
        var reached: Set<String> = [start]
        var queue = [start]
        while let current = queue.popLast() {
            for edge in edges where edge.from == current && known.contains(edge.to) && reached.insert(edge.to).inserted { queue.append(edge.to) }
        }
        return reached
    }

    private func selectionProblems() -> [QAProblem] {
        var list = QAProblemList()
        let all = enumerateBranches()
        if !all.truncated {
            let ids = Set(all.branches.map(\.id))
            for branch in selected where !ids.contains(branch) { list.add(.selectionGone, branch, "The selected branch \(branch) no longer exists.") }
        }
        return list.found
    }

    private static func conditionProblems(_ condition: QACondition, node: String) -> [QAProblem] {
        var list = QAProblemList()
        func add(_ message: String) { list.add(.incompleteCondition, node, message) }
        if condition.establish.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { add("The condition of \(node) does not say how it is established.") }
        // What a person does themselves is confirmed by their word, so it needs no way to verify it.
        if !condition.isManual && condition.verify.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { add("The condition of \(node) does not say how it is verified.") }
        if condition.kind == .networkFault || condition.kind == .delay {
            for message in faultMessages(condition.fault, node: node) { add(message) }
        }
        return list.found
    }

    private static func faultMessages(_ fault: QAFault?, node: String) -> [String] {
        guard let fault, !fault.urlPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ["The network condition of \(node) names no request to disturb."]
        }
        var messages: [String] = []
        if fault.mode == .delay && (fault.milliseconds ?? 0) <= 0 { messages.append("The delay of \(node) needs a positive time.") }
        if fault.mode == .status && !(100...599).contains(fault.status ?? 0) { messages.append("The status answer of \(node) needs a status from 100 to 599.") }
        if let method = fault.method, !QAFault.methods.contains(method.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()) {
            messages.append("The network condition of \(node) has an unsupported HTTP method.")
        }
        return messages
    }

    private static func targetProblems(_ target: QATarget, apps: [QAApp], appKind: QAAppKind) -> [QAProblem] {
        var found: [QAProblem] = []
        for app in apps {
            func problem(_ message: String) { found.append(QAProblem(kind: .incompleteTarget, subject: target.id, message: message)) }
            guard let location = target.locations[app.id] else {
                problem("The target \(target.name) does not say where \(app.name) runs.")
                continue
            }
            switch appKind {
            case .web, .api:
                guard let text = location.url, let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                      let host = url.host, !host.isEmpty else {
                    problem("\(app.name) in the target \(target.name) needs an http or https address.")
                    continue
                }
            case .nativeMacOS:
                if (location.application?.bundleIdentifier ?? "").isEmpty { problem("\(app.name) in the target \(target.name) needs an installed application.") }
            }
        }
        return found
    }

    /// A step that is on a loop, or nil. Depth-first over every step, not only those reachable from the start.
    private func firstCycleNode() -> String? {
        var next: [String: [String]] = [:]
        for edge in edges { next[edge.from, default: []].append(edge.to) }
        var state: [String: Int] = [:]   // 1 = on the current line, 2 = done
        var found: String?
        func visit(_ id: String) {
            if found != nil { return }
            state[id] = 1
            for child in next[id] ?? [] {
                if state[child] == 1 { found = child; return }
                if state[child] == nil { visit(child) }
            }
            state[id] = 2
        }
        for node in nodes where state[node.id] == nil { visit(node.id) }
        return found
    }
}
