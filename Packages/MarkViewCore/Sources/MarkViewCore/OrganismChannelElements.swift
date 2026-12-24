import Foundation

/// Collects what flows along one vessel: calls, endpoints and queries, or the imports when nothing runs (DEC-018).
struct OrganismChannelElementCollector {
    let vessel: OrganismModuleVessel
    let primary: OrganismTransportProtocol
    let targetModule: OrganismModule?
    let scan: OrganismChannelScanCache
    let targetFunctions: [OrganismFunction]

    private var elements: [OrganismChannelFlowElement] = []
    private var seen = Set<String>()

    init(
        vessel: OrganismModuleVessel,
        primary: OrganismTransportProtocol,
        targetModule: OrganismModule?,
        scan: OrganismChannelScanCache,
        targetFunctions: [OrganismFunction]
    ) {
        self.vessel = vessel
        self.primary = primary
        self.targetModule = targetModule
        self.scan = scan
        self.targetFunctions = targetFunctions
    }

    mutating func collect() -> [OrganismChannelFlowElement] {
        let imports = collectFromEvidence()
        collectCallSites(of: imports)
        collectTargetOperations()
        collectStaticReferences()
        return elements
    }

    /// Where an element was seen.
    private struct Site {
        let source: String
        let target: String
        let line: Int
        let snippet: String

        init(_ evidence: OrganismDependencyEvidence, snippet: String) {
            source = evidence.sourceFilePath
            target = evidence.targetFilePath
            line = evidence.line
            self.snippet = snippet
        }

        init(source: String, target: String, line: Int, snippet: String) {
            self.source = source
            self.target = target
            self.line = line
            self.snippet = snippet
        }
    }

    private mutating func append(_ name: String, kind: String, at site: Site) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, elements.count < 16 else { return }
        let key = "\(kind)|\(cleanName)|\(site.source)"
        guard seen.insert(key).inserted else { return }
        let clipped = site.snippet.count > 120 ? String(site.snippet.prefix(117)) + "..." : site.snippet
        elements.append(OrganismChannelFlowElement(
            name: cleanName, kind: kind, sourceFilePath: site.source, targetFilePath: site.target,
            line: max(1, site.line), snippet: clipped
        ))
    }

    /// The element kind of a call on a channel of this protocol.
    private var callKind: String {
        switch primary {
        case .bridge: return "bridge"
        case .httpRpc: return "http"
        case .grpc: return "grpc"
        case .ipcQueue: return "ipc"
        case .storage: return "sql"
        case .messageBus: return "event"
        case .inProcess: return "call"
        }
    }

    // MARK: - Direct Vessel Evidence

    private struct ImportingFile {
        let sourceFile: String
        let targetFile: String
    }

    /// Reads the evidence lines and returns the files whose evidence is an import, once each.
    private mutating func collectFromEvidence() -> [ImportingFile] {
        var imports: [ImportingFile] = []
        var seenSources = Set<String>()
        for ev in vessel.evidence {
            let snippet = ev.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !OrganismSnippetReader.isPureImportSnippet(snippet) else {
                if seenSources.insert(ev.sourceFilePath).inserted {
                    imports.append(ImportingFile(sourceFile: ev.sourceFilePath, targetFile: ev.targetFilePath))
                }
                continue
            }
            collectStatement(Site(ev, snippet: snippet))
        }
        return imports
    }

    private mutating func collectStatement(_ site: Site) {
        if let found = OrganismSnippetReader.extractProtocolSpecificElement(from: site.snippet, primary: primary) {
            append(found.name, kind: found.kind, at: site)
        } else if let callName = OrganismSnippetReader.extractCallName(from: site.snippet) {
            append(callName + "()", kind: callKind, at: site)
        } else if let typeName = OrganismSnippetReader.typeReference(in: site.snippet) {
            append(typeName, kind: "typeRef", at: site)
        }
    }

    // MARK: - Call Sites in Importing Files

    /// For importing source files (Go/Python/JS/Swift imports), finds concrete call sites into the target module.
    private mutating func collectCallSites(of imports: [ImportingFile]) {
        guard !imports.isEmpty, elements.count < 12 else { return }
        let symbols = OrganismTargetSymbols(moduleName: targetModule?.name, functions: targetFunctions)
        for pair in imports.prefix(8) {
            for line in scan.codeLines(of: pair.sourceFile) {
                if elements.count >= 14 { break }
                guard let callName = line.callName, let match = symbols.match(callName) else { continue }
                append(callName + "()", kind: match.isQualified ? callKind : "call", at: Site(
                    source: pair.sourceFile, target: match.filePath ?? pair.targetFile,
                    line: line.number, snippet: line.text
                ))
            }
        }
    }

    // MARK: - Operations in Target Files

    /// For runtime-protocol channels (e.g. HTTP/gRPC/SQL/IPC), also reads the endpoints and queries of target files.
    private mutating func collectTargetOperations() {
        guard primary != .inProcess && elements.count < 8 && elements.contains(where: { $0.kind != "typeRef" }) else { return }
        var seenTargetFiles = Set<String>()
        for ev in vessel.evidence.prefix(6) where seenTargetFiles.insert(ev.targetFilePath).inserted {
            collectOperations(of: ev.targetFilePath)
        }
    }

    private mutating func collectOperations(of filePath: String) {
        for found in scan.protocolElements(of: filePath, primary: primary) {
            if elements.count >= 12 { break }
            append(found.name, kind: found.kind, at: Site(source: filePath, target: filePath, line: found.line, snippet: found.text))
        }
    }

    // MARK: - Imports and Type References

    /// When no runtime calls or protocols were found, shows exactly what is imported.
    private mutating func collectStaticReferences() {
        guard elements.isEmpty else { return }
        for ev in vessel.evidence.prefix(12) {
            let snippet = ev.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
            let site = Site(ev, snippet: snippet)
            if OrganismSnippetReader.isPureImportSnippet(snippet) {
                append(Self.compactImportName(from: snippet, targetFilePath: ev.targetFilePath), kind: "import", at: site)
            } else {
                let symbol = OrganismSnippetReader.typeReference(in: snippet) ?? (ev.targetFilePath as NSString).lastPathComponent
                append(symbol, kind: "typeRef", at: site)
            }
        }
    }

    private static func compactImportName(from snippet: String, targetFilePath: String) -> String {
        let trimmed = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 44 { return trimmed }
        let base = (targetFilePath as NSString).lastPathComponent
        return "import \(base)"
    }
}
