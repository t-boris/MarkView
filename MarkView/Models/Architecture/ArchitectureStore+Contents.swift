import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Contents

extension ArchitectureStore {
    private static let maxLocalOutlines = 5000

    /// The snapshot with each file's contents under its Logical-view box.
    func withContents(_ snapshot: ArchitectureSnapshot) -> ArchitectureSnapshot {
        XRayContent.addingOutlines(to: snapshot, outlines: outlines)
    }

    /// Files of the Logical view with their language and size.
    private var contentFiles: [(path: String, language: String?)] {
        (snapshot?.view("logical")?.nodes ?? snapshot?.view("modules")?.nodes ?? []).compactMap { node in
            guard node.kind == "file", let path = node.path else { return nil }
            return (path, node.language)
        }
    }

    /// Load stored outlines, then build local outlines for new or changed files.
    func outlineContents(root: URL) {
        tasks.store(Task { await buildOutlines(root: root) }, for: "outline")
    }

    /// Use a fast local pass for every file without a reusable outline. Deeper AI
    /// outlines are requested from an individual file's details panel.
    func buildOutlines(root: URL) async {
        let files = contentFiles
        guard !files.isEmpty else { return }
        let language = ActionOutputLanguage.current
        let stored = await Task.detached(priority: .utility) { XRayContent.loadFresh(root: root, paths: files.map(\.path)) }.value
        guard !Task.isCancelled else { return }
        outlines = stored.filter { $0.value.source != "ai" || $0.value.language == language }
        revision += 1

        let missing = files.filter { outlines[$0.path] == nil }
        if progress?.step == 5 {
            progress?.current = "Building local file outlines"
            progress?.total = min(missing.count, Self.maxLocalOutlines)
            progress?.unit = "files"
        }
        let batch = Array(missing.prefix(Self.maxLocalOutlines))
        let found = await Task.detached(priority: .utility) { Self.localOutlines(of: batch, root: root) }.value
        guard !Task.isCancelled else { return }
        outlines.merge(found) { old, new in old.source == "ai" ? old : new }
        if progress?.step == 5 { progress?.done = min(missing.count, Self.maxLocalOutlines) }
        revision += 1
    }

    /// Declaration outlines of the files that can be read as text; stops when the task is cancelled.
    nonisolated private static func localOutlines(of files: [(path: String, language: String?)],
                                                  root: URL) -> [String: XRayContent.Outline] {
        let indexed = try? SourceCodeIndex.stored(root: root, scope: "xray")
        var result: [String: XRayContent.Outline] = [:]
        for file in files {
            guard !Task.isCancelled else { break }
            let url = root.appendingPathComponent(file.path)
            guard let signature = XRayContent.signature(of: url) else { continue }
            if let indexed, indexed.contains(file.path), file.language != "html" {
                result[file.path] = XRayContent.indexedOutline(indexed.declarations(in: file.path), signature: signature)
                continue
            }
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  let outline = XRayContent.localOutline(text: text, language: file.language, signature: signature) else { continue }
            XRayContent.save(outline, root: root, path: file.path)
            result[file.path] = outline
        }
        return result
    }

    /// Deepen one file's local outline with the configured X-Ray assistant.
    func outlineFile(path: String, root: URL, db: SemanticDatabase?) {
        guard !outlining.contains(path) else { return }
        let language = contentFiles.first { $0.path == path }?.language
        if error?.hasPrefix("Could not outline ") == true { error = nil }
        outlining.insert(path)
        revision += 1
        tasks.store(Task { await outlineWithAssistant(path, language: language, root: root, db: db) }, for: "outline:" + path)
    }

    private func outlineWithAssistant(_ path: String, language: String?, root: URL, db: SemanticDatabase?) async {
        // A task cancelled by `reset` finds `outlining` cleared and leaves it alone: it may hold another workspace's file by now.
        defer { if !Task.isCancelled { outlining.remove(path); revision += 1 } }
        let url = root.appendingPathComponent(path)
        guard let signature = XRayContent.signature(of: url),
              let text = await Task.detached(priority: .utility, operation: { try? String(contentsOf: url, encoding: .utf8) }).value
        else {
            if !Task.isCancelled { self.error = "Could not read \((path as NSString).lastPathComponent)." }
            return
        }
        guard !Task.isCancelled else { return }
        let outputLanguage = ActionOutputLanguage.current
        var request = CLICompletion.Request(
            project: project,
            prompt: XRayContent.numbered(text, name: path),
            systemPrompt: Self.outlineSystemPrompt(language: language, outputLanguage: outputLanguage),
            jsonSchema: XRayContent.documentSchema)
        request.timeout = 60
        do {
            let object = try await xrayCall(request, as: .xrayOutline, root: root, db: db, call: 99,
                                            options: XRayCallOptions(trackProgress: false))
            let outline = XRayContent.assistantOutline(from: object, text: text, signature: signature, language: outputLanguage)
            guard !Task.isCancelled, !outline.collections.isEmpty else { return }
            outlines[path] = outline
            XRayContent.save(outline, root: root, path: path)
        } catch is CancellationError {
            return
        } catch {
            self.error = XRayContent.outlineFailureMessage(path: path, error: error)
        }
    }

    private static func outlineSystemPrompt(language: String?, outputLanguage: String) -> String {
        let languageLine = XRayContent.languageLine(summaries: outputLanguage == ActionOutputLanguage.documentLanguage
                                                    ? "the language of the file" : outputLanguage)
        if XRayContent.isDocument(language) { return XRayContent.documentSystemPrompt(languageLine: languageLine) }
        return language == "html"
            ? XRayContent.htmlSystemPrompt(languageLine: languageLine)
            : XRayContent.codeSystemPrompt(languageLine: languageLine)
    }
}
