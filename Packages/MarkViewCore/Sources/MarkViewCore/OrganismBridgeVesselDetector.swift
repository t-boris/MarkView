
/// A vessel no import shows, with the protocol it is known to carry.
struct OrganismSyntheticVessel {
    let vessel: OrganismModuleVessel
    let transport: OrganismTransportProtocol
    let isBidirectional: Bool
    let payloadLabel: String
}

/// Finds the runtime connections that cross a language boundary: web view bridges and protobuf contracts.
struct OrganismBridgeVesselDetector {
    private let index: OrganismModuleIndex
    private let files: [String: String]
    private let codeHints: [String: OrganismCodeHints]
    private let existingPairs: Set<String>
    private var addedPairs = Set<String>()
    private var results: [OrganismSyntheticVessel] = []

    init(index: OrganismModuleIndex, files: [String: String], codeHints: [String: OrganismCodeHints], existingVessels: [OrganismModuleVessel]) {
        self.index = index
        self.files = files
        self.codeHints = codeHints
        existingPairs = Set(existingVessels.map { "\($0.sourceModuleId)->\($0.targetModuleId)" })
    }

    mutating func detect() -> [OrganismSyntheticVessel] {
        detectWebViewBridges()
        detectProtoContracts()
        return results
    }

    // MARK: - Swift / Native WebView Bridge <-> Web JS Bridge modules

    private static let hostPatterns = ["WKWebView", "WKScriptMessageHandler", "TypedWebBridge", "WebViewBridge", "evaluateJavaScript", "callAsyncJavaScript", "JS.call", "mvBridge", "ipcMain", "contextBridge"]
    private static let webPatterns = ["mvBridge", "webkit.messageHandlers", "window.webkit", "postMessage(", "ipcRenderer"]

    private mutating func detectWebViewBridges() {
        let candidates = nativeBridgeCandidates()
        let webModules = index.modules.filter { (codeHints[$0.id]?.webBridgeJS ?? 0) > 0 }.sorted { $0.id < $1.id }
        guard !candidates.isEmpty && !webModules.isEmpty else { return }
        let dedicatedHosts = candidates.filter { isDedicatedBridge($0.id) }
        let hosts = dedicatedHosts.isEmpty ? Array(candidates.prefix(2)) : dedicatedHosts
        for host in hosts { connect(host: host, to: webModules) }
    }

    /// Native modules that talk to a web view, the dedicated bridge declarations first.
    private func nativeBridgeCandidates() -> [OrganismModule] {
        index.modules
            .filter { (codeHints[$0.id]?.webBridgeNative ?? 0) > 0 }
            .sorted { lhs, rhs in
                let lDed = isDedicatedBridge(lhs.id) ? 1 : 0
                let rDed = isDedicatedBridge(rhs.id) ? 1 : 0
                if lDed != rDed { return lDed > rDed }
                let lScore = codeHints[lhs.id]?.webBridgeNative ?? 0
                let rScore = codeHints[rhs.id]?.webBridgeNative ?? 0
                return lScore != rScore ? lScore > rScore : lhs.id < rhs.id
            }
    }

    private mutating func connect(host: OrganismModule, to webModules: [OrganismModule]) {
        let hostEvidence = evidenceLines(in: host.id, patterns: Self.hostPatterns, limit: 6)
        guard !hostEvidence.isEmpty else { return }
        for webModule in webModules where host.id != webModule.id {
            guard claimPair(host.id, webModule.id) else { continue }
            let targetFile = firstFile(in: webModule.id, holding: Self.webPatterns)
                ?? (index.filesByModule[webModule.id]?.first?.filePath ?? webModule.modulePath)
            results.append(OrganismSyntheticVessel(
                vessel: Self.vessel(from: host.id, to: webModule.id, hits: hostEvidence, targetFile: targetFile),
                transport: .bridge, isBidirectional: true, payloadLabel: "WebView JS Bridge"
            ))
        }
    }

    private func isDedicatedBridge(_ id: String) -> Bool {
        let names = (index.packagesByModule[id] ?? []) + (index.functionsByModule[id] ?? []).map(\.qualifiedName)
        let roles: Set<String> = ["bridge", "bridges", "webview"]
        return names.contains { name in !roles.isDisjoint(with: OrganismTextScan.identifierTokens(name)) }
    }

    // MARK: - Protobuf / gRPC modules referenced by gRPC clients/servers without static import edges

    private mutating func detectProtoContracts() {
        let protoModules = index.modules.filter { module in
            (index.filesByModule[module.id] ?? []).contains { $0.filePath.lowercased().hasSuffix(".proto") }
        }
        for protoModule in protoModules.sorted(by: { $0.id < $1.id }) {
            connectUsers(of: protoModule)
        }
    }

    private mutating func connectUsers(of protoModule: OrganismModule) {
        guard let targetFile = sortedFiles(in: protoModule.id).first(where: { $0.language == "proto" })?.filePath
            ?? sortedFiles(in: protoModule.id).first(where: { $0.filePath.hasSuffix(".proto") })?.filePath else { return }
        for module in index.modules.sorted(by: { $0.id < $1.id }) where module.id != protoModule.id {
            let hints = codeHints[module.id] ?? OrganismCodeHints()
            guard hints.grpcClient > 0 || hints.grpcServer > 0, claimPair(module.id, protoModule.id) else { continue }
            let hits = evidenceLines(in: module.id, patterns: ["grpc", "proto"], limit: 4)
            guard !hits.isEmpty else { continue }
            results.append(OrganismSyntheticVessel(
                vessel: Self.vessel(from: module.id, to: protoModule.id, hits: hits, targetFile: targetFile),
                transport: .grpc, isBidirectional: false, payloadLabel: "gRPC / Protobuf Contract"
            ))
        }
    }

    // MARK: - Evidence

    /// True once for a pair of modules that no vessel joins yet, in either direction.
    private mutating func claimPair(_ source: String, _ target: String) -> Bool {
        let pairKey = "\(source)->\(target)", reverseKey = "\(target)->\(source)"
        guard !existingPairs.contains(pairKey), !existingPairs.contains(reverseKey) else { return false }
        return addedPairs.insert(pairKey).inserted
    }

    private struct Hit {
        let filePath: String
        let line: Int
        let snippet: String
    }

    private static func vessel(from source: String, to target: String, hits: [Hit], targetFile: String) -> OrganismModuleVessel {
        let evidence = hits.map {
            OrganismDependencyEvidence(sourceFilePath: $0.filePath, targetFilePath: targetFile, line: $0.line, snippet: $0.snippet, confidence: .inferred)
        }
        let distinct = Set(evidence.map { "\($0.sourceFilePath):\($0.line)" }).count
        return OrganismModuleVessel(
            id: "vessel:\(source)->\(target)", ends: .init(sourceModuleId: source, targetModuleId: target),
            confidence: .inferred, distinctLineCount: max(1, distinct), evidence: evidence
        )
    }

    private func sortedFiles(in moduleId: String) -> [OrganismFile] {
        (index.filesByModule[moduleId] ?? []).sorted { $0.filePath < $1.filePath }
    }

    private func evidenceLines(in moduleId: String, patterns: [String], limit: Int) -> [Hit] {
        var hits: [Hit] = []
        for file in sortedFiles(in: moduleId) {
            guard let text = files[file.filePath] else { continue }
            Self.appendHits(from: text, filePath: file.filePath, patterns: patterns, limit: limit, to: &hits)
            if hits.count >= limit { return hits }
        }
        return hits
    }

    private static func appendHits(from text: String, filePath: String, patterns: [String], limit: Int, to hits: inout [Hit]) {
        for (idx, rawLine) in RevisionFileContent.normalizedLines(text).enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("//") || trimmed.hasPrefix("#") { continue }
            guard patterns.contains(where: { trimmed.localizedCaseInsensitiveContains($0) }) else { continue }
            hits.append(Hit(filePath: filePath, line: idx + 1, snippet: trimmed.count > 140 ? String(trimmed.prefix(137)) + "..." : trimmed))
            if hits.count >= limit { return }
        }
    }

    private func firstFile(in moduleId: String, holding patterns: [String]) -> String? {
        sortedFiles(in: moduleId).first { file in
            files[file.filePath].map { OrganismTextScan.containsAny($0, patterns) } ?? false
        }?.filePath
    }
}
