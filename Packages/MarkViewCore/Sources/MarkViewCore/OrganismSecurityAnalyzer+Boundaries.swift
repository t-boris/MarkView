import Foundation

extension OrganismSecurityAnalyzer {
    /// Assesses every external boundary against the detected controls: exposed first,
    /// then partial, then protected, each group by peer name.
    static func assess(
        _ exchanges: [OrganismExternalExchange],
        against controls: [OrganismSecurityControl]
    ) -> [OrganismBoundarySecurityAssessment] {
        let protectedKinds = Dictionary(uniqueKeysWithValues: rules.map { ($0.id, $0.peerKindsProtected) })
        let assessments = exchanges.map { exchange in
            let applicable = controls.filter { protectedKinds[$0.id]?.contains(exchange.peerKind) ?? false }
            return assessment(of: exchange, controls: effectiveControls(for: exchange, among: applicable))
        }
        let statusRank: [OrganismBoundaryProtectionStatus: Int] = [.exposed: 0, .partial: 1, .protected: 2]
        return assessments.sorted { lhs, rhs in
            let lr = statusRank[lhs.status] ?? 9
            let rr = statusRank[rhs.status] ?? 9
            return lr != rr ? lr < rr : lhs.peerName < rhs.peerName
        }
    }

    /// Controls in the handler modules; for a user or browser surface without any,
    /// the global perimeter ones (CSP or sandbox in editor resources).
    private static func effectiveControls(
        for exchange: OrganismExternalExchange,
        among applicable: [OrganismSecurityControl]
    ) -> [OrganismSecurityControl] {
        let modules = Set(exchange.connectedModuleIds)
        let direct = applicable.filter { $0.moduleIds.contains(where: { modules.contains($0) }) }
        guard direct.isEmpty else { return direct }
        guard exchange.peerKind == .user || exchange.peerKind == .browser else { return [] }
        return applicable.filter { $0.category == .perimeterIsolation }
    }

    private static func assessment(
        of exchange: OrganismExternalExchange,
        controls: [OrganismSecurityControl]
    ) -> OrganismBoundarySecurityAssessment {
        let status = evaluateBoundaryStatus(exchange: exchange, controls: controls)
        let gap: String?
        switch status {
        case .protected: gap = nil
        case .partial: gap = partialGapDescription(for: exchange.peerKind, controls: controls)
        case .exposed: gap = exposedGapDescription(for: exchange.peerKind)
        }
        return OrganismBoundarySecurityAssessment(
            exchangeId: exchange.id,
            peerName: exchange.peerName,
            peerKind: exchange.peerKind,
            direction: exchange.direction,
            status: status,
            controlIds: controls.map(\.id),
            connectedModuleIds: exchange.connectedModuleIds,
            gapSummary: gap
        )
    }

    private static func evaluateBoundaryStatus(
        exchange: OrganismExternalExchange,
        controls: [OrganismSecurityControl]
    ) -> OrganismBoundaryProtectionStatus {
        guard !controls.isEmpty else { return .exposed }
        // Internal channels count as protected by any control; an outward boundary
        // needs two, or one of the categories that is enough on its own.
        guard let sufficient = sufficientCategories(for: exchange.peerKind) else { return .protected }
        let hasSufficient = controls.contains { sufficient.contains($0.category) }
        return controls.count >= 2 || hasSufficient ? .protected : .partial
    }

    private static func sufficientCategories(for peerKind: OrganismExternalPeerKind) -> Set<OrganismSecurityCategory>? {
        switch peerKind {
        case .networkClient: return [.authAccess]
        case .externalApi: return [.authAccess, .secretsCrypto]
        case .user, .browser: return [.inputValidation]
        case .database, .filesystem, .mcp, .queue, .subprocess: return nil
        }
    }

    private static func exposedGapDescription(for peerKind: OrganismExternalPeerKind) -> String {
        switch peerKind {
        case .networkClient:
            return "No authentication, origin/CORS check, TLS, or input schema guard detected on connected handler modules."
        case .externalApi:
            return "Outbound external API calls detected without explicit credential vaulting, TLS enforcement, or egress allowlist."
        case .database:
            return "Database access detected without explicit parameterized query bindings or secret management in connected modules."
        case .filesystem:
            return "Filesystem access detected without explicit path-traversal containment or private POSIX file permissions."
        case .mcp, .queue:
            return "IPC / agent channel exposed without explicit authentication, schema validation, or 0600 socket permissions."
        case .subprocess:
            return "Subprocess execution detected without explicit argument-array guard, timeout cap, or output limit."
        case .user, .browser:
            return "User/browser input surface detected without explicit CSP, HTML sanitization, or bridge contract validation."
        }
    }

    private static func partialGapDescription(
        for peerKind: OrganismExternalPeerKind,
        controls: [OrganismSecurityControl]
    ) -> String {
        let existing = controls.map(\.title).joined(separator: ", ")
        switch peerKind {
        case .networkClient:
            return "Has \(existing), but no explicit authentication / authorization or rate-limit guard was detected statically."
        case .externalApi:
            return "Has \(existing), but no explicit credential vault (Keychain/SecretManager) or egress allowlist was detected on this module."
        default:
            return "Has \(existing); consider adding layered input validation or access control on this boundary."
        }
    }
}
