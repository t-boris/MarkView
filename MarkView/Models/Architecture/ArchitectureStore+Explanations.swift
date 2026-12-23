import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - Why a link exists (click on an arrow) and descriptions on demand

extension ArchitectureStore {
    /// The AI's explanation of one link, streamed.
    struct EdgeNote: Codable {
        var text: String
        var pending: Bool
        /// Code lines behind the link (file → file imports or calls), shown as evidence.
        var evidence: [String]
    }

    /// One arrow of a view.
    struct EdgeLink {
        let view: String
        let source: String
        let target: String
        let kind: String
        let label: String?
    }

    /// The two boxes of an arrow and the files each stands for.
    private struct EdgeEnds {
        let source: ArchNode
        let target: ArchNode
        let sourceFiles: [String]
        let targetFiles: [String]
    }

    /// Files a node of a view stands for: itself, the files below it, a component's files,
    /// the modules a deployment node runs.
    private func memberFiles(of node: ArchNode, in view: ArchView) -> [String] {
        var children: [String: [ArchNode]] = [:]
        for child in view.nodes {
            if let parent = child.parent { children[parent, default: []].append(child) }
        }
        var out: [String] = []
        func walk(_ id: String) {
            for child in children[id] ?? [] {
                if child.kind == "file", let path = child.path { out.append(path) }
                walk(child.id)
            }
        }
        if node.kind == "file", let path = node.path { return [path] }
        walk(node.id)
        if out.isEmpty, let path = node.path, !path.isEmpty {
            // A folder or a deployment node's module: the modules view's files under that path.
            out = (snapshot?.view("modules")?.nodes ?? []).filter { $0.kind == "file" && ($0.path ?? "").hasPrefix(path + "/") }.compactMap(\.path)
        }
        return out
    }

    /// Explain an arrow: why `source` depends on / calls `target`. The code lines behind the link
    /// are found first (imports and references of the target's files in the source's files);
    /// the AI reads them and the project and explains the link. Kept for the session.
    func explainEdge(_ link: EdgeLink, root: URL, db: SemanticDatabase?, fresh: Bool = false) {
        let key = "\(link.view)|\(link.source)|\(link.target)"
        if !fresh, let note = edgeNotes[key], note.pending || !note.text.isEmpty { return }
        guard let snapshot, let view = snapshot.view(link.view) ?? (link.view == "pr" ? snapshot.view("logical") : nil),
              let a = view.nodes.first(where: { $0.id == link.source }),
              let b = view.nodes.first(where: { $0.id == link.target }) else { return }
        edgeNotes[key] = EdgeNote(text: "", pending: true, evidence: [])
        revision += 1
        let ends = EdgeEnds(source: a, target: b, sourceFiles: memberFiles(of: a, in: view),
                            targetFiles: memberFiles(of: b, in: view))
        let aFiles = ends.sourceFiles, bFiles = ends.targetFiles
        tasks.store(Task {
            let evidence = await Task.detached { Self.linkEvidence(from: aFiles, to: bFiles, root: root) }.value
            guard !Task.isCancelled else { return }
            edgeNotes[key]?.evidence = evidence
            revision += 1
            await streamExplanation(edgeRequest(link, ends: ends, evidence: evidence, root: root), key: key, db: db)
        }, for: "edge:" + key)
    }

    private func edgeRequest(_ link: EdgeLink, ends: EdgeEnds, evidence: [String], root: URL) -> CLICompletion.Request {
        let describe = { (node: ArchNode) -> String in
            var line = "\(node.name) (\(node.kind))"
            if let path = node.path, !path.isEmpty { line += " at \(path)" }
            if let summary = node.summary { line += " — \(summary)" }
            return line
        }
        let aFiles = ends.sourceFiles, bFiles = ends.targetFiles
        var request = CLICompletion.Request(
            project: project,
            prompt: """
            Link in the X-Ray (\(link.view) view): \(describe(ends.source))  →  \(describe(ends.target))
            Kind: \(link.kind)\(link.label.map { " (\($0))" } ?? "")
            Files on the source side: \(aFiles.prefix(25).joined(separator: ", "))\(aFiles.count > 25 ? " …" : "")
            Files on the target side: \(bFiles.prefix(25).joined(separator: ", "))\(bFiles.count > 25 ? " …" : "")

            Code lines where the source side refers to the target side:
            \(evidence.isEmpty ? "(none found by name — search the project)" : evidence.joined(separator: "\n"))
            """,
            systemPrompt: """
            You explain one arrow of an architecture map to an engineer. Say why the source depends on or \
            calls the target: what it uses from it, for which feature or flow, and through which code \
            (`path:line`, function names). Then say whether the link is expected for this architecture or \
            a smell (wrong direction, layer violation, hidden coupling), and what would break if the target \
            changed. Read the files named (read-only) to be concrete. Short Markdown: 3–8 sentences or \
            bullets, no headings.
            """ + "\n\n" + ActionOutputLanguage.explanationLine(),
            readableFolder: root)
        request.model = request.xrayModel
        request.effort = "low"
        request.timeout = 300
        return request
    }

    /// One delta of the streamed explanation; the re-renders are coalesced.
    private func append(_ text: String, to streamed: StreamedText, note key: String) {
        streamed.value += text
        edgeNotes[key]?.text = streamed.value
        tasks.coalesce(key: "edge-refresh:" + key) { self.revision += 1 }
    }

    private func streamExplanation(_ request: CLICompletion.Request, key: String, db: SemanticDatabase?) async {
        let streamed = StreamedText()
        do {
            let (answer, result) = try await AIOperation<CLICompletion.Request, String>.text(name: "xray-link").execute(request, onDelta: { text in
                Task { @MainActor in self.append(text, to: streamed, note: key) }
            })
            result.record(in: db)
            guard !Task.isCancelled else { return }
            edgeNotes[key]?.text = answer.isEmpty ? streamed.value : answer
        } catch is CancellationError {
            // `reset` or a fresh question for this link ended it: the note is not this task's any more.
            return
        } catch {
            edgeNotes[key]?.text = "Failed: \(error.localizedDescription)"
        }
        edgeNotes[key]?.pending = false
        revision += 1
    }

    /// Lines in the source files that name one of the target files (by module name), at most 20.
    nonisolated private static func linkEvidence(from sources: [String], to targets: [String], root: URL) -> [String] {
        let names = Set(targets.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }.filter { $0.count > 2 })
        guard !names.isEmpty else { return [] }
        var out: [String] = []
        for path in sources.prefix(200) {
            guard let text = try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) else { continue }
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.count < 240, names.contains(where: { trimmed.contains($0) }) else { continue }
                out.append("\(path):\(index + 1): \(trimmed)")
                if out.count >= 20 { return out }
            }
        }
        return out
    }

    // MARK: - Descriptions on demand

    /// Describe one folder, file or component when the user selects it.
    func describe(viewId: String, nodeId: String, root: URL, db: SemanticDatabase?) {
        guard let current = snapshot, let view = current.view(viewId),
              let node = view.nodes.first(where: { $0.id == nodeId }),
              Self.needsDescription(node), let path = node.path,
              !describing.contains(nodeId) else { return }
        describing.insert(nodeId)
        revision += 1
        tasks.store(Task {
            // A task cancelled by `reset` finds `describing` cleared and leaves it alone.
            defer { if !Task.isCancelled { describing.remove(nodeId); revision += 1 } }
            let children = view.nodes.filter { $0.parent == nodeId }.prefix(30).map(\.name).joined(separator: ", ")
            let request = descriptionRequest(for: node, path: path, children: children, root: root)
            do {
                let (answer, result) = try await AIOperation<CLICompletion.Request, String>.text(name: "xray-describe").execute(request)
                result.record(in: db)
                let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !Task.isCancelled, !text.isEmpty else { return }
                storeDescription(text, of: node, db: db)
            } catch is CancellationError {
                // `reset` or a new request for this node ended it: there is nothing to report.
            } catch {
                self.error = "Could not describe \(node.name): \(error.localizedDescription)"
            }
        }, for: "describe:" + nodeId)
    }

    private static func needsDescription(_ node: ArchNode) -> Bool {
        (node.summary == nil || node.summarySignature != node.signature) && ["dir", "package", "file"].contains(node.kind)
    }

    private func descriptionRequest(for node: ArchNode, path: String, children: String, root: URL) -> CLICompletion.Request {
        var request = CLICompletion.Request(
            project: project,
            prompt: node.kind == "file"
                ? "Describe the file \(path)."
                : "Describe the folder \(path). It contains: \(children).",
            systemPrompt: """
            You explain code to an engineer new to this project. In 2-3 sentences say what this \
            \(node.kind == "file" ? "file" : "folder") is responsible for, what it provides to the rest of the \
            system and anything notable. Read it in the working directory; do not modify anything. Plain text only.
            """ + "\n\n" + Self.graphLanguageLine,
            readableFolder: root)
        request.timeout = 300
        return request
    }

    /// Store on the Modules node (the source of truth) and re-derive the Logical view.
    private func storeDescription(_ text: String, of node: ArchNode, db: SemanticDatabase?) {
        guard var next = snapshot else { return }
        if let m = next.views.firstIndex(where: { $0.id == "modules" }),
           let i = next.views[m].nodes.firstIndex(where: { $0.path == node.path && $0.kind == node.kind }) {
            next.views[m].nodes[i].summary = text
            next.views[m].nodes[i].summarySignature = next.views[m].nodes[i].signature
        }
        next = LogicalView.apply(next)
        commit(next, db: db)
    }
}
