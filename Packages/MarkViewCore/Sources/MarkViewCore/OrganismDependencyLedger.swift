
/// Collects the evidence for each dependency between files, one record per line, and turns it into the model's edges.
struct OrganismDependencyLedger {
    private struct FileEdge: Hashable { let source: String; let target: String; let confidence: OrganismDependencyConfidence }
    private struct ModuleEdge: Hashable { let source: String; let target: String; let confidence: OrganismDependencyConfidence }

    private let fileSet: Set<String>
    private let rawLinesByPath: [String: [String]]
    private let moduleByFile: [String: String]
    private var evidenceByFileEdge: [FileEdge: [OrganismDependencyEvidence]] = [:]
    private var seenEvidenceKeys = Set<String>()

    init(fileSet: Set<String>, rawLinesByPath: [String: [String]], moduleByFile: [String: String] = [:]) {
        self.fileSet = fileSet
        self.rawLinesByPath = rawLinesByPath
        self.moduleByFile = moduleByFile
    }

    mutating func record(source: String, target: String, line: Int, confidence: OrganismDependencyConfidence) {
        guard source != target, fileSet.contains(target) else { return }
        guard seenEvidenceKeys.insert("\(source)|\(target)|\(line)|\(confidence.rawValue)").inserted else { return }
        let rawLines = rawLinesByPath[source] ?? []
        let snippet = (line >= 1 && line <= rawLines.count) ? rawLines[line - 1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        evidenceByFileEdge[FileEdge(source: source, target: target, confidence: confidence), default: []].append(
            OrganismDependencyEvidence(sourceFilePath: source, targetFilePath: target, line: line, snippet: snippet, confidence: confidence)
        )
    }

    func fileDependencies() -> [OrganismFileDependency] {
        evidenceByFileEdge.map { key, evidence in
            let sortedEv = evidence.sorted { ($0.line, $0.sourceFilePath, $0.targetFilePath) < ($1.line, $1.sourceFilePath, $1.targetFilePath) }
            let srcFileId = OrganismModelBuilder.fileId(for: key.source), tgtFileId = OrganismModelBuilder.fileId(for: key.target)
            return OrganismFileDependency(
                id: "fdep:\(srcFileId)->\(tgtFileId):\(key.confidence.rawValue)",
                source: .init(fileId: srcFileId, moduleId: moduleId(ofFile: key.source)),
                target: .init(fileId: tgtFileId, moduleId: moduleId(ofFile: key.target)),
                confidence: key.confidence, evidence: sortedEv
            )
        }.sorted { $0.id < $1.id }
    }

    private func moduleId(ofFile path: String) -> String {
        moduleByFile[path] ?? OrganismModelBuilder.moduleId(for: OrganismModelBuilder.modulePath(for: path))
    }

    /// Bundles the file dependencies that cross a module boundary into one vessel per module pair and confidence.
    func moduleVessels(from fileDependencies: [OrganismFileDependency]) -> [OrganismModuleVessel] {
        var vesselEvidence: [ModuleEdge: [OrganismDependencyEvidence]] = [:]
        for dependency in fileDependencies where dependency.sourceModuleId != dependency.targetModuleId {
            let edge = ModuleEdge(source: dependency.sourceModuleId, target: dependency.targetModuleId, confidence: dependency.confidence)
            vesselEvidence[edge, default: []].append(contentsOf: dependency.evidence)
        }
        return vesselEvidence.map { key, evList in
            let sortedEv = evList.sorted { ($0.sourceFilePath, $0.line, $0.targetFilePath) < ($1.sourceFilePath, $1.line, $1.targetFilePath) }
            let distinctLines = Set(sortedEv.map { "\($0.sourceFilePath):\($0.line)" }).count
            return OrganismModuleVessel(
                id: "vessel:\(key.source)->\(key.target):\(key.confidence.rawValue)",
                ends: .init(sourceModuleId: key.source, targetModuleId: key.target),
                confidence: key.confidence, distinctLineCount: distinctLines, evidence: sortedEv
            )
        }.sorted { $0.id < $1.id }
    }
}
