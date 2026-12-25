
/// What is known of one module when its physiological system is chosen.
struct OrganismModuleEvidence {
    let module: OrganismModule
    let files: [OrganismFile]
    let hints: OrganismCodeHints
    let protocols: [OrganismTransportProtocol: Int]
    let inDegree: Int
    let outDegree: Int
    let definesBusSubjects: Bool
}

/// Chooses the physiological system of a module by adding up what its path, its code and its place
/// among the other modules say. The order of the steps is part of the rules: later ones read earlier scores.
struct OrganismSystemClassifier {
    private let evidence: OrganismModuleEvidence
    private var scores: [OrganismPhysiologicalSystem: Double] = Dictionary(
        uniqueKeysWithValues: OrganismPhysiologicalSystem.allCases.map { ($0, 0.0) }
    )

    private init(evidence: OrganismModuleEvidence) {
        self.evidence = evidence
    }

    static func system(for evidence: OrganismModuleEvidence) -> OrganismPhysiologicalSystem {
        // What an adapter uses inside (a table, a sign-in) does not change what it is: its siblings get one system.
        if OrganismSystemVocabulary.isAdapterByPlace(evidence.module.modulePath) { return .respiratory }
        var classifier = OrganismSystemClassifier(evidence: evidence)
        classifier.scorePath()
        classifier.scoreNames()
        classifier.scoreInterfaceCode()
        classifier.scoreStorageAndProcessCode()
        classifier.scoreTransport()
        classifier.scoreContracts()
        classifier.scoreSecurityAndOutsideReach()
        classifier.scoreSharedGround()
        classifier.scoreEntryPoints()
        return classifier.verdict()
    }

    private var hints: OrganismCodeHints { evidence.hints }

    private func score(_ system: OrganismPhysiologicalSystem) -> Double { scores[system] ?? 0 }

    private mutating func add(_ points: Double, to system: OrganismPhysiologicalSystem) {
        scores[system, default: 0] += points
    }

    // MARK: - Path and Names

    private mutating func scorePath() {
        let lowerPath = evidence.module.modulePath.lowercased()
        if lowerPath.contains("/views/") || lowerPath.hasPrefix("views/") || lowerPath.hasSuffix("/views") || lowerPath == "views" {
            add(8.0, to: .sensory)
        }
        if lowerPath.contains("/bridge") || lowerPath == "bridge" { add(8.5, to: .circulatory) }
        if lowerPath.contains("resources/editor") { add(7.5, to: .sensory) }
        if lowerPath.contains("packages/") && lowerPath.contains("core") { add(6.5, to: .skeletal) }
    }

    private static let containerSegments: Set<String> = [
        "pkg", "src", "internal", "sources", "packages", "go", "app", "apps", "main",
    ]

    /// The words of the module's own folder weigh more than those of the folders around it. `packages/auth/src` is `auth`:
    /// a folder that only holds the code does not name the module.
    private mutating func scoreNames() {
        let segments = evidence.module.modulePath.split(separator: "/").map(String.init)
        let naming = segments.filter { !Self.containerSegments.contains($0.lowercased()) }
        scoreTokens(OrganismTextScan.pathTokens(naming.last ?? segments.last ?? evidence.module.name), weight: 1.6)
        for segment in naming.dropLast() { scoreTokens(OrganismTextScan.pathTokens(segment), weight: 0.7) }
    }

    private mutating func scoreTokens(_ tokens: [String], weight: Double) {
        for token in tokens {
            for rule in OrganismSystemVocabulary.all where rule.matches(token) {
                add(rule.points * weight, to: rule.system)
            }
        }
    }

    // MARK: - Code

    private mutating func scoreInterfaceCode() {
        if hints.swiftUIOrAppKit > 0 { add(min(6.0, Double(hints.swiftUIOrAppKit) * 1.4), to: .sensory) }
        if hints.webFrontend > 0 { add(min(5.5, Double(hints.webFrontend) * 1.2), to: .sensory) }
        if hints.httpServer > 0 { add(min(6.5, Double(hints.httpServer) * 1.6) * serverWeight, to: .sensory) }
    }

    /// A module is an entry layer when serving requests is much of what it does, not when one file of many does it.
    private var serverWeight: Double {
        min(1.0, hints.share(hints.httpServerFiles) / 0.34)
    }

    private mutating func scoreStorageAndProcessCode() {
        if hints.sqlDatabase > 0 { add(min(7.0, Double(hints.sqlDatabase) * 1.8), to: .digestive) }
        if hints.fileStorage > 0 && hints.sqlDatabase == 0 { add(min(3.5, Double(hints.fileStorage) * 0.9), to: .digestive) }
        if hints.subprocessOrPTY > 0 { add(min(6.5, Double(hints.subprocessOrPTY) * 1.6), to: .muscular) }
        if hints.exportOrPDF > 0 { add(min(3.5, Double(hints.exportOrPDF) * 1.1), to: .muscular) }
    }

    /// Using a transport does not make a module transport, however much of its code talks through it: a service
    /// that lives on a bus is still a service. Transport is a module made to carry messages, which its name or the
    /// subjects it defines say; the share of its files that speak the protocol only strengthens that.
    private mutating func scoreTransport() {
        if evidence.definesBusSubjects { add(7.0, to: .circulatory) }
        guard score(.circulatory) > 0 else { return }
        let bridgeShare = hints.share(hints.bridgeFiles)
        if bridgeShare >= 0.34 { add(6.5 * bridgeShare, to: .circulatory) }
        let grpcShare = hints.share(hints.grpcFiles)
        if grpcShare >= 0.5 { add(4.5 * grpcShare, to: .circulatory) }
        let busShare = hints.share(hints.busFiles)
        if busShare >= 0.5 { add(4.5 * busShare, to: .circulatory) }
        if hints.mcpOrJsonRpc > 0 {
            let mcpShare = Double(hints.mcpOrJsonRpc) / 2.0 / Double(max(1, hints.fileCount))
            add(min(4.0, Double(hints.mcpOrJsonRpc) * 1.1) * max(0.2, min(1.0, mcpShare)), to: .circulatory)
        }
    }

    private mutating func scoreContracts() {
        let generatedShare = hints.share(hints.generatedFiles)
        if generatedShare >= 0.5 { add(9.0 * generatedShare, to: .connective) }
        let typeShare = hints.share(hints.typeOnlyFiles)
        if typeShare >= 0.5 { add(5.0 * typeShare, to: .connective) }
    }

    private var clientShare: Double { hints.share(hints.httpClientFiles) }
    private var externalShare: Double { hints.share(hints.externalFiles) }

    private mutating func scoreSecurityAndOutsideReach() {
        // Security code named as such needs a third of its files to confirm it; unnamed, at least half.
        let securityShare = hints.share(hints.securityFiles)
        if securityShare >= (score(.immune) > 0 ? 0.34 : 0.5) { add(min(5.0, 6.0 * securityShare), to: .immune) }

        if clientShare >= 0.25 && hints.httpServer == 0 { add(min(6.0, 8.0 * clientShare), to: .respiratory) }
        if externalShare >= 0.34 { add(min(4.0, 5.0 * externalShare), to: .respiratory) }
    }

    // MARK: - Place Among the Other Modules

    /// Something many modules depend on and that depends on little is shared ground: types when it reads as types,
    /// foundation otherwise.
    private mutating func scoreSharedGround() {
        let ownPurposes: [OrganismPhysiologicalSystem] = [.digestive, .immune, .respiratory, .circulatory]
        guard !ownPurposes.contains(where: { score($0) >= 5.5 }) else { return }
        let inDegree = evidence.inDegree, outDegree = evidence.outDegree
        if inDegree >= 3 && Double(inDegree) >= Double(max(1, outDegree)) * 2.0 {
            add(outDegree == 0 ? 8.5 : 6.5, to: sharedGround)
        } else if inDegree >= 2 && outDegree == 0 && score(.muscular) < 5.0 {
            add(5.0, to: sharedGround)
        }
    }

    /// A shared module that reaches outside the repository is an adapter the others go through.
    private var sharedGround: OrganismPhysiologicalSystem {
        if score(.connective) >= 4.0 { return .connective }
        let reachesOutside = hints.httpServer == 0 && (clientShare >= 0.1 || externalShare >= 0.1)
        return reachesOutside ? .respiratory : .skeletal
    }

    private mutating func scoreEntryPoints() {
        let entryPoints = evidence.module.entryPoints
        if entryPoints.contains(where: { $0.kind == "handler" }) {
            scoreHandlers()
        } else if entryPoints.contains(where: { $0.kind == "programEntry" }) && evidence.inDegree == 0 && evidence.outDegree > 0 {
            let isFacingOutwards = hints.httpServer > 0 || hints.swiftUIOrAppKit > 0 || hints.cliArgs > 0
            add(3.0, to: isFacingOutwards ? .sensory : .nervous)
        }
        if evidence.files.allSatisfy({ $0.language == "unknown" }) {
            add(6.0, to: .skeletal)
        }
    }

    private mutating func scoreHandlers() {
        if hints.httpServer > 0 {
            add(max(1.0, 3.5 * serverWeight), to: .sensory)
        } else if hints.swiftUIOrAppKit > 0 || hints.webFrontend > 0 || hints.cliArgs > 0 {
            add(3.5, to: .sensory)
        } else {
            // Handlers of messages and callbacks, with nothing a person or another program enters through, are
            // the logic of a service.
            add(3.5, to: .nervous)
        }
    }

    // MARK: - Verdict

    private static let tieOrder: [OrganismPhysiologicalSystem] = [
        .nervous, .skeletal, .sensory, .circulatory, .digestive, .muscular, .immune, .connective, .respiratory,
    ]

    private func verdict() -> OrganismPhysiologicalSystem {
        var bestSystem: OrganismPhysiologicalSystem = .nervous
        var bestScore = -1.0
        for system in Self.tieOrder where score(system) > bestScore {
            bestScore = score(system)
            bestSystem = system
        }
        return bestScore > 0.0 ? bestSystem : unscoredVerdict()
    }

    private func unscoredVerdict() -> OrganismPhysiologicalSystem {
        if evidence.outDegree == 0 && evidence.inDegree >= 2 { return .skeletal }
        let callsOut = evidence.inDegree == 0 && evidence.outDegree > 0
        if callsOut && (evidence.protocols[.httpRpc] ?? 0) > 0 { return .sensory }
        return .nervous
    }
}
