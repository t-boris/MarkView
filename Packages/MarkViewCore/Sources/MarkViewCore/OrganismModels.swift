import Foundation

// MARK: - Program Model

/// Exact 1-based source location inside a modeled revision or captured snapshot.
public struct OrganismSourceLocation: Codable, Equatable, Hashable, Sendable {
    public var filePath: String
    public var line: Int
    public var endLine: Int?

    /// Points at `line` of a repository-relative file, or at the range ending on `endLine`.
    public init(filePath: String, line: Int, endLine: Int? = nil) {
        self.filePath = filePath
        self.line = line
        self.endLine = endLine
    }
}

/// Recognition precision reached by MarkView for a programming language (DEC-003).
public enum OrganismLanguagePrecision: String, Codable, Equatable, Hashable, Sendable {
    case filesOnly
    case filesAndFunctions
}

/// Summary of files and declaration-recognition precision reached for one language in a model.
public struct OrganismLanguageReport: Codable, Equatable, Hashable, Sendable {
    public var language: String
    public var precision: OrganismLanguagePrecision
    public var fileCount: Int
    public var functionCount: Int
    public var parsedFileCount: Int

    /// Records how far recognition got for `language` in one model.
    public init(
        language: String,
        precision: OrganismLanguagePrecision,
        fileCount: Int,
        functionCount: Int,
        parsedFileCount: Int
    ) {
        self.language = language
        self.precision = precision
        self.fileCount = fileCount
        self.functionCount = functionCount
        self.parsedFileCount = parsedFileCount
    }
}

/// Known entry point rendered as a port on its module organ (REQ-002).
public struct OrganismEntryPoint: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    /// `"programEntry" | "handler" | "processWorkflow"`
    public var kind: String
    public var filePath: String
    public var line: Int
    public var functionId: String?

    /// What an entry point is, independent of where it is declared.
    public struct Identity: Equatable, Hashable, Sendable {
        public var id: String
        public var name: String
        public var kind: String

        /// Names one entry point; `kind` takes the values listed on `OrganismEntryPoint.kind`.
        public init(id: String, name: String, kind: String) {
            self.id = id
            self.name = name
            self.kind = kind
        }
    }

    /// Places the entry point at a source line, tied to a function when one declares it.
    public init(identity: Identity, filePath: String, line: Int, functionId: String? = nil) {
        self.id = identity.id
        self.name = identity.name
        self.kind = identity.kind
        self.filePath = filePath
        self.line = line
        self.functionId = functionId
    }
}

/// External Process workflow entry hint (first cited step of a Process workflow) merged as a port.
public struct OrganismExternalEntryHint: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var filePath: String
    public var line: Int

    /// Hints that the workflow `name` starts at `line` of `filePath`.
    public init(name: String, filePath: String, line: Int) {
        self.name = name
        self.filePath = filePath
        self.line = line
    }
}

/// The module a file or function belongs to: its identifier and repository-relative path.
public struct OrganismModuleReference: Equatable, Hashable, Sendable {
    public var id: String
    public var path: String

    /// Refers to the module `id` found at `path`.
    public init(id: String, path: String) {
        self.id = id
        self.path = path
    }
}

/// A folder or language package represented as an organ in the 3D organism.
public struct OrganismModule: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var modulePath: String
    public var name: String
    public var parentId: String?
    public var primaryLanguage: String
    public var loc: Int
    public var fileCount: Int
    public var entryPoints: [OrganismEntryPoint]

    /// Where a module sits in the folder tree.
    public struct Identity: Equatable, Hashable, Sendable {
        public var id: String
        public var modulePath: String
        public var name: String
        public var parentId: String?

        /// Identifies a module; `parentId` is nil for a module without an enclosing one.
        public init(id: String, modulePath: String, name: String, parentId: String?) {
            self.id = id
            self.modulePath = modulePath
            self.name = name
            self.parentId = parentId
        }
    }

    /// How much code a module holds.
    public struct Size: Equatable, Hashable, Sendable {
        public var primaryLanguage: String
        public var loc: Int
        public var fileCount: Int

        /// Sums up the files of a module.
        public init(primaryLanguage: String, loc: Int, fileCount: Int) {
            self.primaryLanguage = primaryLanguage
            self.loc = loc
            self.fileCount = fileCount
        }
    }

    /// Builds a module with the entry points its files declare.
    public init(identity: Identity, size: Size, entryPoints: [OrganismEntryPoint] = []) {
        self.id = identity.id
        self.modulePath = identity.modulePath
        self.name = identity.name
        self.parentId = identity.parentId
        self.primaryLanguage = size.primaryLanguage
        self.loc = size.loc
        self.fileCount = size.fileCount
        self.entryPoints = entryPoints
    }
}

/// A source file represented as a cell inside its module organ.
public struct OrganismFile: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var moduleId: String
    public var modulePath: String
    public var filePath: String
    public var name: String
    public var language: String
    public var precision: OrganismLanguagePrecision
    public var loc: Int
    public var isParsed: Bool
    public var isProduction: Bool?
    public var sourceLocation: OrganismSourceLocation

    /// Which file a cell stands for.
    public struct Identity: Equatable, Hashable, Sendable {
        public var id: String
        public var filePath: String
        public var name: String

        /// Identifies the file at `filePath`, shown as `name`.
        public init(id: String, filePath: String, name: String) {
            self.id = id
            self.filePath = filePath
            self.name = name
        }
    }

    /// What the analyzer read in a file.
    public struct Content: Equatable, Hashable, Sendable {
        public var language: String
        public var precision: OrganismLanguagePrecision
        public var loc: Int
        public var isParsed: Bool

        /// Describes the language, size and recognition reached for one file.
        public init(language: String, precision: OrganismLanguagePrecision, loc: Int, isParsed: Bool) {
            self.language = language
            self.precision = precision
            self.loc = loc
            self.isParsed = isParsed
        }
    }

    /// Builds a file cell inside `module`; `isProduction` stays unset until the caller classifies the path.
    public init(
        identity: Identity,
        module: OrganismModuleReference,
        content: Content,
        sourceLocation: OrganismSourceLocation
    ) {
        self.id = identity.id
        self.moduleId = module.id
        self.modulePath = module.path
        self.filePath = identity.filePath
        self.name = identity.name
        self.language = content.language
        self.precision = content.precision
        self.loc = content.loc
        self.isParsed = content.isParsed
        self.sourceLocation = sourceLocation
    }
}

/// A recognized function or method represented as a sub-cell inside its file cell.
/// Its `id` never includes line numbers so edits above a declaration preserve identity.
public struct OrganismFunction: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var fileId: String
    public var moduleId: String
    public var modulePath: String
    public var filePath: String
    public var enclosingType: String?
    public var name: String
    public var qualifiedName: String
    public var language: String
    public var loc: Int
    public var sourceLocation: OrganismSourceLocation
    public var isEntryPoint: Bool
    /// Optional so a saved snapshot never gains inferred details from today's working tree.
    public var isPublicInterface: Bool?
    public var directCalls: [OrganismMessageCode.Call]?
    public var mutations: [OrganismStateMutation]?

    /// The names a declaration is known by.
    public struct Identity: Equatable, Hashable, Sendable {
        public var id: String
        public var enclosingType: String?
        public var name: String
        public var qualifiedName: String

        /// Names a function; `enclosingType` is nil for a free function.
        public init(id: String, enclosingType: String?, name: String, qualifiedName: String) {
            self.id = id
            self.enclosingType = enclosingType
            self.name = name
            self.qualifiedName = qualifiedName
        }
    }

    /// The file cell and module that contain a function.
    public struct Container: Equatable, Hashable, Sendable {
        public var fileId: String
        public var filePath: String
        public var module: OrganismModuleReference

        /// Refers to the file `fileId` at `filePath` inside `module`.
        public init(fileId: String, filePath: String, module: OrganismModuleReference) {
            self.fileId = fileId
            self.filePath = filePath
            self.module = module
        }
    }

    /// The source text of a declaration.
    public struct Declaration: Equatable, Hashable, Sendable {
        public var language: String
        public var loc: Int
        public var sourceLocation: OrganismSourceLocation

        /// Describes a declaration of `loc` lines found at `sourceLocation`.
        public init(language: String, loc: Int, sourceLocation: OrganismSourceLocation) {
            self.language = language
            self.loc = loc
            self.sourceLocation = sourceLocation
        }
    }

    /// Builds a function sub-cell; interface, call and mutation details are filled in by the analyzers that find them.
    public init(identity: Identity, container: Container, declaration: Declaration, isEntryPoint: Bool = false) {
        self.id = identity.id
        self.fileId = container.fileId
        self.moduleId = container.module.id
        self.modulePath = container.module.path
        self.filePath = container.filePath
        self.enclosingType = identity.enclosingType
        self.name = identity.name
        self.qualifiedName = identity.qualifiedName
        self.language = declaration.language
        self.loc = declaration.loc
        self.sourceLocation = declaration.sourceLocation
        self.isEntryPoint = isEntryPoint
    }
}

/// Confidence level of a resolved static dependency (REQ-001).
public enum OrganismDependencyConfidence: String, Codable, Equatable, Hashable, Sendable {
    case confirmed
    case inferred
}

/// Source-line evidence supporting a dependency between two files.
public struct OrganismDependencyEvidence: Codable, Equatable, Hashable, Sendable {
    public var sourceFilePath: String
    public var targetFilePath: String
    public var line: Int
    public var snippet: String
    public var confidence: OrganismDependencyConfidence

    /// Cites the source line that makes one file depend on another.
    public init(
        sourceFilePath: String,
        targetFilePath: String,
        line: Int,
        snippet: String,
        confidence: OrganismDependencyConfidence
    ) {
        self.sourceFilePath = sourceFilePath
        self.targetFilePath = targetFilePath
        self.line = line
        self.snippet = snippet
        self.confidence = confidence
    }
}

/// Directed file-to-file dependency carrying all source lines that produced it.
public struct OrganismFileDependency: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var sourceFileId: String
    public var targetFileId: String
    public var sourceModuleId: String
    public var targetModuleId: String
    public var confidence: OrganismDependencyConfidence
    public var evidence: [OrganismDependencyEvidence]

    /// One end of a file dependency.
    public struct Endpoint: Equatable, Hashable, Sendable {
        public var fileId: String
        public var moduleId: String

        /// Refers to the file `fileId` of module `moduleId`.
        public init(fileId: String, moduleId: String) {
            self.fileId = fileId
            self.moduleId = moduleId
        }
    }

    /// Links `source` to `target` with the lines that prove it.
    public init(
        id: String,
        source: Endpoint,
        target: Endpoint,
        confidence: OrganismDependencyConfidence,
        evidence: [OrganismDependencyEvidence]
    ) {
        self.id = id
        self.sourceFileId = source.fileId
        self.targetFileId = target.fileId
        self.sourceModuleId = source.moduleId
        self.targetModuleId = target.moduleId
        self.confidence = confidence
        self.evidence = evidence
    }
}

/// Aggregated inter-module vessel drawn between two organs, weighted by distinct source lines.
public struct OrganismModuleVessel: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var sourceModuleId: String
    public var targetModuleId: String
    public var confidence: OrganismDependencyConfidence
    public var distinctLineCount: Int
    public var evidence: [OrganismDependencyEvidence]

    /// The two organs a vessel joins, in the direction of the dependency.
    public struct Ends: Equatable, Hashable, Sendable {
        public var sourceModuleId: String
        public var targetModuleId: String

        /// Joins the module that depends to the module it depends on.
        public init(sourceModuleId: String, targetModuleId: String) {
            self.sourceModuleId = sourceModuleId
            self.targetModuleId = targetModuleId
        }
    }

    /// Builds a vessel from its evidence; the caller decides how many distinct lines weigh it.
    public init(
        id: String,
        ends: Ends,
        confidence: OrganismDependencyConfidence,
        distinctLineCount: Int,
        evidence: [OrganismDependencyEvidence]
    ) {
        self.id = id
        self.sourceModuleId = ends.sourceModuleId
        self.targetModuleId = ends.targetModuleId
        self.confidence = confidence
        self.distinctLineCount = distinctLineCount
        self.evidence = evidence
    }
}

/// Complete language-independent program model for one snapshot of a repository.
public struct OrganismProgramModel: Codable, Equatable, Sendable {
    public var snapshotId: String
    public var sourceKind: OrganismSourceKind
    public var gitRevision: String
    public var analyzerVersion: String
    public var createdAt: Date
    public var modules: [OrganismModule]
    public var files: [OrganismFile]
    public var functions: [OrganismFunction]
    public var fileDependencies: [OrganismFileDependency]
    public var moduleVessels: [OrganismModuleVessel]
    public var languageReports: [OrganismLanguageReport]
    public var anatomy: OrganismAnatomy?
    public var boundaries: OrganismBoundaries?
    /// Identity of the source index generation used by this snapshot.
    public var sourceIndexID: String?
    /// Exact component proposals from the same generation. Existing module IDs continue to locate playback and layout.
    public var sourceGroups: [IndexedSourceGroup]?
    public var organProposals: [OrganismProposal]?
    /// Package names declared by the compiler or by a build manifest, keyed by their source file.
    var declaredPackages: [String: String]?

    /// The things a model is made of and the recognition summary over them.
    public struct Contents: Equatable, Sendable {
        public var modules: [OrganismModule]
        public var files: [OrganismFile]
        public var functions: [OrganismFunction]
        public var languageReports: [OrganismLanguageReport]

        /// Collects the organs, cells and sub-cells of one snapshot.
        public init(
            modules: [OrganismModule],
            files: [OrganismFile],
            functions: [OrganismFunction],
            languageReports: [OrganismLanguageReport]
        ) {
            self.modules = modules
            self.files = files
            self.functions = functions
            self.languageReports = languageReports
        }
    }

    /// How the files and modules of a model depend on each other.
    public struct Dependencies: Equatable, Sendable {
        public var files: [OrganismFileDependency]
        public var modules: [OrganismModuleVessel]

        /// Pairs file dependencies with the vessels aggregated from them.
        public init(files: [OrganismFileDependency], modules: [OrganismModuleVessel]) {
            self.files = files
            self.modules = modules
        }
    }

    /// Assembles a model; boundaries are attached later by their own analyzer.
    public init(
        origin: OrganismSnapshotOrigin,
        createdAt: Date = Date(),
        contents: Contents,
        dependencies: Dependencies,
        anatomy: OrganismAnatomy? = nil
    ) {
        self.snapshotId = origin.snapshotId
        self.sourceKind = origin.sourceKind
        self.gitRevision = origin.gitRevision
        self.analyzerVersion = origin.analyzerVersion
        self.createdAt = createdAt
        self.modules = contents.modules
        self.files = contents.files
        self.functions = contents.functions
        self.fileDependencies = dependencies.files
        self.moduleVessels = dependencies.modules
        self.languageReports = contents.languageReports
        self.anatomy = anatomy
    }
}
