import Foundation

// The rows the index run writes to `SemanticDatabase`.

struct DocumentRecord: Sendable {
    let id: String
    let projectId: String
    let filePath: String
    let fileName: String
    let fileExt: String
    let contentHash: String
    var fileMtime: Int?
}

struct ModuleRecord: Sendable {
    let id: String
    let name: String
    let path: String
    let parentId: String?
    let level: Int
    let fileCount: Int
}

struct SymbolRecord: Sendable {
    let id: String
    let moduleId: String?
    let documentId: String?
    let name: String
    let kind: String
    let lineStart: Int?
    let lineEnd: Int?
    let context: String?
}

struct RelationRecord: Sendable {
    let id: String
    let sourceId: String
    let targetId: String
    let type: String
    let sourceDoc: String?
    let evidence: String?
}
