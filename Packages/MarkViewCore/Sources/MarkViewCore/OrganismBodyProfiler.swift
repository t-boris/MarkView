import Foundation

/// Sums the anatomy up for the reader: what kind of application it is, how large and how connected.
struct OrganismBodyProfiler {
    let index: OrganismModuleIndex
    let files: [OrganismFile]
    let organs: [String: OrganismOrganAnatomy]
    let channels: [OrganismProtocolChannel]
    let codeHints: [String: OrganismCodeHints]
    let messageBuses: [OrganismMessageBus]

    private var modules: [OrganismModule] { index.modules }
    private var totalLoc: Int { max(1, modules.reduce(0) { $0 + $1.loc }) }

    func profile(scope: OrganismSourceScope) -> OrganismBodyProfile {
        let archetype = OrganismArchetypeRules(modules: modules, files: files, organs: organs, codeHints: codeHints).archetype()
        let label = Self.displayLabel(archetype)
        let systems = systemBreakdown()
        let protocols = protocolBreakdown()
        let score = complexityScore(protocols: protocols)
        return OrganismBodyProfile(
            archetype: archetype, archetypeLabel: label,
            summary: "\(label) organized into " + composition(systemCount: systems.count, protocols: protocols, scope: scope),
            complexityScore: score, complexityBand: Self.complexityBand(score),
            systemBreakdown: systems, protocolBreakdown: protocols,
            excludedFilesCount: scope.excludedCount, excludedSummary: scope.excludedSummary,
            includesTestsAndDocs: scope.includesTestsAndDocs
        )
    }

    private func composition(systemCount: Int, protocols: [OrganismProtocolShare], scope: OrganismSourceScope) -> String {
        let protoNames = protocols.prefix(4).map(\.transport.displayName)
        let busPhrase = messageBuses.isEmpty ? "" : " " + messageBuses.map { "\($0.displayName) carries \($0.subjects.count) subjects between \($0.moduleIds.count) modules." }.joined(separator: " ")
        let protoPhrase = protoNames.isEmpty ? "isolated modules" : "\(channels.count) channels over \(protoNames.joined(separator: ", "))"
        let isProductionOnly = scope.includesTestsAndDocs == false && !scope.excludedSummary.hasPrefix("Showing all")
        let fileWord = isProductionOnly ? "production files" : "files"
        return "\(modules.count) modules (\(files.count) \(fileWord)) across \(systemCount) systems, linked by \(protoPhrase).\(busPhrase)"
    }

    private func systemBreakdown() -> [OrganismSystemShare] {
        let bySystem = Dictionary(grouping: modules) { organs[$0.id]?.system ?? .nervous }
        let total = totalLoc
        return OrganismPhysiologicalSystem.allCases.compactMap { system -> OrganismSystemShare? in
            guard let members = bySystem[system] else { return nil }
            let loc = members.reduce(0) { $0 + $1.loc }
            return OrganismSystemShare(
                system: system, organCount: members.count, fileCount: members.reduce(0) { $0 + $1.fileCount },
                loc: loc, percent: Int(((Double(loc) / Double(total)) * 100.0).rounded())
            )
        }.sorted { $0.loc != $1.loc ? $0.loc > $1.loc : $0.system.rawValue < $1.system.rawValue }
    }

    private func protocolBreakdown() -> [OrganismProtocolShare] {
        var vesselCounts: [OrganismTransportProtocol: Int] = [:], signalCounts: [OrganismTransportProtocol: Int] = [:]
        for channel in channels {
            vesselCounts[channel.primaryProtocol, default: 0] += 1
            signalCounts[channel.primaryProtocol, default: 0] += channel.signalCount
        }
        // Bus traffic is counted by module pair and by delivery: it has no import edge of its own.
        for bus in messageBuses {
            let deliveries = bus.deliveries.filter { $0.sourceModuleId != $0.targetModuleId }
            vesselCounts[.messageBus, default: 0] += Set(deliveries.map { "\($0.sourceModuleId)->\($0.targetModuleId)" }).count
            signalCounts[.messageBus, default: 0] += bus.deliveries.count
        }
        return OrganismTransportProtocol.allCases.compactMap { proto -> OrganismProtocolShare? in
            let count = vesselCounts[proto] ?? 0
            guard count > 0 else { return nil }
            return OrganismProtocolShare(transport: proto, vesselCount: count, signalCount: signalCounts[proto] ?? 0)
        }.sorted { lhs, rhs in
            lhs.vesselCount != rhs.vesselCount ? lhs.vesselCount > rhs.vesselCount
                : (lhs.signalCount != rhs.signalCount ? lhs.signalCount > rhs.signalCount : lhs.transport.rawValue < rhs.transport.rawValue)
        }
    }

    private func complexityScore(protocols: [OrganismProtocolShare]) -> Int {
        guard !modules.isEmpty else { return 0 }
        let nonInProc = protocols.filter { $0.transport != .inProcess }.count
        let langs = Set(files.map(\.language).filter { $0 != "unknown" }).count
        let raw = min(35.0, log2(1.0 + Double(totalLoc) / 200.0) * 4.5)
            + min(25.0, log2(1.0 + Double(modules.count)) * 5.2)
            + min(20.0, log2(1.0 + Double(channels.count)) * 3.8)
            + min(12.0, Double(nonInProc) * 3.0)
            + min(8.0, Double(max(0, langs - 1)) * 2.5)
        return min(100, max(1, Int(raw.rounded())))
    }

    private static func complexityBand(_ score: Int) -> String {
        if score < 25 { return "Compact" }
        if score < 50 { return "Moderate" }
        return score < 75 ? "Complex" : "Large System"
    }

    private static func displayLabel(_ archetype: OrganismApplicationArchetype) -> String {
        switch archetype {
        case .desktopApp: return "Native Desktop Application"
        case .webApp: return "Web Application"
        case .backendService: return "Backend Service"
        case .cliOrTool: return "CLI & Automation Tool"
        case .library: return "Core Library / SDK"
        case .hybridSystem: return "Hybrid Full-Stack System"
        }
    }
}
