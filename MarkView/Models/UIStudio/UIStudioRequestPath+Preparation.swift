import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The decision for a request (pass it, answer it from the simulation, prepare rules for it) and the preparation of unknown
/// requests, with the rules that arrive after their page rendered (BUG-074, BUG-089).
extension StudioRequestPath {
    /// The session's decision for any request, from the page or from the server: pass it to its address, answer it from
    /// the simulation, or prepare rules for it.
    func route(_ http: StudioHTTPRequest, source: StudioRequestSource, reply: @escaping (StudioReply) -> Void) {
        let request = RoutedRequest(http: http, source: source, shown: shownAddress(http.url),
                                    contract: StudioRoute.contractKey(method: http.method, url: http.url, appOrigin: session.appOrigin?.text))
        if let headers = passThroughHeaders(for: request) {
            log(request, outcome: "allowed", status: nil)
            return reply(.pass(adding: headers))
        }
        // The Electron preload bridge (REQ-016) is a logical address: it is never polled.
        if !StudioIPC.isIPC(http.url), channels.poll(http, source: source.transport, shown: request.shown, reply: { reply(.respond($0)) }) { return }
        switch simulate(http) {
        case .respond(let response, _):
            log(request, outcome: "simulated", status: response.status)
            reply(.respond(response))
        case .unsupported(let contract, let reason):
            session.noteDependency(StudioDependency(id: contract, mode: .unsupported, note: reason + " are not simulated."))
            log(request.replacing(contract: contract), outcome: "unsupported", status: 501)
            reply(.respond(.unsupported(contract, reason: reason)))
            session.updateReadiness()
        case .unknown(let contract):
            let unknown = request.replacing(contract: contract)
            log(unknown, outcome: "preparing", status: nil)
            prepare(unknown, reply: reply)
        }
    }

    /// Prepares the rule for a page request nothing waits for, so that the client's next try is answered.
    func prepareForNextTry(_ http: StudioHTTPRequest, contract: String) {
        prepare(RoutedRequest(http: http, source: .page, shown: shownAddress(http.url), contract: contract)) { _ in }
    }

    private func shownAddress(_ url: URL) -> String {
        session.redactor.redact(text: StudioConnections.redact(url.absoluteString, hashes: session.secretHashes))
    }

    /// The headers to add when `request` goes to its address; nil when the simulation decides it.
    private func passThroughHeaders(for request: RoutedRequest) -> [String: String]? {
        let http = request.http, source = request.source
        let sameServer = source == .page && (StudioBridge.Origin(url: http.url).map { session.appOrigin?.sameServer($0) == true } ?? false)
        if sameServer && StudioConnectionPolicy.isFrameworkRequest(http.url, headers: http.headers) {
            return StudioConnectionPolicy.frameworkRequestHeaders
        }
        guard isAllowedThrough(http, source: source, sameServer: sameServer) else { return nil }
        if !sameServer { session.noteDependency(StudioDependency(id: request.contract, mode: .allowed, note: "Allowed by the connection policy.")) }
        return [:]
    }

    /// The server's connections are switched by the person (Simulated or Real), not by the page's allowed addresses.
    private func isAllowedThrough(_ http: StudioHTTPRequest, source: StudioRequestSource, sameServer: Bool) -> Bool {
        if sameServer {
            if session.ownsServer && session.target?.usesIsolatedBackend == true { return true }
            if StudioConnectionPolicy.isDevelopmentResource(http.url, appFolder: session.appFolder) { return true }
        }
        // The Electron preload bridge (REQ-016) is a logical address: always simulated, never passed through.
        return source == .page && !StudioIPC.isIPC(http.url)
            && session.spec.allowedRequests.contains { StudioRoute.allows($0, url: http.url, appOrigin: session.appOrigin?.text) }
    }

    private func log(_ request: RoutedRequest, outcome: String, status: Int?) {
        log(StudioSession.RequestRecord(method: request.http.method, url: request.shown, contract: request.contract, outcome: outcome,
                                        status: status, transport: request.source.transport))
    }

    /// An unknown request (SIM-07): the assistant prepares rules for it within the session's limits; the request waits for
    /// them or ends in a controlled error. It never goes to a real service.
    private func prepare(_ request: RoutedRequest, reply: @escaping (StudioReply) -> Void) {
        let generation = session.simulator.generation
        let baseContext = preparationContext(for: request)
        let preparer = makePreparer()
        let asked = Date()
        session.updateReadiness()
        session.startPartTask { session in
            var context = baseContext
            // A page's request answers within `provisionalAfter` seconds, whatever the preparation needs (BUG-089); the rule that
            // arrives later loads the page again once. Requests of the development server keep waiting: it renders from them.
            let pending = WaitingRequest(request: request, generation: generation, asked: asked, answer: StudioReplyOnce(reply))
            let provisionalTimer = self.provisionalAnswerTimer(for: pending)
            defer { provisionalTimer?.cancel() }
            let http = request.http
            if request.source.variable == nil, let hint = await self.handlerHint(for: http) {
                context.handlerFile = hint.file
                context.handlerText = hint.text
            }
            // A request whose endpoint a group of the application's map is preparing waits for that group (REQ-014).
            await session.mapping.waitForEndpoint(http.method, url: http.url)
            // A request to a service that is being prepared waits for it: that preparation often registers this rule too.
            if let group = context.group {
                await session.preparation.waitForGroup(group)
                guard !session.closed else { return pending.answer(.dropped("closed")) }
                if self.answerFromRules(pending) { return session.updateReadiness() }
            }
            // A rule belongs to the environment: it is registered even when the scenario changed while it was prepared (BUG-089).
            let outcome = await session.preparation.resolve(context, generation: generation, preparer: preparer,
                                                            currentGeneration: { generation },
                                                            commit: { session.commit($0) })
            guard !session.closed else { return pending.answer(.dropped("closed")) }
            let registered = self.finish(pending, outcome: outcome)
            if self.provisional[generation]?.contains(request.contract) == true {
                self.provisionalEnded(request.contract, generation: generation, registered: registered)
            }
            session.updateReadiness()
        }
    }

    /// What the assistant is shown of the request, with secrets redacted and a long body cut.
    private func preparationContext(for request: RoutedRequest) -> StudioPreparationContext {
        let http = request.http, hashes = session.secretHashes
        var body = http.body.map { session.redactor.redact(body: StudioConnections.redact($0, hashes: hashes)) }
        if let text = body, text.count > 4_000 { body = String(text.prefix(4_000)) }
        let headers = session.redactor.redact(headers: http.headers).mapValues { StudioConnections.redact($0, hashes: hashes) }
        return StudioPreparationContext(contract: request.contract, method: http.method, url: request.shown, headers: headers, body: body,
                                        attempt: 1, problems: [], serverVariable: request.source.variable,
                                        group: StudioBridge.Origin(url: http.url)?.text)
    }

    /// Answers a page's request "preparing" when its rule takes too long; nil for a request of the server.
    private func provisionalAnswerTimer(for pending: WaitingRequest) -> Task<Void, Never>? {
        let request = pending.request, generation = pending.generation
        guard request.source.variable == nil else { return nil }
        return session.startPartTask { session in
            try? await Task.sleep(nanoseconds: UInt64(Self.provisionalAfter * 1_000_000_000))
            guard !Task.isCancelled, !session.closed, session.simulator.generation == generation,
                  pending.answer.reply(.respond(.preparing(request.contract))) else { return }
            self.provisional[generation, default: []].insert(request.contract)
            self.log(request, outcome: "preparing", status: 503)
            session.sessionLog.add(.notice, "\(request.contract) has no rule yet: the page got a 503 \"preparing\" after \(Int(Self.provisionalAfter)) s and is loaded again when the rule is ready")
        }
    }

    /// Answers from a rule that was registered while the request waited, in the generation it was asked in.
    private func answerFromRules(_ pending: WaitingRequest) -> Bool {
        guard session.simulator.generation == pending.generation, case .respond(let response, _) = simulate(pending.request.http) else { return false }
        answerSimulated(pending, with: response)
        noteLateRules(source: pending.request.source, asked: pending.asked)
        return true
    }

    private func answerSimulated(_ pending: WaitingRequest, with response: StudioSimResponse) {
        log(pending.request, outcome: "simulated", status: response.status)
        pending.answer(.respond(response))
    }

    /// Answers a request by what came of its preparation; true when its rules were registered.
    private func finish(_ pending: WaitingRequest, outcome: StudioPreparationOutcome) -> Bool {
        let contract = pending.request.contract
        switch outcome {
        case .registered:
            if pending.answer.delivered {
                // The page was answered "preparing": it is loaded again and then served from this rule.
            } else if session.simulator.generation != pending.generation {
                pending.answer(.dropped("stale"))
            } else if case .respond(let response, _) = simulate(pending.request.http) {
                answerSimulated(pending, with: response)
            } else {
                pending.answer(.respond(.unresolved(contract, reason: "the rules registered for it do not answer this request.")))
            }
            noteLateRules(source: pending.request.source, asked: pending.asked)
            return true
        case .unsupported(let reason):
            session.noteDependency(StudioDependency(id: contract, mode: .unsupported, note: reason))
            pending.answer(.respond(.unsupported(contract, reason: reason)))
        case .stale:
            pending.answer(.dropped("stale"))
        default:
            let reason = session.preparation.records[contract]?.message ?? "it could not be prepared."
            session.noteDependency(StudioDependency(id: contract, mode: .unresolved, note: reason))
            pending.answer(.respond(.unresolved(contract, reason: reason)))
        }
        return false
    }

    /// Prepares the rule for a request a scenario names although no rule serves it (a context change). It waits for the preparation,
    /// which has its own deadlines, and returns whether a rule now serves the request. There is no real request to show the assistant,
    /// only its method and address; the rule is prepared from the application's code like any other.
    func prepareNamedRequest(method: String, path: String) async -> Bool {
        let text = path.hasPrefix("/") ? (session.appOrigin?.text ?? "") + path : path
        guard let url = URL(string: text), url.host != nil else { return false }
        let generation = session.simulator.generation
        let contract = StudioRoute.contractKey(method: method, url: url, appOrigin: session.appOrigin?.text)
        let shown = session.redactor.redact(text: StudioConnections.redact(url.absoluteString, hashes: session.secretHashes))
        let context = StudioPreparationContext(contract: contract, method: method.uppercased(), url: shown, headers: [:], body: nil, attempt: 1,
                                               problems: [], group: StudioBridge.Origin(url: url)?.text)
        session.showBusyDetail("Preparing the rule for \(contract)")
        if let group = context.group { await session.preparation.waitForGroup(group) }
        let outcome = await session.preparation.resolve(context, generation: generation, preparer: makePreparer(), currentGeneration: { generation },
                                                commit: { [weak self] proposal in self?.session.commit(proposal) ?? ["The session is closed."] })
        guard !session.closed else { return false }
        if case .registered = outcome { session.updateReadiness(); return session.spec.rules.contains { $0.method.uppercased() == method.uppercased() && $0.path == path } }
        let reason = session.preparation.records[contract]?.message ?? "it could not be prepared."
        session.sessionLog.add(.preparation, problem: true, "The rule for \(contract) could not be prepared for the scenario: \(reason)")
        return false
    }

    /// A request that was answered "preparing" has its rule (or has none): once every such request of the generation has ended and
    /// one of them has a rule, the page is loaded again so that it renders with the real answers (BUG-089). Text typed into the
    /// page since its route is never thrown away: the banner offers the reload instead.
    private func provisionalEnded(_ contract: String, generation: Int, registered: Bool) {
        provisional[generation]?.remove(contract)
        if registered { provisionalReady.insert(generation) }
        guard provisional[generation]?.isEmpty ?? true, provisionalReady.contains(generation), session.simulator.generation == generation,
              !session.closed, session.appURL != nil else { return }
        provisionalReady.remove(generation)
        session.startPartTask { session in
            let typed = await Self.hasTypedSinceRoute(session)
            guard !session.closed, session.simulator.generation == generation else { return }
            if typed {
                session.sessionLog.add(.notice, "Rules arrived for requests the page was answered \"preparing\"; text was typed into the page, so it is not reloaded by itself (Reload in the banner)")
                self.rulesArrivedLate = true
            } else {
                session.sessionLog.add(.notice, "Rules arrived for requests the page was answered \"preparing\"; the page is loaded again once to render with them")
                session.reloadPage()
            }
        }
    }

    func routeHandlers() async -> [StudioRouteHandler] {
        if let routeIndex { return routeIndex }
        let root = session.root, folder = session.appFolder
        let found = await Task.detached(priority: .utility) { StudioRouteScanner.scan(project: root, appFolder: folder) }.value
        routeIndex = found
        return found
    }

    /// The handler that serves a page request to the application's own origin, with the start of its text (redacted): the
    /// agent is told where to look instead of searching the project, which took it a minute or more (BUG-089).
    private func handlerHint(for http: StudioHTTPRequest) async -> (file: String, text: String)? {
        guard let app = session.appURL, let host = http.url.host, host == app.host, http.url.port == app.port else { return nil }
        let handlers = await routeHandlers()
        guard let handler = StudioRouteScanner.handler(for: http.method, path: http.url.path, in: handlers) else { return nil }
        let file = session.root.appendingPathComponent(handler.file)
        let text = await Task.detached(priority: .utility) { () -> String in
            do {
                let handle = try FileHandle(forReadingFrom: file)
                // Closing a handle that was only read from loses nothing when it fails.
                defer { try? handle.close() }
                return String(decoding: try handle.read(upToCount: 6_000) ?? Data(), as: UTF8.self)
            } catch {
                // Without the start of its text the agent is still told which file serves the request.
                AppLog.store.debug("UIStudio: a route handler could not be read: \(error.localizedDescription)")
                return ""
            }
        }.value
        return (handler.file, session.redactor.redact(text: text))
    }

    /// The project's assistant, read-only, preparing rules against the environment as it is now.
    func makePreparer() -> StudioCLIPreparer {
        let relative = session.appFolder.standardizedFileURL.path.dropFirst(session.root.path.count).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let services = session.windowServices
        return StudioCLIPreparer(project: session.root, appFolder: relative, spec: session.simulator.spec) { [weak services] input, output, cost in
            // task: a hop onto the main actor from the preparer's callback; it never suspends
            Task { @MainActor in services?.studioRecordUsage(input, output, cost) }
        }
    }

    /// How long a server request may wait for its rules before its page has most likely rendered without them: an
    /// application gives its own calls a deadline of a few seconds (vivaa: 5 s).
    static let lateRules: TimeInterval = 3

    /// How long a page's request waits for its rule to be prepared before it gets the "preparing" answer (BUG-089); a variable
    /// so that a test can shorten it.
    static var provisionalAfter: TimeInterval = 8

    /// A server request whose rules arrived after its page rendered without them (BUG-074): the page reloads once so it
    /// renders with the simulation, unless the person typed into it; then the banner offers Reload.
    private func noteLateRules(source: StudioRequestSource, asked: Date) {
        guard source.variable != nil, Date().timeIntervalSince(asked) > Self.lateRules, !session.closed, session.appURL != nil else { return }
        let generation = session.simulator.generation
        guard reloadedForRules != generation else { return }
        reloadedForRules = generation
        session.startPartTask { session in
            let typed = await Self.hasTypedSinceRoute(session)
            guard !session.closed, session.simulator.generation == generation else { return }
            let late = "Rules for a request of the server arrived after its page had rendered without them"
            if typed {
                session.sessionLog.add(.notice, late + "; text was typed into the page, so it is not reloaded by itself (Reload in the banner)")
                self.rulesArrivedLate = true
            } else {
                session.sessionLog.add(.notice, late + "; the page is loaded again once to render with them")
                session.reloadPage()
            }
        }
    }

    /// Whether the person typed into the page since its route. A page that cannot say is taken as untouched, and is loaded again.
    private static func hasTypedSinceRoute(_ session: StudioSession) async -> Bool {
        do {
            return try await session.call("return !!(window.__markviewStudio && window.__markviewStudio.typedSinceRoute && window.__markviewStudio.typedSinceRoute());") as? Bool ?? false
        } catch {
            AppLog.bridge.debug("UIStudio: the page did not say whether text was typed into it: \(error.localizedDescription)")
            return false
        }
    }
}

/// A request the session decides about, with the form of it that is safe to show.
private struct RoutedRequest {
    let http: StudioHTTPRequest
    let source: StudioRequestSource
    let shown: String
    var contract: String

    /// The same request under the contract the simulation names it by.
    func replacing(contract: String) -> RoutedRequest {
        var request = self
        request.contract = contract
        return request
    }
}

/// An unknown request while its rule is prepared.
private struct WaitingRequest {
    let request: RoutedRequest
    let generation: Int
    let asked: Date
    let answer: StudioReplyOnce
}
