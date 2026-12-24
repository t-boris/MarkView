import Foundation

/// Every vessel of one analysis, imported and synthesized.
struct OrganismVesselSet {
    let all: [OrganismModuleVessel]
    private let syntheticById: [String: OrganismSyntheticVessel]
    private let pairs: Set<String>

    init(imported: [OrganismModuleVessel], synthetic: [OrganismSyntheticVessel]) {
        all = imported + synthetic.map(\.vessel)
        syntheticById = Dictionary(uniqueKeysWithValues: synthetic.map { ($0.vessel.id, $0) })
        pairs = Set(all.filter { $0.sourceModuleId != $0.targetModuleId }
            .map { "\($0.sourceModuleId)->\($0.targetModuleId)" })
    }

    /// What detection already settled about a synthesized vessel.
    func synthetic(_ id: String) -> OrganismSyntheticVessel? { syntheticById[id] }

    func hasReverse(_ vessel: OrganismModuleVessel) -> Bool {
        pairs.contains("\(vessel.targetModuleId)->\(vessel.sourceModuleId)")
    }
}

/// Turns each vessel into a channel: which protocol it carries, how it flows and what travels on it.
struct OrganismChannelClassifier {
    let index: OrganismModuleIndex
    let organs: [String: OrganismOrganAnatomy]
    let signals: OrganismModuleSignals
    let scan: OrganismChannelScanCache
    let vessels: OrganismVesselSet

    func channels() -> [OrganismProtocolChannel] {
        vessels.all.sorted { $0.id < $1.id }.map(channel(for:))
    }

    private func channel(for vessel: OrganismModuleVessel) -> OrganismProtocolChannel {
        if let synthetic = vessels.synthetic(vessel.id) { return runtimeChannel(for: vessel, known: synthetic) }
        return resolved(vessel, carrying: rankedProtocols(vessel))
    }

    private func elements(of vessel: OrganismModuleVessel, primary: OrganismTransportProtocol) -> [OrganismChannelFlowElement] {
        var collector = OrganismChannelElementCollector(
            vessel: vessel, primary: primary, targetModule: index.moduleById[vessel.targetModuleId],
            scan: scan, targetFunctions: index.functionsByModule[vessel.targetModuleId] ?? []
        )
        return collector.collect()
    }

    private func system(for proto: OrganismTransportProtocol, of vessel: OrganismModuleVessel) -> OrganismPhysiologicalSystem {
        let source = organs[vessel.sourceModuleId]?.system
        let target = organs[vessel.targetModuleId]?.system
        switch proto {
        case .bridge, .httpRpc, .grpc, .messageBus: return .circulatory
        case .storage: return .digestive
        case .ipcQueue: return target == .muscular ? .muscular : .circulatory
        case .inProcess:
            if target == .skeletal { return .skeletal }
            return source == .sensory ? .sensory : .nervous
        }
    }

    /// The channel of a vessel whose protocol its detection already settled.
    private func runtimeChannel(for vessel: OrganismModuleVessel, known: OrganismSyntheticVessel) -> OrganismProtocolChannel {
        OrganismProtocolChannel(
            vesselId: vessel.id, sourceModuleId: vessel.sourceModuleId, targetModuleId: vessel.targetModuleId,
            primaryProtocol: known.transport, detectedProtocols: [known.transport],
            physiologicalSystem: system(for: known.transport, of: vessel),
            payloadLabel: known.payloadLabel, signalCount: max(1, vessel.distinctLineCount),
            isBidirectional: vessels.hasReverse(vessel) || known.isBidirectional,
            channelKind: .runtimeProtocol,
            flowingElements: elements(of: vessel, primary: known.transport)
        )
    }

    private static let runtimeElementKinds: Set<String> = ["call", "http", "grpc", "bridge", "ipc", "sql", "event"]

    /// What actually travels on the vessel: elements of its protocol, resolved calls, or only imports.
    private func resolved(_ vessel: OrganismModuleVessel, carrying ranked: [OrganismTransportProtocol]) -> OrganismProtocolChannel {
        var primary = ranked.first ?? .inProcess
        var detected = ranked.isEmpty ? [.inProcess] : ranked
        var signalCount = max(1, vessel.distinctLineCount)
        var flowing = elements(of: vessel, primary: primary)
        let channelKind: OrganismChannelKind
        if flowing.contains(where: { Self.runtimeElementKinds.contains($0.kind) }) {
            channelKind = primary == .inProcess ? .runtimeCall : .runtimeProtocol
        } else if let calls = scan.calls[vessel.sourceModuleId]?[vessel.targetModuleId] {
            flowing = calls
            primary = .inProcess
            detected = [.inProcess]
            signalCount = calls.count
            channelKind = .runtimeCall
        } else {
            channelKind = .staticImport
        }

        let label = OrganismPayloadLabel(
            primary: primary, channelKind: channelKind, signalCount: signalCount,
            targetName: index.moduleById[vessel.targetModuleId]?.name
        )
        return OrganismProtocolChannel(
            vesselId: vessel.id, sourceModuleId: vessel.sourceModuleId, targetModuleId: vessel.targetModuleId,
            primaryProtocol: primary, detectedProtocols: detected,
            physiologicalSystem: system(for: primary, of: vessel),
            payloadLabel: label.text(for: flowing),
            signalCount: signalCount,
            isBidirectional: vessels.hasReverse(vessel) || primary == .bridge,
            channelKind: channelKind,
            flowingElements: flowing
        )
    }

    // MARK: - Protocol Ranking

    private static let priority: [OrganismTransportProtocol] = [.grpc, .bridge, .httpRpc, .messageBus, .ipcQueue, .storage, .inProcess]

    private func rankedProtocols(_ vessel: OrganismModuleVessel) -> [OrganismTransportProtocol] {
        var scores = evidenceScores(vessel)
        addTargetScores(vessel, to: &scores)
        return scores.filter { $0.value >= 4 }.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return (Self.priority.firstIndex(of: lhs.key) ?? 99) < (Self.priority.firstIndex(of: rhs.key) ?? 99)
        }.map(\.key)
    }

    private func evidenceScores(_ vessel: OrganismModuleVessel) -> [OrganismTransportProtocol: Int] {
        var scores: [OrganismTransportProtocol: Int] = [:]
        for ev in vessel.evidence {
            let snippetSignals = OrganismModuleSignals.protocolSignals(in: ev.snippet, filePath: ev.sourceFilePath)
            for (proto, val) in snippetSignals where proto != .inProcess {
                scores[proto, default: 0] += val * 4
            }
            for (proto, val) in signals.fileProtocols[ev.targetFilePath] ?? [:] where proto != .inProcess {
                scores[proto, default: 0] += min(6, val * 2)
            }
        }
        return scores
    }

    /// Words of the target's path that suggest a protocol.
    private struct PathHint: Sendable {
        let transport: OrganismTransportProtocol
        let points: Int
        let words: [String]
    }

    private static let pathHints: [PathHint] = [
        PathHint(transport: .grpc, points: 9, words: ["grpc", "proto"]),
        PathHint(transport: .bridge, points: 9, words: ["bridge", "webview"]),
        PathHint(transport: .httpRpc, points: 7, words: ["http", "rest", "stripe", "api"]),
        PathHint(transport: .ipcQueue, points: 7, words: ["runner", "subprocess", "terminal", "queue", "socket", "ipc"]),
        PathHint(transport: .messageBus, points: 8, words: ["nats", "kafka", "eventing", "eventbus", "pubsub"]),
        PathHint(transport: .storage, points: 8, words: ["db", "database", "store", "storage", "sql", "repo"]),
    ]

    /// What a carrier or an executor adds for each protocol its own code speaks.
    private static let circulatoryPoints: [(transport: OrganismTransportProtocol, points: Int)] = [
        (.bridge, 6), (.grpc, 6), (.httpRpc, 5), (.ipcQueue, 5), (.messageBus, 5),
    ]
    private static let muscularPoints: [(transport: OrganismTransportProtocol, points: Int)] = [
        (.ipcQueue, 6), (.httpRpc, 5),
    ]

    private func addTargetScores(_ vessel: OrganismModuleVessel, to scores: inout [OrganismTransportProtocol: Int]) {
        let targetSystem = organs[vessel.targetModuleId]?.system
        let targetProtocols = signals.moduleProtocols[vessel.targetModuleId] ?? [:]
        if targetSystem == .digestive { scores[.storage, default: 0] += 8 }
        if let targetPath = index.moduleById[vessel.targetModuleId]?.modulePath.lowercased() {
            for hint in Self.pathHints where hint.words.contains(where: { targetPath.contains($0) }) {
                scores[hint.transport, default: 0] += hint.points
            }
        }
        if targetSystem == .circulatory { add(Self.circulatoryPoints, spokenIn: targetProtocols, to: &scores) }
        if targetSystem == .muscular { add(Self.muscularPoints, spokenIn: targetProtocols, to: &scores) }
        if isWebViewDelivery(vessel) { scores[.bridge, default: 0] += 6 }
        if isPlainReference(to: targetSystem, speaking: targetProtocols) { scores.removeAll() }
    }

    /// A reference to shared types is a reference, whatever protocol those types describe; so is one to
    /// foundation code that speaks neither gRPC nor the bridge.
    private func isPlainReference(
        to targetSystem: OrganismPhysiologicalSystem?,
        speaking protocols: [OrganismTransportProtocol: Int]
    ) -> Bool {
        if targetSystem == .connective { return true }
        return targetSystem == .skeletal && (protocols[.grpc] ?? 0) == 0 && (protocols[.bridge] ?? 0) == 0
    }

    private func add(
        _ points: [(transport: OrganismTransportProtocol, points: Int)],
        spokenIn protocols: [OrganismTransportProtocol: Int],
        to scores: inout [OrganismTransportProtocol: Int]
    ) {
        for entry in points where (protocols[entry.transport] ?? 0) > 0 {
            scores[entry.transport, default: 0] += entry.points
        }
    }

    /// A bridge module calling into an interface module.
    private func isWebViewDelivery(_ vessel: OrganismModuleVessel) -> Bool {
        organs[vessel.sourceModuleId]?.system == .circulatory
            && (signals.moduleProtocols[vessel.sourceModuleId]?[.bridge] ?? 0) > 0
            && organs[vessel.targetModuleId]?.system == .sensory
    }
}
