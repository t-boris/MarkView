
/// Which files the organism was built from, as the body profile reports it.
struct OrganismSourceScope {
    let excludedCount: Int
    let excludedSummary: String
    let includesTestsAndDocs: Bool?
}

/// One enrichment pass of a program model: the anatomy is put together step by step from the module signals.
struct OrganismEnrichment {
    private let model: OrganismProgramModel
    /// Source texts by normalized relative path.
    private let files: [String: String]
    private let scope: OrganismSourceScope
    private let index: OrganismModuleIndex
    private let signals: OrganismModuleSignals

    init(model: OrganismProgramModel, files: [String: String], scope: OrganismSourceScope) {
        self.model = model
        self.files = files
        self.scope = scope
        index = OrganismModuleIndex(model: model)
        signals = OrganismModuleSignals(files: model.files, texts: files)
    }

    func enrichedModel() -> OrganismProgramModel {
        // Publish/subscribe traffic: publishers and subscribers share only a subject string, so no import shows it.
        let code = OrganismMessageCodeIndex(model: model, files: files)
        let messaging = OrganismMessagingAnalyzer.analyzeWithDefinitions(model: model, files: files, code: code)

        // Synthesize cross-boundary bridge & proto vessels where static imports cannot cross language boundaries.
        var detector = OrganismBridgeVesselDetector(
            index: index, files: files, codeHints: signals.codeHints, existingVessels: model.moduleVessels
        )
        let vessels = OrganismVesselSet(imported: model.moduleVessels, synthetic: detector.detect())

        let organBuilder = OrganismOrganBuilder(index: index, signals: signals, busSubjectModuleIds: messaging.subjectModuleIds)
        var organs = organBuilder.organs(vessels: vessels.all)

        var enriched = model
        code.attachBehavior(to: &enriched.functions)
        let classifier = OrganismChannelClassifier(
            index: index, organs: organs, signals: signals,
            scan: OrganismChannelScanCache(files: files, functions: enriched.functions),
            vessels: vessels
        )
        let channels = classifier.channels()
        foldChannelProtocols(channels, into: &organs)

        let exchanges = externalExchanges(organs: organs, bus: messaging.buses.first)
        if enriched.sourceGroups == nil && enriched.anatomy?.organGroups == nil && !files.isEmpty {
            enriched.sourceGroups = SourceCodeIndex.analyze(texts: files).groups
        }
        let organGroups = OrganismOrganGrouping.group(model: enriched)
        for group in organGroups {
            for moduleId in group.moduleIds { organs[moduleId]?.groupId = group.id }
        }
        var discovery = OrganismVitalFlowDiscovery(index: index, organs: organs, externalExchanges: exchanges)
        let vitalFlows = discovery.flows(vessels: vessels.all, channels: channels)
        let profiler = OrganismBodyProfiler(
            index: index, files: model.files, organs: organs, channels: channels,
            codeHints: signals.codeHints, messageBuses: messaging.buses
        )
        let security = OrganismSecurityAnalyzer.analyze(model: model, files: files, externalExchanges: exchanges)

        enriched.moduleVessels = vessels.all
        enriched.anatomy = OrganismAnatomy(
            profile: profiler.profile(scope: scope), organs: organs, channels: channels, vitalFlows: vitalFlows,
            spineAxis: [], bodyBounds: OrganismBodyEnvelope(center: .zero, radii: OrganismVec3(x: 12, y: 16, z: 10)),
            externalExchanges: exchanges,
            security: security,
            organGroups: organGroups,
            messageBuses: messaging.buses.isEmpty ? nil : messaging.buses
        )
        let sites = OrganismSystemSites.scan(model: enriched, files: files, calls: code)
        enriched.anatomy?.sites = sites
        return enriched
    }

    /// Ranks each organ's protocols again with the traffic of its channels counted in.
    private func foldChannelProtocols(_ channels: [OrganismProtocolChannel], into organs: inout [String: OrganismOrganAnatomy]) {
        var incident: [String: [OrganismTransportProtocol: Int]] = [:]
        for channel in channels {
            let count = max(1, channel.signalCount)
            incident[channel.sourceModuleId, default: [:]][channel.primaryProtocol, default: 0] += count
            incident[channel.targetModuleId, default: [:]][channel.primaryProtocol, default: 0] += count
        }
        for moduleId in organs.keys {
            guard var organ = organs[moduleId] else { continue }
            var merged = signals.moduleProtocols[moduleId] ?? [:]
            for (proto, count) in incident[moduleId] ?? [:] where proto != .inProcess {
                merged[proto, default: 0] += count * 2
            }
            organ.dominantProtocols = OrganismOrganTraits.rankDominantProtocols(from: merged, system: organ.system)
            organs[moduleId] = organ
        }
    }

    /// The boundary exchanges, with the message queue named after the bus the code talks to.
    private func externalExchanges(
        organs: [String: OrganismOrganAnatomy],
        bus: OrganismMessageBus?
    ) -> [OrganismExternalExchange] {
        let detector = OrganismExternalExchangeDetector(organs: organs, files: files, codeHints: signals.codeHints)
        var exchanges = detector.exchanges(in: model.files)
        if let bus, let position = exchanges.firstIndex(where: { $0.id == "ext:message-queue" }) {
            exchanges[position].peerName = "\(bus.displayName) Server"
            exchanges[position].transport = .messageBus
            exchanges[position].dataFormat = "\(bus.subjects.count) subjects"
        }
        return exchanges
    }
}
