import Foundation
import os
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Docs view and coverage

extension ArchitectureScanner {
    /// What one document says on its own, read off the scanning thread.
    private struct DocFacts: Sendable { var chapter: BookBuilder.Chapter?; var tokens: [String] = [] }

    /// What a mention in a document can point at.
    private struct MentionTargets {
        let files: Set<String>
        let dirs: Set<String>
        let basenames: [String: [String]]

        init(sourcePaths: Set<String>) {
            var basenames: [String: [String]] = [:]
            for path in sourcePaths { basenames[(path as NSString).lastPathComponent, default: []].append(path) }
            self.files = sourcePaths
            self.dirs = Set(sourcePaths.flatMap(ArchitectureScanner.ancestorFolders))
            self.basenames = basenames
        }

        /// The source file ("f:") or folder ("d:") a path-like mention names, if any.
        func reference(for raw: String) -> String? {
            var token = raw.trimmingCharacters(in: CharacterSet(charactersIn: "./"))
            if token.hasPrefix("./") { token.removeFirst(2) }
            if files.contains(token) { return "f:" + token }
            if dirs.contains(token) { return "d:" + token }
            guard !token.contains("/"), let candidates = basenames[token], candidates.count == 1 else { return nil }
            return "f:" + candidates[0]
        }
    }

    /// The folders that contain `path`, nearest first; the project root is left out.
    static func ancestorFolders(of path: String) -> [String] {
        var dirs: [String] = []
        var dir = (path as NSString).deletingLastPathComponent
        while !dir.isEmpty { dirs.append(dir); dir = (dir as NSString).deletingLastPathComponent }
        return dirs
    }

    /// The Book view (`BookBuilder`) plus what each document says about the code, for coverage.
    func buildDocsView(docs: [String], sourcePaths: Set<String>, contents: [String: String])
        -> (ArchView, [String: Set<String>]) {
        let sortedDocs = docs.sorted()
        let facts = readDocFacts(sortedDocs, sourcePaths: sourcePaths, contents: contents)
        // The book: parts, chapters, nested sections and the links between them.
        let book = BookBuilder.build(chapters: facts.compactMap(\.chapter), rootName: root.lastPathComponent)

        // What each document says about the code: links to source files and path-like mentions.
        let targets = MentionTargets(sourcePaths: sourcePaths)
        var refs: [String: Set<String>] = [:]   // doc path → referenced source files/dirs ("f:" / "d:" prefixed)
        for (doc, fact) in zip(sortedDocs, facts) {
            var mentioned = Self.linkedSources(from: doc, chapter: fact.chapter, sourcePaths: sourcePaths)
            mentioned.formUnion(fact.tokens.compactMap(targets.reference))
            if !mentioned.isEmpty { refs[doc] = mentioned }
        }
        return (ArchView(id: "docs", nodes: book.nodes, edges: book.edges), refs)
    }

    private func readDocFacts(_ docs: [String], sourcePaths: Set<String>, contents: [String: String]) -> [DocFacts] {
        // Anchored at the start of a token, so matching does not restart inside every word.
        let pathToken = Self.pattern(#"(?<![A-Za-z0-9_\-./])(?:[A-Za-z0-9_\-.]*[A-Za-z0-9_\-]/[A-Za-z0-9_\-./]+|[A-Za-z0-9_\-]+\.[A-Za-z0-9]{1,6})"#)
        // Reading each document is independent: do it on every core, assemble in order.
        let results = OSAllocatedUnfairLock(initialState: [DocFacts](repeating: DocFacts(), count: docs.count))
        DispatchQueue.concurrentPerform(iterations: docs.count) { i in
            let text = contents[docs[i]] ?? read(docs[i])
            let fact = DocFacts(chapter: BookBuilder.chapter(path: docs[i], text: text),
                                tokens: sourcePaths.isEmpty ? [] : Self.matches(pathToken, in: text, group: 0))
            results.withLock { $0[i] = fact }
        }
        return results.withLock { $0 }
    }

    /// Source files a document links to with a Markdown (not wiki) link.
    private static func linkedSources(from doc: String, chapter: BookBuilder.Chapter?,
                                      sourcePaths: Set<String>) -> Set<String> {
        let base = (doc as NSString).deletingLastPathComponent
        var refs: Set<String> = []
        for link in chapter?.links ?? [] where !link.wiki && !link.target.isEmpty {
            let resolved = BookBuilder.normalize(base.isEmpty ? link.target : base + "/" + link.target)
            if sourcePaths.contains(resolved) { refs.insert("f:" + resolved) }
        }
        return refs
    }

    /// Resolve `a/./b/../c` without touching the file system.
    static func normalize(_ path: String) -> String { BookBuilder.normalize(path) }

    /// none: no document mentions the file or a folder containing it.
    /// fresh: a mentioning document changed at or after the file's last commit.
    /// stale: every mentioning document is older than the file's last change.
    func computeCoverage(sources: [String], docRefs: [String: Set<String>], times: [String: Int])
        -> [String: CoverageEntry] {
        let mentions = Self.mentions(docRefs: docRefs, sources: sources)
        var coverage: [String: CoverageEntry] = [:]
        for file in sources {
            var docs = mentions.files[file] ?? []
            docs += Self.ancestorFolders(of: file).flatMap { mentions.dirs[$0] ?? [] }
            let unique = Array(Set(docs)).sorted()
            coverage["m:" + file] = CoverageEntry(status: coverageStatus(of: file, docs: unique, times: times), docs: unique)
        }
        return coverage
    }

    /// Which documents mention each file and each specific folder.
    private static func mentions(docRefs: [String: Set<String>], sources: [String])
        -> (files: [String: [String]], dirs: [String: [String]]) {
        // Mentioning a broad folder ("services/", "apps/") does not document what is
        // inside it; only specific folders (≤ 25 source files) count.
        var filesInDir: [String: Int] = [:]
        for file in sources {
            for dir in ancestorFolders(of: file) { filesInDir[dir, default: 0] += 1 }
        }
        var docsForFile: [String: [String]] = [:]
        var docsForDir: [String: [String]] = [:]
        for (doc, targets) in docRefs {
            for target in targets {
                let path = String(target.dropFirst(2))
                if target.hasPrefix("f:") {
                    docsForFile[path, default: []].append(doc)
                } else if (filesInDir[path] ?? 0) <= 25 {
                    docsForDir[path, default: []].append(doc)
                }
            }
        }
        return (docsForFile, docsForDir)
    }

    private func coverageStatus(of file: String, docs: [String], times: [String: Int]) -> String {
        guard !docs.isEmpty else { return "none" }
        func time(_ path: String) -> Int {
            if let t = times[path] { return t }
            let url = root.appendingPathComponent(path)
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return Int(date.timeIntervalSince1970)
        }
        let codeTime = time(file)
        return docs.contains { time($0) >= codeTime } ? "fresh" : "stale"
    }
}
