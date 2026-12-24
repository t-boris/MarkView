import AppKit
import Foundation
import MarkViewCore

/// The review: the reviewer's requests, going back to a version, approval, and recording what each of them changed.
extension PrototypeSession {
    /// One reviewer request, with the element pointed at in the preview and the images sent with it. The screenshot of
    /// the element goes along only when `withScreenshot` is on.
    func send(_ text: String, withScreenshot: Bool = false) {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let shot = pick != nil && withScreenshot ? pickShot : nil
        guard !isBusy, hasSite, !typed.isEmpty || !attachments.isEmpty else { return }
        let instruction = typed.isEmpty ? "Look at the attached image(s) and make the prototype match." : typed
        let pick = self.pick, target = self.target
        var files: [(url: URL, note: String)] = []
        var thumbnails: [NSImage] = []
        do {
            for (index, attachment) in attachments.items.enumerated() {
                files.append((try PrototypeImages.save(attachment.data, in: folder), "image \(index + 1) from the reviewer"))
                thumbnails.append(attachment.image)
            }
            if let shot, let pick {
                files.append((try PrototypeImages.save(shot, in: folder), "screenshot of the element the reviewer pointed at (\(pick.selector))"))
                if let image = NSImage(data: shot) { thumbnails.append(image) }
            }
        } catch {
            messages.append(Message(role: .error, text: "Could not save the images: \(error.localizedDescription)"))
            return
        }
        let aimed = pick.map { "[\($0.selector)] " } ?? target.map { "[\($0.kind): \($0.name)] " } ?? ""
        messages.append(Message(role: .user, text: aimed + instruction, images: thumbnails,
                                imageNames: files.map { $0.url.lastPathComponent }))
        self.pick = nil
        self.target = nil
        attachments.removeAll()
        pickMode = false
        run(Request(instruction: instruction, pick: pick, files: files, target: target))
    }

    /// Clears the review conversation and the images sent with it. The prototype, its versions and the review history in the
    /// manifest stay, so the specification and the handoff lose nothing; each request is sent without the conversation anyway.
    func clearConversation() {
        guard !isBusy else { return }
        removeSentImages()
        restoredDraft = nil
        let version = manifest.version
        messages = [Message(role: .assistant, text: version > 0
            ? "Conversation cleared. The prototype is at v\(version); every version is still under Versions."
            : "Conversation cleared.")]
    }

    /// The conversation is cleared even when the images cannot be removed: they stay on disk, unused, and the failure is logged.
    private func removeSentImages() {
        let attachments = folder.appendingPathComponent("attachments", isDirectory: true)
        guard FileManager.default.fileExists(atPath: attachments.path) else { return }
        do {
            try FileManager.default.removeItem(at: attachments)
        } catch {
            AppLog.workspace.error("Could not remove the images of a cleared conversation: \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Runs the request of a failed message again, without adding the question to the conversation twice.
    func retry(_ request: Request) {
        guard !isBusy else { return }
        run(request)
    }

    /// Puts the text of a failed request back into the input field.
    func edit(_ request: Request) {
        restoredDraft = request.instruction
        // The edited request is aimed at what the failed one was aimed at (REQ-008).
        if let pick = request.pick { self.pick = pick } else { target = request.target }
    }

    private func run(_ request: Request) {
        let instruction = request.instruction, pick = request.pick, files = request.files, target = request.target
        beginRun("Working on your request")
        task = Task { [self] in
            defer { endRun() }
            do {
                let revision = PrototypeAI.Revision(folder: folder, instruction: instruction, pick: pick, attachments: files,
                                                    runtimeErrors: runtimeErrors, mode: manifest.mode, sources: manifest.sources,
                                                    target: target)
                let context = PrototypeAI.RunContext(root: root, language: promptLanguage, record: record, stage: stageReporter())
                let outcome = try await PrototypeAI.revise(revision, in: context)
                // An answer that changed nothing is shown as it is: no new version, no preview round (BUG-051).
                guard !outcome.written.isEmpty else {
                    messages.append(Message(role: .assistant, text: outcome.summary))
                    return
                }
                if !outcome.screens.isEmpty { manifest.screens = outcome.screens }
                try accept(instruction: instruction, summary: outcome.summary)
                messages.append(Message(role: .assistant, text: outcome.summary))
                // Only a change that can break a screen is worth opening every screen again.
                let touchesScreens = outcome.written.contains { $0.hasPrefix("screens/") || $0 == "app.js" || $0 == "index.html" }
                await settleAndFix(language: promptLanguage, audit: touchesScreens)
            } catch is CancellationError {
                messages.append(Message(role: .error, text: "Stopped. The prototype is unchanged.", retry: request))
            } catch {
                messages.append(Message(role: .error, text: error.localizedDescription, retry: request))
            }
        }
    }

    /// Makes `version` the live prototype again, as a new version so the history stays complete. The preview
    /// shows the screens again, and in code mode the component links are scanned from the restored files, so
    /// the manifest matches what is on disk (REQ-007).
    func revert(to version: Int) {
        guard !isBusy else { return }
        do {
            try PrototypeFiles.restore(folder: folder, version: version)
            show(page: nil)
            if manifest.mode == .code {
                manifest.components = PrototypeFiles.rescanComponents(in: siteFolder, known: manifest.components)
                if let selected = selectedComponent, component(at: selected) == nil { selectedComponent = nil }
            }
            try accept(instruction: "Go back to v\(version)", summary: "Restored the prototype of v\(version).", baselineFrom: version)
            messages.append(Message(role: .assistant, text: "Went back to v\(version) (saved as v\(manifest.version))."))
        } catch {
            messages.append(Message(role: .error, text: error.localizedDescription))
        }
    }

    /// Approves the current version: writes the specification and packs prototype, spec and history into a zip.
    func approveAndExport() {
        guard !isBusy, hasSite else { return }
        beginRun("Writing the specification")
        task = Task { [self] in
            defer { endRun() }
            do {
                let context = PrototypeAI.RunContext(root: root, language: languageNote, record: record, stage: stageReporter())
                let spec = try await PrototypeAI.specification(folder: folder, manifest: manifest, in: context)
                stage = "Packing the archive"; log("Packing the archive")
                let folder = self.folder, manifest = self.manifest
                let root = self.root
                let zip = try await Task.detached(priority: .userInitiated) {
                    try PrototypeExport.packageArchive(root: root, folder: folder, manifest: manifest, spec: spec)
                }.value
                try AtomicFile.write(spec, to: folder.appendingPathComponent("SPEC.md"))
                self.manifest.approved = true
                try PrototypeFiles.saveManifest(self.manifest, in: folder)
                archive = zip
                messages.append(Message(role: .assistant, text: "Approved v\(manifest.version). The package is ready: \(zip.lastPathComponent)"))
            } catch is CancellationError {
                messages.append(Message(role: .error, text: "Stopped."))
            } catch {
                messages.append(Message(role: .error, text: error.localizedDescription))
            }
        }
    }

    /// A prototype from code made before MarkView owned the page structure (BUG-060) has a page as tall as its content, so a widget that
    /// fills its box shows only its toolbar; one made from a Tailwind app before MarkView carried Tailwind (BUG-063) has utility classes
    /// without a rule, so it opens as raw HTML. Opening it adds what is missing and saves that as a version of its own. No assistant
    /// run, and nothing at all for a prototype that has them.
    func ensurePageStructure() async {
        guard manifest.mode == .code, manifest.version > 0, !isBusy, hasSite else { return }
        let site = siteFolder
        let (structure, tailwind) = await Task.detached {
            (PrototypeShellStructure.needsApplying(site: site), PrototypeTailwind.needsApplying(site: site))
        }.value
        guard (structure || tailwind), !isBusy else { return }
        var summary: [String] = [], found: [String] = []
        if structure {
            summary.append("MarkView linked the page structure (markview/structure.css): the page and #app have a definite height, so widgets that fill their box show their content.")
            found.append("The page had no fixed height, so a widget that fills its box showed only its toolbar.")
        }
        if tailwind {
            summary.append("MarkView added Tailwind (markview/tailwind.js): the source stylesheet is Tailwind v4, so the utility classes of the screens had no rules and the prototype showed raw HTML.")
            found.append("The prototype is made from a Tailwind app and its utility classes had no styles, so it showed plain HTML.")
        }
        do {
            try accept(instruction: "", summary: summary.joined(separator: " "))
            messages.append(Message(role: .assistant, text: "This prototype lacked what MarkView adds itself. " + found.joined(separator: " ")
                + " MarkView fixed it as v\(manifest.version); no assistant run. Every earlier version is still under Versions."))
        } catch {
            messages.append(Message(role: .error, text: error.localizedDescription))
        }
    }

    /// Called by the preview for each JavaScript error the page raises.
    func report(error text: String) {
        guard runtimeErrors.count < 5, !runtimeErrors.contains(text) else { return }
        runtimeErrors.append(text)
    }

    // MARK: - Versions

    /// Records a new accepted version: history, snapshot, manifest, preview reload.
    func accept(instruction: String, summary: String, baselineFrom: Int? = nil) throws {
        manifest.version += 1
        // The page structure is MarkView's: a version restored from before it, or a revision that dropped the link, gets it back (BUG-060).
        if manifest.mode == .code { try PrototypeShellStructure.ensure(site: siteFolder) }
        // So is Tailwind, for a site whose stylesheet imports it: the utility classes of the source need it to have any rule (BUG-063).
        if manifest.mode == .code { try PrototypeTailwind.ensure(site: siteFolder) }
        // A review edit leaves the sources as they were at the sync: the new version has the baseline of the one before it (REQ-009).
        if manifest.mode == .code { PrototypeBaseline.carryForward(folder: folder, from: baselineFrom ?? manifest.version - 1, to: manifest.version) }
        manifest.approved = false
        manifest.history.append(PrototypeFiles.Entry(version: manifest.version, instruction: instruction,
                                                     summary: summary, date: Date()))
        try PrototypeFiles.snapshot(folder: folder, version: manifest.version)
        try PrototypeFiles.saveManifest(manifest, in: folder)
        archive = nil
        if manifest.mode == .code { startSyncStatusCheck() }
        // An isolated page this version removed cannot stay on screen: the screens come back.
        if let page = shownPage, !FileManager.default.fileExists(atPath: siteFolder.appendingPathComponent(page).path) {
            shownPage = nil
        }
        reload()
    }

    func reload() {
        runtimeErrors = []
        unresolvedProblems = []
        reloadToken += 1
    }

    /// A screen landed: show it, keeping the errors of the page for the fix round at the end.
    func reloadPreview() { reloadToken += 1 }
}
