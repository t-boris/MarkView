import CryptoKit
import Foundation
import MarkViewCore

struct ProjectOperationUnknown: Codable {
    var label: String
    var kind: String
    var environment: String?
    var reason: String
    var investigated: String
}

struct ProjectOperationDiscoveryReport: Codable {
    var proposals: [ProjectOperation]
    var notDetermined: [ProjectOperationUnknown]
    var externalFolders: [String]
    var rejectedReferences: [String]
    var webSources: [String]
    var webSearched: Bool
    var message: String
}

enum ProjectOperationDiscoveryService {
    struct Fixture: Sendable {
        let canSearchWeb: Bool
        let next: @Sendable () async throws -> Data
    }
    @TaskLocal static var fixture: Fixture?

    fileprivate struct Candidate: Decodable {
        var id: String
        var label: String
        var kind: String
        var environment: String
        var target: String
        var command: String
        var cwd: String
        var nodeNames: [String]
        var prerequisites: [String]
        var sources: [ProjectOperation.Source]
        var remoteTrigger: Bool
    }

    fileprivate struct Unknown: Decodable {
        var label: String
        var kind: String
        var environment: String
        var reason: String
        var investigated: String
    }

    private struct Answer: Decodable {
        var operations: [Candidate]
        var notDetermined: [Unknown]
    }

    struct Result {
        var operations: [ProjectOperation]
        var report: ProjectOperationDiscoveryReport
        var sourceFingerprints: [String: String]
    }

    /// What both rounds of a discovery are asked about.
    private struct Investigation {
        var root: URL
        var inputs: ProjectOperationDiscovery.Inputs
        var existing: [ProjectOperation]
        var nodes: [ProjectOperation.Node]
    }

    /// The answers of the rounds together: each candidate with whether it may cite the web.
    private struct Findings {
        var candidates: [(Candidate, Bool)]
        var unknowns: [Unknown]
        var canSearchWeb: Bool
        var webSearched = false
    }

    static func discover(root: URL, existing: [ProjectOperation], deploymentNodes: [ProjectOperation.Node],
                         phase: @escaping @Sendable (String) -> Void) async throws -> Result {
        phase("project files")
        let inputs = await Task.detached(priority: .userInitiated) {
            ProjectOperationDiscovery.scan(root: root)
        }.value
        try Task.checkCancellation()
        phase(inputs.grantedFolders.isEmpty ? "project files" : "external folders")
        let investigation = Investigation(root: root, inputs: inputs, existing: existing, nodes: deploymentNodes)
        let findings = try await investigate(investigation, phase: phase)

        var proposals = ProposalBuilder(root: root, inputs: inputs, existing: existing, nodes: deploymentNodes)
        for (candidate, webAllowed) in findings.candidates { proposals.add(candidate, webAllowed: webAllowed) }
        return Result(operations: proposals.operations, report: report(of: proposals, findings: findings, inputs: inputs),
                      sourceFingerprints: fingerprints(of: inputs, root: root))
    }

    /// The round over the local files, and one on the web for what it left undetermined when the project allows it.
    private static func investigate(_ investigation: Investigation,
                                    phase: @escaping @Sendable (String) -> Void) async throws -> Findings {
        let root = investigation.root
        let local = try await ask(request(investigation, webUnknowns: nil), name: "project-operations")
        try Task.checkCancellation()
        let webDisabled = RepositoryWebPolicy.isWebDisabled(root)
        let canSearchWeb = fixture?.canSearchWeb ?? (!webDisabled && AIAssistantPreferences.backend(project: root).launchCapabilities.backgroundWebSearch)
        var findings = Findings(candidates: local.operations.map { ($0, false) }, unknowns: local.notDetermined,
                                canSearchWeb: canSearchWeb)
        if canSearchWeb && !findings.unknowns.isEmpty {
            phase("web")
            let web = try await ask(request(investigation, webUnknowns: findings.unknowns), name: "project-operations:web")
            try Task.checkCancellation()
            findings.webSearched = true
            findings.candidates += web.operations.map { ($0, true) }
            findings.unknowns = web.notDetermined
        }
        return findings
    }

    private static func report(of proposals: ProposalBuilder, findings: Findings,
                               inputs: ProjectOperationDiscovery.Inputs) -> ProjectOperationDiscoveryReport {
        let notDetermined = findings.unknowns.filter { ProjectOperation.kinds.contains($0.kind) }.map {
            ProjectOperationUnknown(label: $0.label, kind: $0.kind,
                environment: $0.environment.isEmpty ? nil : $0.environment,
                reason: $0.reason, investigated: $0.investigated)
        } + proposals.invalid
        return ProjectOperationDiscoveryReport(proposals: proposals.proposals, notDetermined: notDetermined,
            externalFolders: inputs.grantedFolders, rejectedReferences: inputs.rejectedReferences,
            webSources: Array(Set(proposals.webSources)).sorted(), webSearched: findings.webSearched,
            message: findings.canSearchWeb ? "Discovery completed." : "Discovery completed. This assistant did not search the web.")
    }

    private static func fingerprints(of inputs: ProjectOperationDiscovery.Inputs, root: URL) -> [String: String] {
        Dictionary(uniqueKeysWithValues: inputs.files.map { file in
            let path = ProjectOperationsStore.storedPath(file.url, root: root)
            let digest = SHA256.hash(data: Data(file.text.utf8))
                .map { String(format: "%02x", $0) }.joined()
            return (path, digest)
        })
    }

    /// Turns the assistant's candidates into operations: only those with verifiable sources and a working directory
    /// inside the investigated folders; those from outside the project stay proposals for the person to accept.
    private struct ProposalBuilder {
        private typealias SourceFile = (ProjectOperation.Source, ProjectOperationDiscovery.InputFile?)

        let root: URL
        let inputs: ProjectOperationDiscovery.Inputs
        let existing: [ProjectOperation]
        let nodes: [ProjectOperation.Node]
        private var usedIDs: Set<String>
        private(set) var operations: [ProjectOperation] = []
        private(set) var proposals: [ProjectOperation] = []
        private(set) var webSources: [String] = []
        private(set) var invalid: [ProjectOperationUnknown] = []

        init(root: URL, inputs: ProjectOperationDiscovery.Inputs, existing: [ProjectOperation], nodes: [ProjectOperation.Node]) {
            self.root = root
            self.inputs = inputs
            self.existing = existing
            self.nodes = nodes
            usedIDs = Set(existing.map(\.id))
        }

        mutating func add(_ candidate: Candidate, webAllowed: Bool) {
            guard Self.isComplete(candidate) else { return }
            let sourceFiles = verifiedSources(of: candidate, webAllowed: webAllowed)
            if sourceFiles.isEmpty || sourceFiles.count != candidate.sources.count {
                refuse(candidate, reason: "The proposed command has no verifiable source",
                       investigated: candidate.sources.map(\.location).joined(separator: ", "))
                return
            }
            guard let (cwdURL, outside) = investigatedDirectory(of: candidate) else { return }
            let cwd = ProjectOperationsStore.storedPath(cwdURL, root: root)
            let matching = match(for: candidate, cwd: cwd)
            if matching?.deleted == true { return }
            let id = matching?.id ?? newID(for: candidate)
            usedIDs.insert(id)
            let confidence = Self.confidence(of: candidate, sources: sourceFiles, outside: outside)
            let operation = operation(from: candidate, id: id, cwd: cwd, confidence: confidence,
                                      provenance: sourceFiles.map(\.0))
            keep(operation, sources: sourceFiles, outside: outside)
        }

        /// What cites the web or reaches outside the project waits for the person's acceptance.
        private mutating func keep(_ operation: ProjectOperation, sources: [SourceFile], outside: Bool) {
            let needsAcceptance = outside || sources.contains { $0.0.kind == "web" || $0.0.kind == "external" }
            if needsAcceptance { proposals.append(operation) }
            else { operations.append(operation) }
        }

        /// A known kind with a label and a command.
        private static func isComplete(_ candidate: Candidate) -> Bool {
            ProjectOperation.kinds.contains(candidate.kind)
                && !candidate.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !candidate.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        /// The candidate's working directory and whether it is outside the project; nil (and refused) when it is
        /// outside every folder that was investigated.
        private mutating func investigatedDirectory(of candidate: Candidate) -> (URL, outside: Bool)? {
            let cwdURL = ProjectOperationDiscovery.canonical(ProjectOperationsStore.resolve(
                candidate.cwd.isEmpty ? "." : candidate.cwd, root: root))
            let outside = !ProjectPaths.contains(cwdURL, root: ProjectOperationDiscovery.canonical(root))
            let permittedOutside = inputs.grantedFolders.contains { ProjectPaths.contains(cwdURL, root: URL(fileURLWithPath: $0)) }
            if outside && !permittedOutside {
                refuse(candidate, reason: "Proposed working directory is outside the investigated folders",
                       investigated: candidate.cwd)
                return nil
            }
            return (cwdURL, outside)
        }

        /// The candidate's sources that were really supplied to the assistant (or, on the web round, are HTTPS pages).
        private mutating func verifiedSources(of candidate: Candidate, webAllowed: Bool) -> [SourceFile] {
            candidate.sources.compactMap { source -> SourceFile? in
                if webAllowed && source.location.hasPrefix("https://") {
                    webSources.append(source.location)
                    return (ProjectOperation.Source(kind: "web", location: source.location, line: source.line), nil)
                }
                guard let file = inputs.files.first(where: { $0.location == source.location || $0.url.path == source.location }) else {
                    return nil
                }
                let location = file.external ? ProjectOperationsStore.storedPath(file.url, root: root) : file.location
                return (ProjectOperation.Source(kind: file.external ? "external" : "project",
                                                location: location, line: source.line), file)
            }
        }

        private mutating func refuse(_ candidate: Candidate, reason: String, investigated: String) {
            invalid.append(ProjectOperationUnknown(label: candidate.label, kind: candidate.kind,
                environment: candidate.environment.isEmpty ? nil : candidate.environment,
                reason: reason, investigated: investigated))
        }

        private func match(for candidate: Candidate, cwd: String) -> ProjectOperation? {
            existing.first { !candidate.id.isEmpty && $0.id == candidate.id }
                ?? existing.first { $0.command == candidate.command && $0.cwd == cwd }
        }

        /// A readable id from kind, environment and target, unique among the known ones.
        private func newID(for candidate: Candidate) -> String {
            let environment = candidate.environment.trimmingCharacters(in: .whitespacesAndNewlines)
            let target = candidate.target.trimmingCharacters(in: .whitespacesAndNewlines)
            let raw = [candidate.kind, environment, target].filter { !$0.isEmpty }.joined(separator: "-")
            let slug = (raw.isEmpty ? candidate.label : raw).lowercased()
                .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let base = slug.isEmpty ? "operation" : slug
            var next = base, suffix = 2
            while usedIDs.contains(next) { next = "\(base)-\(suffix)"; suffix += 1 }
            return next
        }

        /// High when the command stands verbatim in a project file, low for web and unverified external commands.
        private static func confidence(of candidate: Candidate, sources: [SourceFile], outside: Bool) -> String {
            func verbatim(_ kind: String) -> Bool {
                sources.contains { source, file in source.kind == kind && (file?.text.contains(candidate.command) ?? false) }
            }
            if sources.contains(where: { $0.0.kind == "web" }) { return "low" }
            let hasExternal = sources.contains { $0.0.kind == "external" } || outside
            if verbatim("project") && !hasExternal { return "high" }
            return verbatim("external") || !hasExternal ? "medium" : "low"
        }

        private func operation(from candidate: Candidate, id: String, cwd: String, confidence: String,
                               provenance: [ProjectOperation.Source]) -> ProjectOperation {
            let environment = candidate.environment.trimmingCharacters(in: .whitespacesAndNewlines)
            let target = candidate.target.trimmingCharacters(in: .whitespacesAndNewlines)
            let matched = nodes.filter { candidate.nodeNames.contains($0.name) || candidate.nodeNames.contains($0.id) }
            var operation = ProjectOperation(id: id, label: candidate.label, kind: candidate.kind,
                environment: environment.isEmpty ? nil : environment, target: target.isEmpty ? nil : target,
                nodes: matched, command: candidate.command, cwd: cwd, origin: "discovered",
                discovered: .init(command: candidate.command, cwd: cwd), confidence: confidence,
                prerequisites: candidate.prerequisites, provenance: provenance,
                remoteTrigger: candidate.remoteTrigger)
            operation.discoveredFields = operation.currentFields
            return operation
        }
    }

    /// One discovery round: the answer must be the operations JSON; a round that does not return it is not repeated, the person
    /// re-discovers.
    private static func ask(_ request: CLICompletion.Request, name: String) async throws -> Answer {
        if let fixture { return try JSONDecoder().decode(Answer.self, from: await fixture.next()) }
        return try await AIOperation<CLICompletion.Request, Answer>(name: name, parse: { try parse($0) }).execute(request).output
    }

    private static func parse(_ result: CLICompletion.Result) throws -> Answer {
        guard let structured = result.structured,
              JSONSerialization.isValidJSONObject(structured),
              let data = try? JSONSerialization.data(withJSONObject: structured),
              let answer = try? JSONDecoder().decode(Answer.self, from: data) else {
            throw ProjectOperationError.invalid("Assistant returned invalid operation discovery JSON. Re-discover to try again.")
        }
        return answer
    }

    /// The question of one round: the local one asks for everything, the web one only for `webUnknowns`.
    private static func request(_ investigation: Investigation, webUnknowns: [Unknown]?) -> CLICompletion.Request {
        let web = webUnknowns != nil
        let prompt = webUnknowns.map { webPrompt($0, investigation: investigation) } ?? localPrompt(investigation)
        var request = CLICompletion.Request(project: investigation.root, prompt: prompt, systemPrompt: """
            Return only the requested JSON. Discovery is read-only. Never execute project commands or modify files.
            A source location must be an exact [FILE] path supplied above, or an HTTPS URL you consulted during web research.
            Put a one-based line number when available, otherwise 0. Use empty strings for absent environment, target or id.
            The command must be the exact runnable shell text you propose. Never include secrets. Use cwd '.' for the project root.
            The web may be used only in the web phase; local project and referenced folders have already been examined first.
            """, jsonSchema: answerSchema)
        request.timeout = web ? 300 : 600
        // The X-Ray model at low effort: a compact answer in seconds instead of minutes.
        request.model = request.xrayModel
        request.effort = "low"
        request.allowWeb = web
        request.readableFolder = nil
        return request
    }

    private static var answerSchema: [String: Any] {
        [
            "type": "object", "properties": [
                "operations": ["type": "array", "items": ["type": "object", "properties": [
                    "id": ["type": "string"], "label": ["type": "string"],
                    "kind": ["type": "string", "enum": ["deploy", "install", "build", "test", "run", "clean", "restart", "other"]],
                    "environment": ["type": "string"], "target": ["type": "string"],
                    "command": ["type": "string"], "cwd": ["type": "string"],
                    "nodeNames": ["type": "array", "items": ["type": "string"]],
                    "prerequisites": ["type": "array", "items": ["type": "string"]],
                    "sources": ["type": "array", "items": ["type": "object", "properties": [
                        "kind": ["type": "string"], "location": ["type": "string"],
                        "line": ["type": "integer"]], "required": ["kind", "location", "line"]]],
                    "remoteTrigger": ["type": "boolean"],
                ], "required": ["id", "label", "kind", "environment", "target", "command", "cwd",
                                 "nodeNames", "prerequisites", "sources", "remoteTrigger"]]],
                "notDetermined": ["type": "array", "items": ["type": "object", "properties": [
                    "label": ["type": "string"], "kind": ["type": "string"],
                    "environment": ["type": "string"], "reason": ["type": "string"],
                    "investigated": ["type": "string"]],
                    "required": ["label", "kind", "environment", "reason", "investigated"]]],
            ], "required": ["operations", "notDetermined"]]
    }

    private static func webPrompt(_ unknowns: [Unknown], investigation: Investigation) -> String {
        """
        Investigate only these unresolved operational procedures on the web, and return a command only with a source URL.
        \(unknowns.map { "- \($0.label) (\($0.kind), \($0.environment)): \($0.reason)" }.joined(separator: "\n"))

        Project context and local evidence:
        \(investigation.inputs.prompt(limit: 60_000))
        """
    }

    private static func localPrompt(_ investigation: Investigation) -> String {
        let known = investigation.existing.map { "\($0.id) | \($0.kind) | \($0.environment ?? "") | \($0.target ?? "") | \($0.command)" }
            .joined(separator: "\n")
        let nodeList = investigation.nodes.map { "\($0.id) | \($0.name)" }.joined(separator: "\n")
        return """
        Discover every runnable operational command supported by this project: deploy for each environment and target,
        install, build, test, run/start/dev, clean, restart, and other procedures such as lint, format and migrations. Include each useful named target or script, including variants, with its correct working directory and package manager. Inspect the provided file excerpts only.
        Do not run commands, invent commands, or infer a command without evidence. For an unknown tool or procedure,
        return a notDetermined item, which may be investigated on the web in a second pass. A workflow_dispatch
        workflow is a remote trigger: propose a gh workflow run command, one per fixed environment choice, and
        mark remoteTrigger true. Other required workflow inputs belong in prerequisites.

        Existing operations (reuse their ids when they match):
        \(known)

        Deployment nodes (nodeNames must use these ids or names):
        \(nodeList)

        Project files followed by referenced external folders:
        \(investigation.inputs.prompt())
        """
    }
}
