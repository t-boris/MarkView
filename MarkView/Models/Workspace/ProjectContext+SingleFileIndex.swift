import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The index of a Markdown file opened without a project.
extension ProjectContext {
    // MARK: - Single-file index

    /// Index a single markdown file — structural parse + FTS. Works fully in sandbox: no directory scan, content passed directly.
    static func indexSingleFile(fileURL: URL, db: SemanticDatabase) async {
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else {
            AppLog.index.error("indexSingleFile: cannot read \(fileURL.path)")
            return
        }

        let docId = fileURL.lastPathComponent
        let fileName = fileURL.deletingPathExtension().lastPathComponent
        let modId = "mod_single_file"

        // Root module
        await db.upsertModule(ModuleRecord(id: modId, name: fileName, path: fileURL.deletingLastPathComponent().path,
                                           parentId: nil, level: 0, fileCount: 1))

        // FTS index
        await db.indexDocumentFTS(documentId: docId, title: fileName, content: content)

        // Content hash
        do {
            try await db.upsertDocument(DocumentRecord(id: docId, projectId: fileName, filePath: fileURL.path,
                                                       fileName: docId, fileExt: "md", contentHash: fnv1a(content)))
        } catch {
            // The headings are still indexed below; only the document's record with its content hash is missing.
            AppLog.index.error("indexSingleFile: the document record was not written: \(error.localizedDescription)")
        }

        // Parse symbols inline (headings) — no directory scan
        let lines = content.components(separatedBy: "\n")
        for (i, line) in lines.enumerated() {
            let lineNum = i + 1
            if line.range(of: #"^#{1,6}\s+.+"#, options: .regularExpression) != nil {
                let level = line.prefix(while: { $0 == "#" }).count
                let text = String(line.dropFirst(level)).trimmingCharacters(in: .whitespaces)
                let symId = "sym_h_\(fnv1a("\(docId):\(lineNum):\(text)"))"
                await db.insertSymbol(SymbolRecord(id: symId, moduleId: modId, documentId: docId,
                                                   name: text, kind: "heading", lineStart: lineNum, lineEnd: lineNum, context: nil))
            }
        }

        AppLog.index.debug("indexSingleFile: parsed \(docId), \(content.count) chars")
    }

    private static func fnv1a(_ text: String) -> String {
        var hash: UInt32 = 0x811c9dc5
        for byte in text.utf8 { hash ^= UInt32(byte); hash = hash &* 0x01000193 }
        return String(hash, radix: 16)
    }
}
