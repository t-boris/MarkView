import Foundation

// MARK: - Project Trace-to-Source Mapping Table (DEC-008)

/// The function or line inside a file that a mapping rule narrows its target to.
public struct OrganismTargetSymbol: Equatable, Hashable, Sendable {
    public var enclosingType: String?
    public var functionName: String?
    public var line: Int?

    /// Creates a symbol reference; every part is optional.
    public init(enclosingType: String? = nil, functionName: String? = nil, line: Int? = nil) {
        self.enclosingType = enclosingType
        self.functionName = functionName
        self.line = line
    }
}

/// The source element a `(service, operation)` mapping rule points at.
public struct OrganismMappingTarget: Equatable, Hashable, Sendable {
    /// `"module" | "file" | "function"`
    public var kind: String
    public var modulePath: String?
    public var filePath: String?
    public var symbol: OrganismTargetSymbol

    /// Creates a target of the given kind.
    public init(kind: String, modulePath: String? = nil, filePath: String? = nil, symbol: OrganismTargetSymbol = .init()) {
        self.kind = kind
        self.modulePath = modulePath
        self.filePath = filePath
        self.symbol = symbol
    }
}

/// Explicit mapping from an OpenTelemetry `(service, operation)` pair to a module, file, or function.
public struct OrganismServiceOperationMapping: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var service: String
    public var operation: String
    /// `"module" | "file" | "function"`
    public var targetKind: String
    public var modulePath: String?
    public var filePath: String?
    public var enclosingType: String?
    public var functionName: String?
    public var line: Int?

    /// Creates a rule for one `(service, operation)` pair; the stored fields are taken from `target`.
    public init(
        id: String = UUID().uuidString.lowercased(),
        service: String,
        operation: String,
        target: OrganismMappingTarget
    ) {
        self.id = id
        self.service = service
        self.operation = operation
        self.targetKind = target.kind
        self.modulePath = target.modulePath
        self.filePath = target.filePath
        self.enclosingType = target.symbol.enclosingType
        self.functionName = target.symbol.functionName
        self.line = target.symbol.line
    }
}

/// Explicit fallback mapping from an OpenTelemetry `service.name` to a single module organ.
public struct OrganismServiceModuleMapping: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var service: String
    public var modulePath: String

    /// Creates a service-only fallback rule.
    public init(
        id: String = UUID().uuidString.lowercased(),
        service: String,
        modulePath: String
    ) {
        self.id = id
        self.service = service
        self.modulePath = modulePath
    }
}

/// A project rule applies to a specific message operation on one complete snapshot.
public struct OrganismPayloadMapping: Codable, Equatable, Hashable, Sendable {
    public var snapshotId: String
    public var service: String
    public var operation: String
    public var direction: String
    public var destination: String?
    public var attribute: String
    public var field: String
    public var scope: String?
}

/// Each competing claim remains inspectable, including when the value is absent.
public struct OrganismPayloadBinding: Codable, Equatable, Hashable, Sendable {
    /// Whether the field's value can be shown, and if not, why.
    public enum Status: String, Codable, Sendable {
        case captured, unavailable, redacted, conflict
    }

    public var field: String
    public var attribute: String
    public var scope: String
    public var annotation: String?
    public var mappings: [OrganismPayloadMapping]
    public var status: Status
    public var valueType: String?
}

/// Reusable per-project trace-to-source mapping table stored in `.dde/organism/trace-mappings.json` (DEC-008).
public struct OrganismMappingTable: Codable, Equatable, Hashable, Sendable {
    public var schemaVersion: Int
    public var serviceOperations: [OrganismServiceOperationMapping]
    public var serviceModules: [OrganismServiceModuleMapping]

    public var payloadMappings: [OrganismPayloadMapping]

    public static let empty = OrganismMappingTable()

    /// Creates a table; the default is the empty table of the current schema.
    public init(
        schemaVersion: Int = OrganismTraceConstants.mappingTableSchemaVersion,
        serviceOperations: [OrganismServiceOperationMapping] = [],
        serviceModules: [OrganismServiceModuleMapping] = [],
        payloadMappings: [OrganismPayloadMapping] = []
    ) {
        self.schemaVersion = schemaVersion
        self.serviceOperations = serviceOperations
        self.serviceModules = serviceModules
        self.payloadMappings = payloadMappings
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case serviceOperations
        case serviceModules
        case payloadMappings
        case mappings
    }

    private struct ProfileTarget: Decodable {
        var kind: String
        var modulePath: String?
        var filePath: String?
        var enclosingType: String?
        var functionName: String?
        var line: Int?
    }

    private struct ProfileMappingEntry: Decodable {
        var id: String?
        var service: String
        var operation: String?
        var target: ProfileTarget
    }

    /// Reads the stored table format, or the profile document's `mappings` list when the stored keys are absent.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion)
            ?? OrganismTraceConstants.mappingTableSchemaVersion
        self.payloadMappings = try container.decodeIfPresent([OrganismPayloadMapping].self, forKey: .payloadMappings) ?? []
        let decodedOps = try container.decodeIfPresent([OrganismServiceOperationMapping].self, forKey: .serviceOperations)
        let decodedMods = try container.decodeIfPresent([OrganismServiceModuleMapping].self, forKey: .serviceModules)

        if decodedOps != nil || decodedMods != nil {
            self.serviceOperations = decodedOps ?? []
            self.serviceModules = decodedMods ?? []
            return
        }

        // Also accept the profile-document `"mappings": [...]` authoring format seamlessly.
        let profileEntries = try container.decodeIfPresent([ProfileMappingEntry].self, forKey: .mappings) ?? []
        var ops: [OrganismServiceOperationMapping] = []
        var mods: [OrganismServiceModuleMapping] = []
        for (idx, entry) in profileEntries.enumerated() {
            let entryId = entry.id ?? "mapping-\(idx + 1)"
            if let operation = entry.operation, !operation.isEmpty {
                ops.append(
                    OrganismServiceOperationMapping(
                        id: entryId,
                        service: entry.service,
                        operation: operation,
                        target: OrganismMappingTarget(
                            kind: entry.target.kind,
                            modulePath: entry.target.modulePath,
                            filePath: entry.target.filePath,
                            symbol: OrganismTargetSymbol(
                                enclosingType: entry.target.enclosingType,
                                functionName: entry.target.functionName,
                                line: entry.target.line
                            )
                        )
                    )
                )
            } else if entry.target.kind == "module", let modulePath = entry.target.modulePath, !modulePath.isEmpty {
                mods.append(
                    OrganismServiceModuleMapping(
                        id: entryId,
                        service: entry.service,
                        modulePath: modulePath
                    )
                )
            }
        }
        self.serviceOperations = ops
        self.serviceModules = mods
    }

    /// Writes the stored format; an empty payload list is left out.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(serviceOperations, forKey: .serviceOperations)
        try container.encode(serviceModules, forKey: .serviceModules)
        if !payloadMappings.isEmpty { try container.encode(payloadMappings, forKey: .payloadMappings) }
    }
}
