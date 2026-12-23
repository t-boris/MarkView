import Foundation

/// Turns a chosen path into the vital flow the organism animates.
struct OrganismVitalFlowBuilder {
    let index: OrganismModuleIndex
    let externalExchanges: [OrganismExternalExchange]

    func flow(number: Int, seed: OrganismFlowSeed, edges: [OrganismFlowEdge]) -> OrganismVitalFlow {
        let stepCount = max(1, edges.count)
        var steps: [OrganismVitalFlowStep] = [], involved = [seed.moduleId]
        var protocols: [OrganismTransportProtocol] = [], seenProtocols = Set<OrganismTransportProtocol>()

        for (position, edge) in edges.enumerated() {
            steps.append(step(along: edge, position: position, stepCount: stepCount, seedFilePath: seed.filePath))
            if !involved.contains(edge.targetId) { involved.append(edge.targetId) }
            if seenProtocols.insert(edge.channel.primaryProtocol).inserted { protocols.append(edge.channel.primaryProtocol) }
        }

        let endId = edges.last?.targetId ?? seed.moduleId
        let cycleSec = ((min(9.0, max(3.2, 1.8 + Double(steps.count) * 1.15))) * 10.0).rounded() / 10.0
        let trigger = inboundTrigger(of: seed.moduleId)

        return OrganismVitalFlow(
            id: "flow:\(number):\(seed.moduleId)->\(endId)", title: title(of: seed, endingAt: endId),
            entryPointName: seed.entryPointName,
            entryModuleId: seed.moduleId, entryFilePath: seed.filePath, entryLine: max(1, seed.line),
            protocols: protocols, involvedModuleIds: involved, steps: steps, cycleDurationSec: cycleSec,
            inboundExchangeId: trigger, outboundExchangeIds: outboundExchangeIds(of: Set(involved), trigger: trigger)
        )
    }

    private func moduleName(_ moduleId: String) -> String {
        index.moduleById[moduleId]?.name ?? moduleId
    }

    private func title(of seed: OrganismFlowSeed, endingAt endId: String) -> String {
        let startName = moduleName(seed.moduleId)
        let path = "\(startName) → \(moduleName(endId))"
        return (seed.entryPointName == startName || seed.entryPointName.isEmpty) ? path : "\(seed.entryPointName): \(path)"
    }

    private func step(along edge: OrganismFlowEdge, position: Int, stepCount: Int, seedFilePath: String) -> OrganismVitalFlowStep {
        let ev = edge.vessel?.evidence.first
        let sourcePath = ev?.sourceFilePath ?? (index.filesByModule[edge.channel.sourceModuleId]?.first?.filePath ?? seedFilePath)
        let targetPath = ev?.targetFilePath ?? (index.filesByModule[edge.targetId]?.first?.filePath ?? "")
        let line = max(1, ev?.line ?? 1)
        let fromFileId = sourcePath.isEmpty ? nil : OrganismModelBuilder.fileId(for: sourcePath)
        let toFileId = targetPath.isEmpty ? nil : OrganismModelBuilder.fileId(for: targetPath)
        let fromFnId = fromFileId.flatMap { Self.matchingFunctionId(in: index.functionsByFile[$0] ?? [], atLine: line) }
        let toFnId = toFileId.flatMap { (index.functionsByFile[$0] ?? []).first?.id }
        return OrganismVitalFlowStep(
            index: position, fromModuleId: edge.channel.sourceModuleId, toModuleId: edge.targetId,
            fromFileId: fromFileId, toFileId: toFileId, fromFunctionId: fromFnId, toFunctionId: toFnId,
            vesselId: edge.channel.vesselId, transport: edge.channel.primaryProtocol, actionLabel: actionLabel(of: edge),
            sourcePath: sourcePath, line: line,
            startPhase: ((Double(position) / Double(stepCount)) * 1000.0).rounded() / 1000.0,
            endPhase: ((Double(position + 1) / Double(stepCount)) * 1000.0).rounded() / 1000.0
        )
    }

    private static func matchingFunctionId(in functions: [OrganismFunction], atLine line: Int) -> String? {
        if let enclosing = functions.first(where: { $0.sourceLocation.line <= line && line <= ($0.sourceLocation.endLine ?? $0.sourceLocation.line) }) {
            return enclosing.id
        }
        return functions.first(where: \.isEntryPoint)?.id ?? functions.first?.id
    }

    private func actionLabel(of edge: OrganismFlowEdge) -> String {
        let fromName = moduleName(edge.channel.sourceModuleId)
        let toName = moduleName(edge.targetId)
        switch edge.channel.primaryProtocol {
        case .bridge: return "Bridge \(fromName) ↔ \(toName)"
        case .grpc: return "gRPC call → \(toName)"
        case .httpRpc: return "HTTP request → \(toName)"
        case .storage: return "Persist / query \(toName)"
        case .ipcQueue: return "IPC dispatch → \(toName)"
        case .messageBus: return "Publish → \(toName)"
        case .inProcess: return "Invoke \(toName)"
        }
    }

    // MARK: - Boundary Exchanges

    private func inboundTrigger(of moduleId: String) -> String? {
        externalExchanges
            .filter { ($0.direction == .inbound || $0.direction == .bidirectional) && $0.connectedModuleIds.contains(moduleId) }
            .sorted { Self.triggerRank($0.peerKind) > Self.triggerRank($1.peerKind) }
            .first?.id
    }

    private func outboundExchangeIds(of involved: Set<String>, trigger: String?) -> [String] {
        externalExchanges.compactMap { exchange -> String? in
            guard exchange.direction == .outbound || exchange.direction == .bidirectional else { return nil }
            guard exchange.id != trigger || exchange.peerKind == .database || exchange.peerKind == .externalApi else { return nil }
            return !Set(exchange.connectedModuleIds).isDisjoint(with: involved) ? exchange.id : nil
        }
    }

    private static func triggerRank(_ kind: OrganismExternalPeerKind) -> Int {
        switch kind {
        case .user: return 6
        case .networkClient: return 5
        case .browser: return 4
        case .mcp: return 3
        case .queue: return 2
        default: return 1
        }
    }
}
