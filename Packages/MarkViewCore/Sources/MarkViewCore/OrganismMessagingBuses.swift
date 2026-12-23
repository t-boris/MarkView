import Foundation

/// Grouping the uses of subjects into buses, and pairing senders with listeners.
extension OrganismMessagingAnalyzer {

    private struct SubjectDraft {
        var symbol: String?
        var publishers: [OrganismMessageEndpoint] = []
        var subscribers: [OrganismMessageEndpoint] = []
        var seen = Set<String>()
    }

    static func buses(from occurrences: [Occurrence], model: OrganismProgramModel, use: TechnologyUse,
                      routeIndex: OrganismMessageCodeIndex) -> [OrganismMessageBus] {
        var functionsByFile: [String: [OrganismFunction]] = [:]
        for fn in model.functions { functionsByFile[fn.filePath, default: []].append(fn) }

        var drafts: [String: [String: SubjectDraft]] = [:]
        for occ in occurrences {
            let tech = use.technology(of: occ.file)
            var draft = drafts[tech]?[occ.pattern] ?? SubjectDraft()
            let key = "\(occ.role.rawValue)|\(occ.file.filePath)|\(occ.line)"
            guard draft.seen.insert(key).inserted else { continue }
            if draft.symbol == nil { draft.symbol = occ.symbol?.name }
            let endpoint = endpoint(for: occ, functions: functionsByFile[occ.file.filePath] ?? [], routeIndex: routeIndex)
            if occ.role == .subscribe { draft.subscribers.append(endpoint) } else { draft.publishers.append(endpoint) }
            drafts[tech, default: [:]][occ.pattern] = draft
        }

        return technologies.compactMap { tech in
            guard let techDrafts = drafts[tech.id], !techDrafts.isEmpty else { return nil }
            return bus(of: tech, drafts: techDrafts)
        }
    }

    private static func endpoint(for occ: Occurrence, functions: [OrganismFunction],
                                 routeIndex: OrganismMessageCodeIndex) -> OrganismMessageEndpoint {
        var endpoint = OrganismMessageEndpoint(
            role: occ.role, moduleId: occ.file.moduleId, fileId: occ.file.id, filePath: occ.file.filePath,
            line: occ.line,
            functionId: enclosingFunctionId(in: functions, line: occ.line),
            snippet: occ.snippet
        )
        endpoint.code = routeIndex.evidence(for: endpoint, symbol: occ.symbol)
        return endpoint
    }

    private static func enclosingFunctionId(in functions: [OrganismFunction], line: Int) -> String? {
        let enclosing = functions.filter { fn in
            let start = fn.sourceLocation.line
            return line >= start && line <= (fn.sourceLocation.endLine ?? start)
        }
        // The innermost function is the one that starts last; the first of equals wins.
        return enclosing.min { $0.sourceLocation.line > $1.sourceLocation.line }?.id
    }

    private static func bus(of tech: Technology, drafts: [String: SubjectDraft]) -> OrganismMessageBus {
        let subjects = drafts.sorted { $0.key < $1.key }.map { pattern, draft -> OrganismMessageSubject in
            var topic = OrganismMessageSubject(
                id: "subject:\(tech.id):\(pattern)", subject: pattern, symbol: draft.symbol,
                publishers: draft.publishers, subscribers: draft.subscribers
            )
            if pattern.hasPrefix("Dynamic · ") { topic.unresolved = true }
            return topic
        }
        let deliveries = buildDeliveries(subjects: subjects, technology: tech.id)
        var moduleIds = Set<String>()
        for subject in subjects {
            for ep in subject.publishers { moduleIds.insert(ep.moduleId) }
            for ep in subject.subscribers { moduleIds.insert(ep.moduleId) }
        }
        return OrganismMessageBus(
            id: "bus:\(tech.id)", technology: tech.id, displayName: tech.displayName,
            subjects: subjects, deliveries: deliveries, moduleIds: moduleIds.sorted()
        )
    }

    // MARK: - Subject Matching

    /// True when a message sent on `sent` reaches a listener on `listened`. Both may hold wildcards: `*` is one
    /// token (in a sent subject it stands for a value known only at run time) and `>` is one or more trailing tokens.
    public static func subjectMatches(sent: String, listened: String) -> Bool {
        if sent == listened { return true }
        if listened.split(separator: ".").dropLast().contains(">") { return false }
        let s = sent.split(separator: ".", omittingEmptySubsequences: false)
        let l = listened.split(separator: ".", omittingEmptySubsequences: false)
        var i = 0
        while i < s.count && i < l.count {
            let a = s[i], b = l[i]
            if b == ">" { return true }
            if a == ">" { return true }
            if a != b && a != "*" && b != "*" { return false }
            i += 1
        }
        return s.count == l.count
    }

    private static func buildDeliveries(subjects: [OrganismMessageSubject], technology: String) -> [OrganismMessageDelivery] {
        var deliveries: [OrganismMessageDelivery] = []
        var seen = Set<String>()
        let listening = subjects.filter { !$0.subscribers.isEmpty && $0.unresolved != true }
        for sent in subjects where !sent.publishers.isEmpty && sent.unresolved != true {
            for listened in listening where reaches(sent.subject, listened.subject, technology: technology) {
                appendDeliveries(from: sent, to: listened, seen: &seen, into: &deliveries)
            }
        }
        return deliveries
    }

    /// Only NATS gives wildcards a meaning; elsewhere the names must be equal.
    private static func reaches(_ sent: String, _ listened: String, technology: String) -> Bool {
        sent == listened || (technology == "nats" && subjectMatches(sent: sent, listened: listened))
    }

    private static func appendDeliveries(from sent: OrganismMessageSubject, to listened: OrganismMessageSubject,
                                         seen: inout Set<String>, into deliveries: inout [OrganismMessageDelivery]) {
        for pub in sent.publishers {
            for sub in listened.subscribers where canDeliver(from: pub, to: sub) {
                let key = "\(sent.id)|\(pub.fileId):\(pub.line)|\(listened.id)|\(sub.fileId):\(sub.line)"
                guard seen.insert(key).inserted else { continue }
                deliveries.append(OrganismMessageDelivery(
                    subjectId: sent.id, subscriptionId: listened.id,
                    subject: sent.subject, role: pub.role,
                    sourceModuleId: pub.moduleId, targetModuleId: sub.moduleId,
                    sourceFileId: pub.fileId, targetFileId: sub.fileId,
                    sourceFunctionId: pub.functionId, targetFunctionId: sub.functionId,
                    sourceLine: pub.line, targetLine: sub.line
                ))
            }
        }
    }

    /// A line does not deliver to itself, nor across two different known brokers.
    private static func canDeliver(from pub: OrganismMessageEndpoint, to sub: OrganismMessageEndpoint) -> Bool {
        if pub.filePath == sub.filePath && pub.line == sub.line { return false }
        guard let source = pub.code?.broker, let target = sub.code?.broker else { return true }
        return source == target
    }
}
