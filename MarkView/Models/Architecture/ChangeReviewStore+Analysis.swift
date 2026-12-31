import Foundation
#if canImport(MarkViewCore)
#endif

/// The AI's architectural analysis of the loaded change.
extension ChangeReviewStore {
    /// The AI's architectural reading of the loaded change: what it does, which components
    /// it touches and how risky that is, new or broken links between parts, and what to
    /// check. One pass over the diff and the X-Ray's structure (no file reading), cached.
    func analyzePR(root: URL, db: SemanticDatabase?, fresh: Bool = false) {
        guard var overlay = prOverlay, overlay.analyzing != true else { return }
        overlay.analyzing = true
        prOverlay = overlay
        host.bump()
        let source = overlay.source
        let current = host.snapshot
        tasks.store(Task {
            // A task cancelled by `reset` finds the overlay gone and the status cleared, and leaves them alone.
            defer { if !Task.isCancelled { prOverlay?.analyzing = nil; host.bump(); host.setStatus(nil) } }
            host.setStatus("Analysing \(source.title)…")
            let diff = await currentDiff(of: source, root: root)
            guard !Task.isCancelled else { return }
            let request = analysisRequest(of: overlay, diff: diff, snapshot: current, root: root)
            do {
                let object = try await host.assistantCall(request, as: .xrayPrAnalysis, root: root, db: db, call: 0, fresh: fresh)
                let analysis = PRAnalysis(answer: object)
                if !Task.isCancelled, prOverlay?.source.id == source.id { prOverlay?.analysis = analysis }
            } catch is CancellationError {
                // `reset` ended it: there is nothing to report.
            } catch {
                host.setError("PR analysis failed: \(error.localizedDescription)")
            }
        }, for: "analyze")
    }

    /// The diff of the shown change as it is now, "" when it cannot be read.
    func currentDiff(of source: PRSource, root: URL) async -> String {
        let repo = prRepo ?? gitHubRepo
        let gitHub = GitHubSettings.enabled
        return await Task.detached { ChangeSource.diff(for: source, root: root, repo: repo, gitHub: gitHub) }.value ?? ""
    }

    private func analysisRequest(of overlay: PROverlay, diff: String, snapshot current: ArchitectureSnapshot?,
                                 root: URL) -> CLICompletion.Request {
        let touched = Self.touchedComponents(overlay.files, in: current)
        let links = overlay.dependencies.map { "- \($0.change): \($0.source) → \($0.target)" }.joined(separator: "\n")
        let clipped = ChangeDiff.clipped(diff, to: 120_000)
        var request = CLICompletion.Request(
            project: host.project,
            prompt: """
            System: \(current?.systemName ?? root.lastPathComponent) — \(current?.systemPurpose ?? "")
            Change: \(overlay.source.title)

            Components touched (files +added −removed):
            \(touched)

            Dependencies added or removed:
            \(links.isEmpty ? "(none found)" : links)

            ```diff
            \(clipped)
            ```
            """,
            systemPrompt: """
            You are a software architect reviewing a pull request for its effect on the system's architecture, \
            not code style. Say what the change does, how each touched component is affected and how risky that \
            is, which architectural risks it brings (new coupling between components or layers, broken \
            boundaries, changed contracts, APIs, schemas or events, deployment or migration impact), and the few \
            places a reviewer must check. Work only from what is given. Be concise.
            """ + "\n\n" + ArchitectureStore.graphLanguageLine,
            jsonSchema: Self.analysisSchema)
        request.timeout = 300
        return request
    }

    /// The changed files listed under the component of the X-Ray each belongs to.
    private static func touchedComponents(_ files: [PRFileChange], in current: ArchitectureSnapshot?) -> String {
        // Which component each changed file belongs to, from the X-Ray.
        let fileNodes = Dictionary((current?.view("modules")?.nodes ?? []).filter { $0.kind == "file" }
            .compactMap { node in node.path.map { ($0, node) } }, uniquingKeysWith: { a, _ in a })
        let components = Dictionary((current?.components ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // New files are not in the X-Ray yet: they belong to their nearest known folder's component.
        func component(of path: String) -> String {
            if let known = fileNodes[path]?.component { return known }
            var folder = (path as NSString).deletingLastPathComponent
            while true {
                if let assigned = current?.overrides[folder] ?? current?.assignments[folder]?.component { return assigned }
                if folder.isEmpty { return "" }
                folder = (folder as NSString).deletingLastPathComponent
            }
        }
        var byComponent: [String: [PRFileChange]] = [:]
        for file in files { byComponent[component(of: file.path), default: []].append(file) }
        return byComponent.sorted { $0.key < $1.key }.map { id, files -> String in
            let name = components[id].map { "\($0.name) [\(id)] — \($0.purpose)" } ?? "(no component)"
            return "- \(name)\n" + files.map { "    \($0.path) +\($0.additions) −\($0.deletions)" }.joined(separator: "\n")
        }.joined(separator: "\n")
    }

    private static var analysisSchema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "summary": ["type": "string", "description": "2-3 sentences: what the change does and why it matters architecturally."],
                "verdict": ["type": "string", "enum": ["approve", "attention", "risky"]],
                "impact": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "properties": [
                            "component": ["type": "string", "description": "Component id in brackets from the list, or empty."],
                            "risk": ["type": "string", "enum": ["low", "medium", "high"]],
                            "note": ["type": "string", "description": "At most 20 words: how the change affects this component."],
                        ],
                        "required": ["component", "risk", "note"],
                    ],
                ],
                "risks": ["type": "array", "items": ["type": "string"], "description": "Architectural risks: new coupling, broken layering, contract/API/schema changes, deployment impact."],
                "checks": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "properties": [
                            "path": ["type": "string"],
                            "line": ["type": "integer", "description": "Line in the new file, or 0."],
                            "note": ["type": "string", "description": "What to check there, at most 15 words."],
                        ],
                        "required": ["path", "line", "note"],
                    ],
                ],
            ],
            "required": ["summary", "verdict", "impact", "risks", "checks"],
        ]
    }
}

private extension PRAnalysis {
    /// The assistant's answer to the analysis request.
    init(answer object: [String: Any]) {
        self.init(
            summary: object["summary"] as? String ?? "",
            verdict: object["verdict"] as? String ?? "attention",
            impact: (object["impact"] as? [[String: Any]] ?? []).map {
                .init(component: ($0["component"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "[] ")),
                      risk: $0["risk"] as? String ?? "low", note: $0["note"] as? String ?? "")
            },
            risks: object["risks"] as? [String] ?? [],
            checks: (object["checks"] as? [[String: Any]] ?? []).compactMap { raw in
                guard let path = raw["path"] as? String else { return nil }
                return .init(path: path.hasPrefix("b/") ? String(path.dropFirst(2)) : path,
                             line: raw["line"] as? Int ?? 0, note: raw["note"] as? String ?? "")
            })
    }
}
