import CryptoKit
import Foundation

/// Snapshot-local facts. Membership and the distinction between local and shared are
/// projected after applying boundary edits. No route here represents an observed event.
public struct OrganismSystemSites: Codable, Equatable, Sendable {
    /// One cited line and the part it plays.
    public struct Site: Codable, Equatable, Sendable {
        public let role: String
        public let source: OrganismSourceLocation
    }

    /// A named type or message with its members and the places that use it.
    public struct Declaration: Codable, Equatable, Sendable {
        public let name: String
        public let kind: String
        public let source: OrganismSourceLocation
        public let isPrivate: Bool
        public let members: [Site]
        public var uses: [Site] = []
        var bridgeName: String?
    }

    /// One place where code sends or receives across a boundary.
    public struct Port: Codable, Equatable, Sendable {
        public let mechanism: String
        public let operation: String
        public let direction: String
        public let source: OrganismSourceLocation
        public var destination: String?
        public var handler: String?
        public var inlineHandler: Bool?
        public var handlerEndLine: Int?
        public var contractSource: OrganismSourceLocation?
        public var request: String?
        public var response: String?
        public var pattern: String?
        public var argument: String?
        public var inputType: String?
        public var format: String?
        public var binding: String?
    }

    public var ports: [Port] = []
    public var declarations: [Declaration] = []
    public var returns: [String: [OrganismSourceLocation]] = [:]

    public var checks: [Check]?
    public var behavior: OrganismBehavior?
    public var scenario: OrganismScenarioSource?
    private var sourceDigests: [String: String]?
    public private(set) var processes: [ProcessGraph]?

    /// Attach only for presentation. Saved workflows can change independently of a cached
    /// revision. Every cited file, including edge-only evidence, must match that revision.
    public mutating func bindProcesses(_ scenarios: [ProcessScenario]) {
        guard let sourceDigests else { return }
        processes = scenarios.compactMap { scenario in
            let sources = scenario.graph.sources
            guard !sources.isEmpty, sources.allSatisfy({ source in
                guard let expected = scenario.sourceHashes[source.path] else { return false }
                return source.isProjectRelative && expected == sourceDigests[source.path]
            }) else { return nil }
            return scenario.graph
        }
    }

    struct Document {
        let file: OrganismFile
        let code: [String]
        let lines: [String]
        let functions: [OrganismFunction]
        let targets: Set<String>

        func address(_ index: Int) -> OrganismSourceLocation {
            OrganismSourceLocation(filePath: file.filePath, line: index + 1)
        }
    }

    static func scan(model: OrganismProgramModel, files: [String: String], calls: OrganismMessageCodeIndex) -> Self {
        let functions = Dictionary(grouping: model.functions, by: \.fileId)
        let edges = Dictionary(grouping: model.fileDependencies, by: \.sourceFileId)
        var result = Self()
        result.checks = []
        var documents: [Document] = []
        for file in model.files where ["go", "swift", "typescript", "javascript", "protobuf", "python"].contains(file.language) {
            guard let text = files[file.filePath] else { continue }
            let language = OrganismModelBuilder.staticCodeLanguage(for: file.language)
            let document = Document(
                file: file, code: StaticDependencyTracer.stripCommentsAndStrings(text, language: language),
                lines: RevisionFileContent.normalizedLines(text), functions: functions[file.id] ?? [],
                targets: Set((edges[file.id] ?? []).map(\.targetModuleId) + [file.moduleId])
            )
            result.read(document)
            documents.append(document)
        }
        result.sourceDigests = files.mapValues { text in
            SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        result.behavior = OrganismBehavior.scan(documents, calls: calls)
        let names = Dictionary(grouping: result.declarations.indices, by: { result.declarations[$0].name })
        let modules = Dictionary(uniqueKeysWithValues: model.files.map { ($0.filePath, $0.moduleId) })
        for doc in documents {
            result.link(doc, names: names, modules: modules)
        }
        // A typed Swift registration names a payload, not the message sent by the page.
        // Resolve only a unique declaration in the handler's own module.
        for i in result.ports.indices {
            let port = result.ports[i]
            guard port.mechanism == "Bridge", let type = port.inputType else { continue }
            let matches = (names[type] ?? []).map { result.declarations[$0] }.filter {
                $0.bridgeName != nil && modules[$0.source.filePath] == modules[port.source.filePath]
            }
            guard matches.count == 1, let declaration = matches.first else { continue }
            result.ports[i].destination = declaration.bridgeName
            result.ports[i].contractSource = declaration.source
            result.ports[i].request = type
        }
        result.scenario = OrganismScenarioSource.scan(documents, ports: result.ports, calls: calls)
        return result
    }
}
