import Foundation

/// The traits of an organ that follow from its system.
enum OrganismOrganTraits {
    static func anatomicalZone(module: OrganismModule, system: OrganismPhysiologicalSystem, hints: OrganismCodeHints) -> String {
        switch system {
        case .sensory: return sensoryZone(modulePath: module.modulePath, hints: hints)
        case .nervous, .circulatory: return "thoracic"
        case .skeletal: return "axialSpine"
        case .digestive: return "visceral"
        case .muscular, .respiratory: return "lateralEffector"
        case .immune: return "dermal"
        case .connective: return "axialSpine"
        }
    }

    /// Looks and styling sit on the skin; the rest of the interface sits in the head.
    private static func sensoryZone(modulePath: String, hints: OrganismCodeHints) -> String {
        let tokens = Set(OrganismTextScan.pathTokens(modulePath))
        if tokens.contains("css") || tokens.contains("appearance") || tokens.contains("themes")
            || (hints.webFrontend > 0 && tokens.contains("editor")) { return "dermal" }
        return "cranial"
    }

    static func restingPulseRateHz(system: OrganismPhysiologicalSystem, weight: Double) -> Double {
        let range: (Double, Double)
        switch system {
        case .circulatory: range = (1.15, 1.65)
        case .sensory: range = (0.85, 1.30)
        case .nervous: range = (0.75, 1.15)
        case .muscular: range = (0.65, 1.05)
        case .digestive: range = (0.45, 0.75)
        case .skeletal, .connective: range = (0.30, 0.50)
        case .immune: range = (0.55, 0.85)
        case .respiratory: range = (0.70, 1.10)
        }
        return ((range.0 + (range.1 - range.0) * weight) * 100.0).rounded() / 100.0
    }

    static func rankDominantProtocols(from counts: [OrganismTransportProtocol: Int], system: OrganismPhysiologicalSystem) -> [OrganismTransportProtocol] {
        let nonInProcess = counts.filter { $0.key != .inProcess && $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }
            .map(\.key)
        if !nonInProcess.isEmpty { return Array(nonInProcess.prefix(3)) }
        return system == .digestive ? [.storage, .inProcess] : [.inProcess]
    }
}
