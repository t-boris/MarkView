import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Deterministic structural indexer — no LLM.
/// Scans directory tree, parses markdown, records per-folder rows, indexes FTS5.
/// File I/O runs off the main thread, and so do the database writes: `SemanticDatabase` is an actor.
final class StructuralIndexer: Sendable {
    let db: SemanticDatabase
    let rootURL: URL
    /// Folders linked to the project (Task 59): their Markdown is indexed under `@linked/<name>/…` ids.
    let linkedFolders: [LinkedFolder]
    let progress: (@Sendable (String) -> Void)?

    init(db: SemanticDatabase, rootURL: URL, linkedFolders: [LinkedFolder] = [], progress: (@Sendable (String) -> Void)? = nil) {
        self.db = db
        self.rootURL = rootURL
        self.linkedFolders = linkedFolders
        self.progress = progress
    }

    // MARK: - Full Index

    /// Index the entire folder — skips if already indexed and no files changed.
    /// Runs file I/O on a background thread and the writes on the database actor.
    func indexAll() async {
        // Batch-fetch stored state up front — ONE query instead of one per file.
        // (Schema migrations ran when the database was opened, so by here it is the current scheme.)
        let existingModules = await db.allModules()
        let storedMeta = await db.allDocumentMeta()
        let isFirstIndex = existingModules.isEmpty

        // SINGLE tree walk: builds the module graph and classifies every markdown file
        // as changed/new (read + parsed) or unchanged (skipped via mtime match).
        progress?("Scanning directory tree...")
        let scan = await scanTree(storedMeta: storedMeta)

        // Incremental fast path: nothing changed and nothing deleted → leave the index as-is.
        if !isFirstIndex && scan.changedDocs.isEmpty {
            let deleted = Set(storedMeta.keys).subtracting(scan.seenDocIds)
            if deleted.isEmpty {
                progress?("Index up to date")
                AppLog.index.notice("Skipping — already indexed, no changes")
                return
            }
        }

        progress?("Indexing \(scan.changedDocs.count) changed files...")
        await writeModules(scan.modules)
        await writeChangedDocs(scan.changedDocs)
        progress?("Indexing complete")
        AppLog.index.notice("Indexed \(scan.changedDocs.count) changed of \(scan.seenDocIds.count) files")
    }

    // MARK: - Single-pass scan

    private struct ModuleRow {
        let url: URL
        let modId: String
        let parentId: String?
        let name: String
        let level: Int
        let fileCount: Int
    }
    private struct ScanResult {
        let modules: [ModuleRow]
        let changedDocs: [ParsedDoc]
        let seenDocIds: Set<String>
    }
    /// What the walk has collected so far.
    private struct ScanTally {
        var relDirs: Set<String> = [""]           // workspace-relative dirs ("" == root)
        var markdownCounts: [String: Int] = [:]   // direct .md children per relative dir
        var changedDocs: [ParsedDoc] = []
        var seenDocIds: Set<String> = []
        var fileCount = 0

        /// Counts a document and registers its directory with every ancestor, so intermediate
        /// dirs (that only contain subfolders) still become modules.
        mutating func see(docId: String) {
            let relDir = (docId as NSString).deletingLastPathComponent  // "" == workspace root
            markdownCounts[relDir, default: 0] += 1
            var ancestor = relDir
            while true {
                relDirs.insert(ancestor)
                if ancestor.isEmpty { break }
                ancestor = (ancestor as NSString).deletingLastPathComponent
            }
            seenDocIds.insert(docId)
            fileCount += 1
        }
    }
    private typealias StoredMeta = [String: (hash: String, mtime: Int?)]

    /// Walk the tree exactly once: derive the module graph from the directories
    /// encountered and classify each markdown file as unchanged (mtime match →
    /// skipped) or changed/new (read + parsed). All file I/O stays on a utility
    /// queue — no per-file hops to the main thread.
    private func scanTree(storedMeta: StoredMeta) async -> ScanResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async { [self] in
                continuation.resume(returning: scan(storedMeta: storedMeta))
            }
        }
    }

    private func scan(storedMeta: StoredMeta) -> ScanResult {
        let fm = FileManager.default
        // The project first, then every linked folder that still exists.
        let roots = [rootURL] + linkedFolders.map(\.url).filter { fm.fileExists(atPath: $0.path) }
        let enumerators = roots.compactMap {
            fm.enumerator(at: $0, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                          options: [.skipsHiddenFiles])
        }
        guard !enumerators.isEmpty else { return ScanResult(modules: [], changedDocs: [], seenDocIds: []) }

        let total = countMarkdown(in: roots)
        var tally = ScanTally()
        for enumerator in enumerators {
            while let url = enumerator.nextObject() as? URL {
                guard Self.isIndexedMarkdown(url) else { continue }
                scanFile(url, storedMeta: storedMeta, total: total, into: &tally)
            }
        }
        let modules = moduleRows(tally)

        progress?("Writing \(tally.changedDocs.count) files to index...")
        AppLog.index.notice("Scanned \(tally.fileCount) files, \(tally.changedDocs.count) changed")
        return ScanResult(modules: modules, changedDocs: tally.changedDocs, seenDocIds: tally.seenDocIds)
    }

    private static func isIndexedMarkdown(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "md" && !ProjectPaths.isInLocalFolder(url)
    }

    /// Cheap pre-count of .md files (no reads) so footer progress can show N/M.
    private func countMarkdown(in roots: [URL]) -> Int {
        var total = 0
        for root in roots {
            guard let counter = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                               options: [.skipsHiddenFiles]) else { continue }
            while let url = counter.nextObject() as? URL {
                if Self.isIndexedMarkdown(url) { total += 1 }
            }
        }
        return total
    }

    private func scanFile(_ url: URL, storedMeta: StoredMeta, total: Int, into tally: inout ScanTally) {
        // Everything below is derived from docId (the workspace-relative
        // path, or "@linked/<name>/…" in a linked folder) with pure "/" string
        // ops — no absolute-path matching, so Unicode/symlink normalization
        // can't desync the module tree.
        let docId = LinkedFolders.documentId(for: url, root: rootURL, linked: linkedFolders)
        tally.see(docId: docId)
        // Tick every 20 scanned files (changed or not) → smooth footer N/M.
        if tally.fileCount % 20 == 0 { progress?("\(tally.fileCount)/\(total)") }

        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            .map { Int($0.timeIntervalSince1970) }

        // Unchanged: known docId with a matching mtime → already in the DB, skip read+parse.
        if let stored = storedMeta[docId], let storedMtime = stored.mtime,
           let mtime = mtime, storedMtime == mtime {
            return
        }

        // Changed/new (or mtime unknown) → read and parse.
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return }
        let relDir = (docId as NSString).deletingLastPathComponent
        var parser = MarkdownStructureParser(docId: docId, moduleId: Self.moduleId(relDir), url: url, root: rootURL)
        parser.parse(content)
        tally.changedDocs.append(ParsedDoc(docId: docId, moduleId: parser.moduleId, filePath: url.path,
                                           contentHash: Self.fnv1a(content), content: content, mtime: mtime,
                                           symbols: parser.symbols, relations: parser.relations,
                                           ftsTitle: url.deletingPathExtension().lastPathComponent))
    }

    /// Module id of a workspace-relative directory. "/" + relDir reproduces the legacy
    /// absolute-minus-root form so symbol/module ids stay consistent.
    private static func moduleId(_ relDir: String) -> String {
        "mod_\(fnv1a(relDir.isEmpty ? "/" : "/" + relDir))"
    }

    /// The module graph from the relative-dir set (every entry is the root "" or a directory
    /// on a path to .md files — all real modules), parents before children:
    /// modules.parent_module_id has a FK to modules(module_id), so a child inserted before its
    /// parent is rejected.
    private func moduleRows(_ tally: ScanTally) -> [ModuleRow] {
        var modules: [ModuleRow] = []
        for relDir in tally.relDirs {
            let files = tally.markdownCounts[relDir] ?? 0
            if relDir.isEmpty {
                modules.append(ModuleRow(url: rootURL, modId: Self.moduleId(""), parentId: nil,
                                         name: rootURL.lastPathComponent, level: 0, fileCount: files))
                continue
            }
            let parentRel = (relDir as NSString).deletingLastPathComponent
            let level = relDir.split(separator: "/").count
            modules.append(ModuleRow(url: rootURL.appendingPathComponent(relDir),
                                     modId: Self.moduleId(relDir), parentId: Self.moduleId(parentRel),
                                     name: (relDir as NSString).lastPathComponent, level: level, fileCount: files))
        }
        modules.sort { $0.level < $1.level }
        return modules
    }

    /// Upsert the module graph (cheap — one batch).
    private func writeModules(_ modules: [ModuleRow]) async {
        for mod in modules {
            await db.upsertModule(ModuleRecord(id: mod.modId, name: mod.name, path: mod.url.path,
                                               parentId: mod.parentId, level: mod.level, fileCount: mod.fileCount))
        }
    }

    // MARK: - Write changed documents

    /// Write changed/new documents in chunks, yielding between batches so other users of
    /// the database are served in between. Unchanged documents are never touched.
    private func writeChangedDocs(_ docs: [ParsedDoc]) async {
        let rootName = rootURL.lastPathComponent
        let chunkSize = 50
        for chunkStart in stride(from: 0, to: docs.count, by: chunkSize) {
            let chunkEnd = min(chunkStart + chunkSize, docs.count)
            let chunk = docs[chunkStart..<chunkEnd]

            for doc in chunk {
                await upsertDocumentRow(doc, projectId: rootName)
                for sym in doc.symbols {
                    await db.insertSymbol(SymbolRecord(id: sym.id, moduleId: sym.moduleId, documentId: sym.documentId,
                                                       name: sym.name, kind: sym.kind, lineStart: sym.lineStart, lineEnd: sym.lineEnd,
                                                       context: sym.context))
                }
                for rel in doc.relations {
                    await db.insertRelation(RelationRecord(id: rel.id, sourceId: rel.sourceId, targetId: rel.targetId,
                                                           type: rel.type, sourceDoc: rel.sourceDoc, evidence: rel.evidence))
                }
                await db.indexDocumentFTS(documentId: doc.docId, title: doc.ftsTitle, content: doc.content)
            }

            // Yield between chunks
            await Task.yield()

            if chunkStart % 200 == 0 {
                progress?("Indexing \(chunkStart)/\(docs.count)...")
            }
        }

        AppLog.index.notice("Wrote \(docs.count) changed documents")
    }

    /// A failed document row is logged and the rest of the document is still indexed; its
    /// modification time is then not stored, so the next run reads the file again.
    private func upsertDocumentRow(_ doc: ParsedDoc, projectId: String) async {
        do {
            try await db.upsertDocument(DocumentRecord(id: doc.docId, projectId: projectId,
                                                       filePath: doc.filePath, fileName: (doc.filePath as NSString).lastPathComponent,
                                                       fileExt: "md", contentHash: doc.contentHash, fileMtime: doc.mtime))
        } catch {
            AppLog.index.error("Document row not written: \(error.localizedDescription, privacy: .private)")
        }
    }

    // MARK: - Helpers

    static func fnv1a(_ str: String) -> String {
        var hash: UInt32 = 0x811c9dc5
        for byte in str.utf8 { hash ^= UInt32(byte); hash = hash &* 0x01000193 }
        return String(hash, radix: 16)
    }
}
