import SwiftUI
import MarkViewCore

/// Files: what changes the disk or the repository (create, rename, move, trash, drop, archives, Git).
extension FileTreeView {
    /// Move files and folders to the macOS Trash after one confirmation; their open tabs close
    /// without saving, and the tree refreshes. Recoverable from the Trash, unlike a plain delete.
    func trash(_ urls: [URL]) {
        guard let fileOperations = window?.fileOperations else { return }
        guard !urls.isEmpty else { return }
        let alert = NSAlert()
        if urls.count == 1, let url = urls.first {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            alert.messageText = "Move “\(url.lastPathComponent)” to the Trash?"
            alert.informativeText = isDirectory
                ? "The folder and everything in it move to the Trash. Open documents from it close without saving."
                : "The file moves to the Trash. If it is open, its tab closes without saving."
        } else {
            alert.messageText = "Move \(urls.count) items to the Trash?"
            let names = urls.prefix(6).map { "• " + $0.lastPathComponent }.joined(separator: "\n")
            alert.informativeText = names + (urls.count > 6 ? "\n…and \(urls.count - 6) more" : "")
                + "\n\nFolders move with everything in them. Open documents from them close without saving."
        }
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let errors = fileOperations.trash(urls)
        selection.clear()
        listVersion += 1
        if !errors.isEmpty { showError(errors.joined(separator: "\n")) }
    }

    /// Choose a folder and move the items there; open tabs follow them.
    func moveAsking(_ urls: [URL]) {
        guard let fileOperations = window?.fileOperations else { return }
        guard !urls.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = destination ?? projectRootURL
        panel.prompt = "Move Here"
        panel.message = urls.count == 1 ? "Move “\(urls[0].lastPathComponent)” to:" : "Move \(urls.count) items to:"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let errors = fileOperations.transfer(urls, into: folder, copy: false)
        selection.clear()
        listVersion += 1
        if !errors.isEmpty { showError(errors.joined(separator: "\n")) }
    }

    func rename(_ url: URL) {
        guard let fileOperations = window?.fileOperations else { return }
        let alert = NSAlert()
        alert.messageText = "Rename “\(url.lastPathComponent)”"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = url.lastPathComponent
        alert.accessoryView = input
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = input
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if let error = fileOperations.rename(url, to: input.stringValue) { return showError(error) }
        selection.clear()
        listVersion += 1
    }

    func discard(_ files: [GitClient.GitFileStatus]) {
        let alert = NSAlert()
        alert.messageText = "Discard changes in \(files.count) file\(files.count == 1 ? "" : "s")?"
        alert.informativeText = "Uncommitted changes are lost; this cannot be undone."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        files.forEach { git.discardChanges($0.file) }
    }

    func fileGitStatus(_ url: URL) -> GitClient.GitFileStatus? {
        guard let root = git.workingDirectory else { return nil }
        let relative = url.path.replacingOccurrences(of: root.path + "/", with: "")
        return git.changedFiles.first(where: { $0.file == relative })
    }

    func stageAllInFolder(_ url: URL) {
        guard let root = git.workingDirectory else { return }
        let relative = url.path.replacingOccurrences(of: root.path + "/", with: "")
        for file in git.changedFiles where file.file.hasPrefix(relative) {
            git.stageFile(file.file)
        }
    }

    func openTerminal(at folderURL: URL) {
        // Open folder directly in Terminal.app via NSWorkspace (AR-11: no AppleScript fallback).
        let terminalURL = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([folderURL], withApplicationAt: terminalURL, configuration: config) { _, error in
            if let error {
                AppLog.fileTree.error("Failed to open Terminal at \(folderURL.path): \(error.localizedDescription)")
            }
        }
    }

    /// Add a file or folder to the repository's .gitignore (as an anchored path), once.
    func addToGitignore(_ url: URL, isDirectory: Bool) {
        guard let root = git.workingDirectory ?? fileTree.rootNode?.url else { return }
        tasks.store(Task {
            let top = await GitHubClient.execute(["rev-parse", "--show-toplevel"], in: root, git: true)
            let repo = URL(fileURLWithPath: top.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                           ? root.path : top.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
            let base = repo.standardizedFileURL.path + "/"
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(base) else { return showError("“\(url.lastPathComponent)” is outside the repository.") }
            await git.ignore(String(path.dropFirst(base.count)), isDirectory: isDirectory)
            listVersion += 1
        }, for: "gitignore")
    }

    func createNewFile(in folderURL: URL, ignored: Bool = false) {
        guard let fileOperations = window?.fileOperations else { return }
        let alert = NSAlert()
        alert.messageText = "New File"
        alert.informativeText = "Enter filename:"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 250, height: 24))
        input.stringValue = "untitled.md"
        alert.accessoryView = input
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            let fileURL: URL
            do { fileURL = try fileOperations.createFile(named: input.stringValue, in: folderURL) } catch {
                return showError((error as? FileOperationError)?.message ?? error.localizedDescription)
            }
            if ignored { addToGitignore(fileURL, isDirectory: false) }
            if mode == .tree { expanded.insert(FileBrowser.key(folderURL)) }
            listVersion += 1
            window?.openFile(fileURL)
        }
    }

    /// Files dropped on a folder: moved when they come from this project (⌥ Option copies,
    /// as in Finder), copied when they come from elsewhere (e.g. Finder).
    func drop(_ providers: [NSItemProvider], into folder: URL) -> Bool {
        guard let fileOperations = window?.fileOperations else { return false }
        let copyRequested = NSEvent.modifierFlags.contains(.option)
        let collected = DroppedFileURLs()
        let group = DispatchGroup()
        for provider in providers where provider.canLoadObject(ofClass: URL.self) {
            collect(provider, into: collected, group: group)
        }
        group.notify(queue: .main) {
            guard !collected.urls.isEmpty else { return }
            let errors = fileOperations.drop(collected.urls, into: folder, copyRequested: copyRequested)
            listVersion += 1
            dropTarget = nil
            if !errors.isEmpty { showError(errors.joined(separator: "\n")) }
        }
        return true
    }

    /// Reads one provider's file URL; `group` is left once it has arrived on the main queue.
    private func collect(_ provider: NSItemProvider, into collected: DroppedFileURLs, group: DispatchGroup) {
        group.enter()
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            DispatchQueue.main.async {
                if let url, url.isFileURL { collected.urls.append(url) }
                group.leave()
            }
        }
    }

    /// Unpack into a new folder next to the archive, or inside a folder the person picks.
    func extractArchive(_ url: URL, askFolder: Bool) {
        guard let fileOperations = window?.fileOperations else { return }
        var parent: URL?
        if askFolder {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.prompt = "Extract Here"
            panel.message = "A new folder named after the archive is made inside the folder you choose."
            panel.directoryURL = url.deletingLastPathComponent()
            guard panel.runModal() == .OK, let chosen = panel.url else { return }
            parent = chosen
        }
        guard archiveBusy == nil else { return }
        archiveBusy = "Extracting \(url.lastPathComponent)…"
        fileOperations.startExtract(url, into: parent) { result in
            archiveBusy = nil
            switch result {
            case .success(let folder): NSWorkspace.shared.activateFileViewerSelecting([folder])
            case .failure(let error) where error is CancellationError: break
            case .failure(let error): showError("Could not extract \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
    }

    /// Zip files and folders into a new .zip next to them.
    func compress(_ urls: [URL]) {
        guard let fileOperations = window?.fileOperations else { return }
        guard archiveBusy == nil, !urls.isEmpty else { return }
        archiveBusy = "Compressing \(urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) items")…"
        fileOperations.startCompress(urls) { result in
            archiveBusy = nil
            switch result {
            case .success(let zip): NSWorkspace.shared.activateFileViewerSelecting([zip])
            case .failure(let error) where error is CancellationError: break
            case .failure(let error): showError("Could not compress: \(error.localizedDescription)")
            }
        }
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.runModal()
    }

    func createNewFolder(in parentURL: URL) {
        guard let fileOperations = window?.fileOperations else { return }
        let alert = NSAlert()
        alert.messageText = "New Folder"
        alert.informativeText = "Enter folder name:"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 250, height: 24))
        input.stringValue = "New Folder"
        alert.accessoryView = input
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            do { guard try fileOperations.createFolder(named: input.stringValue, in: parentURL) != nil else { return } } catch {
                return showError((error as? FileOperationError)?.message ?? error.localizedDescription)
            }
            if mode == .tree { expanded.insert(FileBrowser.key(parentURL)) }
            listVersion += 1
        }
    }
}

/// Provider completions can arrive on arbitrary queues; only their main-queue handoffs mutate this collection.
@MainActor private final class DroppedFileURLs {
    var urls: [URL] = []
}
