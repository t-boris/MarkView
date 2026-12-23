import Foundation

extension OrganismRevisionDiffAnalyzer {
    static func diffChannels(
        baseModel: OrganismProgramModel,
        targetModel: OrganismProgramModel
    ) -> [OrganismChannelDiff] {
        let baseChById = Dictionary(uniqueKeysWithValues: (baseModel.anatomy?.channels ?? []).map { ($0.vesselId, $0) })
        let targetChById = Dictionary(uniqueKeysWithValues: (targetModel.anatomy?.channels ?? []).map { ($0.vesselId, $0) })
        let baseVById = Dictionary(uniqueKeysWithValues: baseModel.moduleVessels.map { ($0.id, $0) })
        let targetVById = Dictionary(uniqueKeysWithValues: targetModel.moduleVessels.map { ($0.id, $0) })
        var namesById: [String: String] = [:]
        for mod in baseModel.modules { namesById[mod.id] = mod.name }
        for mod in targetModel.modules { namesById[mod.id] = mod.name }

        var result = paired(baseVById, targetVById).compactMap { vId, pair -> OrganismChannelDiff? in
            let bCh = baseChById[vId]
            let tCh = targetChById[vId]
            let status: OrganismDiffStatus
            switch pair {
            case .added: status = .added
            case .removed: status = .removed
            case .kept:
                guard bCh?.primaryProtocol != tCh?.primaryProtocol || bCh?.channelKind != tCh?.channelKind else {
                    return nil
                }
                status = .modified
            }

            let ref = pair.current
            return OrganismChannelDiff(
                vesselId: vId,
                sourceModuleId: ref.sourceModuleId,
                targetModuleId: ref.targetModuleId,
                sourceName: namesById[ref.sourceModuleId] ?? ref.sourceModuleId,
                targetName: namesById[ref.targetModuleId] ?? ref.targetModuleId,
                status: status,
                protocolBefore: bCh?.primaryProtocol,
                protocolAfter: tCh?.primaryProtocol,
                channelKind: tCh?.channelKind ?? bCh?.channelKind,
                lineDelta: (pair.target?.distinctLineCount ?? 0) - (pair.base?.distinctLineCount ?? 0)
            )
        }

        result.sort { lhs, rhs in
            let lr = statusRank(lhs.status)
            let rr = statusRank(rhs.status)
            if lr != rr { return lr < rr }
            return lhs.vesselId < rhs.vesselId
        }
        return result
    }

    static func diffExternalExchanges(
        baseModel: OrganismProgramModel,
        targetModel: OrganismProgramModel
    ) -> [OrganismExchangeDiff] {
        let baseById = Dictionary(uniqueKeysWithValues: (baseModel.anatomy?.externalExchanges ?? []).map { ($0.id, $0) })
        let targetById = Dictionary(uniqueKeysWithValues: (targetModel.anatomy?.externalExchanges ?? []).map { ($0.id, $0) })

        return paired(baseById, targetById).compactMap { exId, pair -> OrganismExchangeDiff? in
            let status: OrganismDiffStatus
            switch pair {
            case .added: status = .added
            case .removed: status = .removed
            case .kept(let before, let after):
                guard before.direction != after.direction || before.dataFormat != after.dataFormat else { return nil }
                status = .modified
            }
            let ref = pair.current
            return OrganismExchangeDiff(
                exchangeId: exId, peerName: ref.peerName, direction: ref.direction,
                status: status, dataFormat: ref.dataFormat
            )
        }
    }

    static func diffSecurity(
        baseModel: OrganismProgramModel,
        targetModel: OrganismProgramModel
    ) -> OrganismSecurityDiff? {
        guard let bSec = baseModel.anatomy?.security, let tSec = targetModel.anatomy?.security else {
            return nil
        }
        let bControls = Dictionary(uniqueKeysWithValues: bSec.controls.map { ($0.id, $0) })
        let tControls = Dictionary(uniqueKeysWithValues: tSec.controls.map { ($0.id, $0) })
        let addedIds = tControls.keys.filter { bControls[$0] == nil }.sorted()
        let removedIds = bControls.keys.filter { tControls[$0] == nil }.sorted()
        let movement = boundaryMovement(base: bSec, target: tSec)

        var parts: [String] = []
        if !addedIds.isEmpty { parts.append("+\(addedIds.count) controls") }
        if !removedIds.isEmpty { parts.append("-\(removedIds.count) controls") }
        if !movement.exposed.isEmpty { parts.append("\(movement.exposed.count) newly exposed") }
        if !movement.protected.isEmpty { parts.append("\(movement.protected.count) newly protected") }

        return OrganismSecurityDiff(
            addedControlIds: addedIds,
            removedControlIds: removedIds,
            addedControlTitles: addedIds.compactMap { tControls[$0]?.title },
            removedControlTitles: removedIds.compactMap { bControls[$0]?.title },
            newlyExposedBoundaries: movement.exposed,
            newlyProtectedBoundaries: movement.protected,
            summary: parts.isEmpty ? "No security posture changes" : parts.joined(separator: " · ")
        )
    }

    /// Names of the peers whose boundary became exposed or protected in the target.
    private static func boundaryMovement(
        base: OrganismSecurityPosture,
        target: OrganismSecurityPosture
    ) -> (exposed: [String], protected: [String]) {
        let before = Dictionary(uniqueKeysWithValues: base.boundaryAssessments.map { ($0.exchangeId, $0) })
        let after = Dictionary(uniqueKeysWithValues: target.boundaryAssessments.map { ($0.exchangeId, $0) })
        var exposed: [String] = []
        var protected: [String] = []
        for (exId, assessment) in after.sorted(by: { $0.key < $1.key }) {
            let previous = before[exId]?.status
            if assessment.status == .exposed && previous != .exposed {
                exposed.append(assessment.peerName)
            } else if assessment.status == .protected && previous != .protected {
                protected.append(assessment.peerName)
            }
        }
        return (exposed, protected)
    }
}
