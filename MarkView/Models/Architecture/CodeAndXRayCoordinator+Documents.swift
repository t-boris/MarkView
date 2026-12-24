import AppKit
import Foundation
import MarkViewCore

extension CodeAndXRayCoordinator {
    /// A file opened from the page, inside the X-Ray's folder or, for a folder X-Ray's answer, inside the open project.
    func openFile(_ request: XRayCommand.OpenFile, root: URL, architecture: ArchitectureStore) {
        let path = request.path
        guard let url = XRayCommand.file(at: path, root: root, projectRoot: project.root ?? root) else { return }
        // From the PR X-Ray: the viewer opens on the change ("Pull request" lens), showing
        // a fetched pull request's own version of the file (which may not exist here).
        // From the ⚡ search's answer: the viewer opens on the search's places in the file.
        if request.fromSearch { architecture.filters.markSearchFocus(path: path) }
        if request.fromPR {
            openPRFile(request, local: url)
            return
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        if request.explain { host?.explainFile(url); return }
        show(url, line: request.line, endLine: request.endLine, find: request.find)
    }

    /// The pull request's own version of the file, or the local one at `local` when there is none.
    private func openPRFile(_ request: XRayCommand.OpenFile, local url: URL) {
        let path = request.path
        architecture.review.markPRFocus(path: path)
        if let cached = architecture.review.prFileURL(path: path) {
            host?.openFile(cached, line: request.line, endLine: request.endLine)
            return
        }
        tasks.store(Task { @MainActor [weak self] in
            guard let self else { return }
            if let prFile = await self.architecture.review.resolvePRFileURL(path: path) {
                guard !Task.isCancelled else { return }
                self.host?.openFile(prFile, line: request.line, endLine: request.endLine)
                return
            }
            guard !Task.isCancelled, FileManager.default.fileExists(atPath: url.path) else { return }
            self.show(url, line: request.line, endLine: request.endLine, find: request.find)
        }, for: "openPRFile")
    }

    /// Open `url` in the viewer, or show it in Finder when it cannot be opened; Markdown scrolls to a heading or to where the
    /// document mentions something.
    private func show(_ url: URL, line: Int?, endLine: Int?, find: String?) {
        guard FileType.isOpenable(url) else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
        host?.openFile(url, line: line, endLine: endLine)
        if let text = find, !text.isEmpty, FileType.from(url: url) == .markdown {
            // The scroll waits for the page to show the document; a later open replaces it and closing the window cancels it.
            tasks.store(Task { [weak self] in
                try? await Task.sleep(nanoseconds: 600_000_000)
                guard !Task.isCancelled else { return }
                self?.host?.scrollToText(String(text.prefix(80)))
            }, for: "scroll-to-text")
        }
    }

    /// Send a fix request to the pull request's branch; the error, if any, is shown in an alert.
    func fixInPullRequest(prompt: String?, work: ParallelWork, architecture: ArchitectureStore) {
        guard let prompt else { return }
        let number = architecture.review.shownPRNumber
        tasks.store(Task { [weak self] in
            if let error = await self?.host?.fixInPullRequest(number, prompt: prompt, work: work) {
                self?.prompts.inform("Cannot fix in the pull request", error)
            }
        }, for: "fixInPullRequest")
    }

    /// Save an answer of the ⚡ search as a document of the project, and open it.
    func saveSearchAnswer(filterId: String, root: URL, architecture: ArchitectureStore) {
        let author = host?.defaultAuthor ?? ""
        if architecture.filters.understandingAnswers[filterId] != nil {
            saveUnderstandingAnswer(filterId: filterId, root: root, author: author, architecture: architecture)
            return
        }
        if let file = architecture.filters.saveSearchAnswer(filterId: filterId, root: root, author: author) {
            openSavedAnswer(file)
        }
    }

    private func saveUnderstandingAnswer(filterId: String, root: URL, author: String, architecture: ArchitectureStore) {
        tasks.store(Task { [weak self] in
            if let file = await architecture.filters.saveUnderstanding(filterId: filterId, root: root, author: author) {
                guard !Task.isCancelled else { return }
                self?.openSavedAnswer(file)
            }
        }, for: "saveUnderstanding")
    }

    private func openSavedAnswer(_ file: URL) {
        host?.refreshFileTree()
        host?.openFile(file, line: nil, endLine: nil)
    }

    /// A source of an "I need to understand" answer: a document of the project, a pull request or a commit.
    func openUnderstandingSource(filterId: String, sourceId: String, root: URL, architecture: ArchitectureStore) {
        guard let source = architecture.filters.understandingSource(filterId: filterId, sourceId: sourceId) else { return }
        if source.kind == .document {
            openSourceDocument(source.path, start: source.start, end: source.end, root: root)
        } else if source.kind == .pr || source.kind == .commit {
            if !source.url.isEmpty, UnderstandingAnswer.isGitHubURL(source.url, kind: source.kind, target: source.target),
               let url = URL(string: source.url) {
                NSWorkspace.shared.open(url)
            } else if source.kind == .commit {
                openCommitDocument(source.target, root: root)
            }
        }
    }

    /// Inside the X-Ray's folder, or (from a folder X-Ray) anywhere in the open project.
    private func openSourceDocument(_ source: String, start: Int?, end: Int?, root: URL) {
        if let path = UnderstandingAnswer.relativePath(source, root: root) {
            host?.openFile(root.appendingPathComponent(path), line: start, endLine: end)
        } else if let projectURL = project.root, let path = UnderstandingAnswer.relativePath(source, root: projectURL) {
            host?.openFile(projectURL.appendingPathComponent(path), line: start, endLine: end)
        }
    }

    private func openCommitDocument(_ hash: String, root: URL) {
        guard hash.count == 40, hash.allSatisfy(\.isHexDigit) else { return }
        tasks.store(Task { [weak self] in
            let result = await GitHubClient.execute(["show", "--format=fuller", "--stat", "--patch", hash, "--"], in: root, git: true)
            guard result.status == 0, !Task.isCancelled else { return }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("MarkView-commit-\(hash).md")
            // Indent rather than fence: commit content may itself contain fences.
            let text = "# Commit \(hash)\n\n" + result.stdout.components(separatedBy: "\n").map { "    " + $0 }.joined(separator: "\n")
            do { try AtomicFile.write(text, to: file); self?.host?.openFile(file, line: nil, endLine: nil) }
            catch { AppLog.workspace.error("Could not open the commit document") }
        }, for: "commitDocument")
    }
}
