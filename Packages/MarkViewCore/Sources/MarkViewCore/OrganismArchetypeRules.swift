import Foundation

/// Decides what kind of application the code as a whole is.
struct OrganismArchetypeRules {
    let modules: [OrganismModule]
    let files: [OrganismFile]
    let organs: [String: OrganismOrganAnatomy]
    let codeHints: [String: OrganismCodeHints]

    private func total(_ hint: (OrganismCodeHints) -> Int) -> Int {
        codeHints.values.reduce(0) { $0 + hint($1) }
    }

    private var httpServerTotal: Int { total { $0.httpServer } }
    private var grpcTotal: Int { total { $0.grpcServer + $0.grpcClient } }

    private var webShare: Double {
        let webLanguages: Set<String> = ["html", "css", "scss", "javascript", "typescript"]
        return Double(files.filter { webLanguages.contains($0.language) }.count) / Double(max(1, files.count))
    }

    func archetype() -> OrganismApplicationArchetype {
        if total({ $0.swiftUIOrAppKit }) > 0 || total({ $0.webBridgeNative }) > 0 {
            return (httpServerTotal >= 4 && grpcTotal >= 4) ? .hybridSystem : .desktopApp
        }
        if httpServerTotal > 0 || grpcTotal > 0 { return backendArchetype() }
        if total({ $0.webFrontend }) > 0 && webShare >= 0.45 { return .webApp }
        return programArchetype()
    }

    private func backendArchetype() -> OrganismApplicationArchetype {
        let share = webShare
        let servesAWebFrontend = total { $0.webFrontend } >= 4 && share >= 0.25 && share <= 0.80
        return servesAWebFrontend ? .hybridSystem : .backendService
    }

    private func programArchetype() -> OrganismApplicationArchetype {
        let hasMain = codeHints.values.contains(where: \.isMainEntry) || modules.contains { !$0.entryPoints.isEmpty }
        let sqlTotal = total { $0.sqlDatabase }
        let runsThings = organs.values.contains { $0.system == .muscular }
        if total({ $0.cliArgs }) > 0 || (hasMain && sqlTotal == 0 && runsThings) { return .cliOrTool }
        if !hasMain { return .library }
        return sqlTotal > 0 ? .backendService : .cliOrTool
    }
}
