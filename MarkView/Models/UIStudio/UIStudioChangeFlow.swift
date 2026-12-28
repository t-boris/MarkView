import AppKit
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The request box of UI Studio (DEC-010; EDIT-01..EDIT-08, REQ-013): one request answered, checked and recorded; the check of a rebuilt
/// application; and the undo of what a request did. Owns the undo conflicts waiting for the person and the trial of a requested scenario.
@MainActor
final class StudioChangeFlow: ObservableObject {
    /// Unowned: the session owns this part. A task of this part starts through `session.startPartTask`, which holds the session until it ends.
    unowned let session: StudioSession

    var tryingScenario = false

    /// Undo conflicts by operation: the merged text with conflict markers per file.
    @Published private(set) var undoConflicts: [String: [(path: String, merged: String)]] = [:]

    /// The element as a turn records it: its tag and, when known, its source file.
    private static func turnElement(_ selection: StudioSelectionContext) -> String {
        selection.tag + (selection.sourcePath.map { " · \($0)" } ?? "")
    }

    /// One request of the request box (DEC-010; EDIT-01…EDIT-08, AC-11…AC-15, REQ-013). The assistant chooses its kind: an
    /// answer changes nothing; a context change is checked (and corrected once) and becomes a new saved scenario derived
    /// from the current one; a code change names the scope and proposes exact edits, which MarkView checks against the
    /// working tree as it was when the request started, writes after restoring and capturing the scenario, and verifies in
    /// the rebuilt application. A selection is optional: without one, the request is about the current page. The images
    /// attached to the request (REQ-005) are saved under `.dde/studio/attachments/`, recorded on the turn, given to the
    /// assistant with the request, and named in its prompt; a request of images alone is allowed. Answering a clarification
    /// sends the images of the turn again.
    func change(_ text: String, attachments: [ImageAttachment] = [], clarification: String? = nil,
                replacing pending: StudioOperation? = nil, destination: StudioScreen? = nil) {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = typed.isEmpty && !attachments.isEmpty ? StudioPrompts.imageOnlyRequest : typed
        let destination = destination ?? pending?.destinationScreen
        guard !request.isEmpty, session.appURL != nil else { return }
        let selection = session.selection
        let pageRoute = session.route
        let element = selection.map(Self.turnElement) ?? StudioPrompts.pageElement(pageRoute)
        // An answer to the assistant's question is what the person just said; the question itself stays in the thread.
        let turn = StudioSession.PendingTurn(kind: .edit, request: clarification ?? request, element: element, attachments: pending?.attachedImages ?? [])
        let ask = StudioChangeAsk(request: request, clarification: clarification, destination: destination, element: element,
                                  route: pageRoute, newImages: attachments.map(\.data))
        session.runWork("Working on the request", pending: turn) { _ in
            await self.answer(ask, replacing: pending, selection: selection)
        }
    }

    /// Answers the assistant's question and runs the change with it. The images of the request are sent again, with any the
    /// person added to the answer.
    func answerClarification(_ operation: StudioOperation, choice: String, attachments: [ImageAttachment] = []) {
        // The question being answered belongs to the conversation.
        session.historyStore.rejoinConversation(operation.id)
        let answer = choice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !attachments.isEmpty ? StudioPrompts.imageOnlyAnswer : choice
        change(operation.request, attachments: attachments, clarification: answer, replacing: operation)
    }

    /// Saves the PNG images of a request under `.dde/studio/attachments/` (ignored by Git) and returns their project-relative
    /// paths, in order. When one cannot be written, the ones written before it are removed again.
    static func saveAttachments(_ pngs: [Data], root: URL) async throws -> [String] {
        try await Task.detached {
            StudioStore.prepareLocalFolder(root)
            var written: [URL] = []
            do {
                for png in pngs { written.append(try ImageAttachments.save(png, into: StudioStore.attachmentsFolder(root))) }
            } catch {
                for url in written { try? FileManager.default.removeItem(at: url) }
                throw error
            }
            return written.map { StudioStore.attachmentsPath + "/" + $0.lastPathComponent }
        }.value
    }

    /// A picture of the page as it is, for a request made without a selection (DEC-010). It is overwritten by the next one.
    func pagePicture() async -> String? {
        do {
            _ = try await session.call("return window.__markviewStudio.prepareCapture();")
        } catch {
            // The picture is still taken, with whatever the preparation would have hidden.
            AppLog.browser.notice("The page was not prepared for its picture: \(error.localizedDescription)")
        }
        let image = await session.snapshot(nil)
        await session.captureStore.finishCapture()
        guard let image else { return nil }
        let root = session.root, file = StudioStore.selectionFolder(root).appendingPathComponent("page.png")
        let written = await Task.detached { () -> Bool in
            StudioStore.prepareLocalFolder(root)
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            } catch {
                AppLog.browser.error("The folder of the page picture could not be made: \(error.localizedDescription)")
                return false
            }
            return StudioImageDiff.writePNG(image, to: file)
        }.value
        return written ? file.path : nil
    }

    /// Waits for the rebuilt application, restores the scenario and records the checks (EDIT-08, AC-15).
    func verify(_ operation: inout StudioOperation, previous: StudioSelectionContext?, label: String) async {
        session.busyDetail = "Waiting for the application to rebuild"
        let mark = session.server?.output.count ?? 0
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        session.busyDetail = "Restoring the scenario"
        let problem = await session.restore()
        let logErrors = serverErrors(since: mark)
        let errorCheck = runtimeErrorCheck()
        var checks = [StudioCheck(name: "Application rebuilt and reloaded", passed: session.buildError == nil && logErrors == nil,
                                  detail: session.buildError ?? logErrors ?? "")]
        checks.append(StudioCheck(name: "Scenario restored", passed: problem == nil, detail: problem ?? session.scenario.name))
        checks.append(errorCheck)
        operation.checks = checks
        operation.finalRevision = await StudioRevisionProbe.compute(root: session.root, editorBuffers: session.editorBuffers()).0
        if session.buildError == nil && logErrors == nil {
            session.stalePreview = nil
            if let after = await session.captureStore.capture(label: label, operationId: operation.id) { operation.afterCapture = after.id }
            if let previous { await session.elementPicker.revalidateSelection(previous, afterEdit: true) }
        } else {
            session.buildError = session.buildError ?? logErrors
            if session.stalePreview == nil, let before = operation.beforeCapture { session.stalePreview = session.captures.first { $0.id == before } }
            session.updateReadiness()
        }
        await session.revalidatePackages()
    }

    /// The runtime errors of the page as it is now.
    func runtimeErrorCheck() -> StudioCheck {
        let errors = session.events.filter { $0.kind == .runtimeError && $0.generation == session.simulator.generation }
        return StudioCheck(name: "No runtime errors", passed: errors.isEmpty,
                           detail: errors.prefix(3).map { String($0.detail.prefix(300)) }.joined(separator: "\n"))
    }

    private func serverErrors(since mark: Int) -> String? {
        guard let output = session.server?.output, output.count > mark else { return nil }
        return Self.buildFailure(in: String(output.suffix(output.count - mark))).map { session.redactor.redact(text: $0) }
    }

    /// The first line of a dev server's log that reports a failed build, or nil. Only compile and bundle
    /// failures count: an application that built also logs errors (a handled `console.error`, a failed
    /// request, a runtime exception), and those are not a reason to call the preview stale.
    nonisolated static func buildFailure(in log: String) -> String? {
        let markers = [
            #"failed to compile"#, #"module not found"#, #"cannot find module"#, #"failed to resolve import"#,
            #"module build failed"#, #"(?-i:^\s*ERROR in )"#, #"✘ \[ERROR\]"#, #"\berror TS\d+"#,
            #"\[vite\] internal server error"#, #"\[plugin:[^\]]+\]"#, #"parsing \S+ source code failed"#,
            #"SyntaxError: \S+\.(?:[cm]?[jt]sx?|vue|svelte|astro)\b"#, #"^\s*syntax error\s*$"#,
        ]
        let pattern = "(?im)^.*(?:" + markers.joined(separator: "|") + ").*$"
        guard let range = log.range(of: pattern, options: .regularExpression) else { return nil }
        return String(log[range]).trimmingCharacters(in: .whitespaces)
    }

    /// Selective undo (EDIT-07, AC-14): the operation's reverse change is merged into the files as they are now; later
    /// independent edits stay. Overlapping edits are a conflict, shown for resolution, and nothing is written.
    func undo(_ id: String) {
        if let operation = session.history.first(where: { $0.id == id }), operation.kind == .context { return undoContext(operation) }
        guard let operation = session.history.first(where: { $0.id == id }), operation.kind == .edit, !operation.files.isEmpty,
              [.applied, .kept, .conflict].contains(operation.status) else { return }
        session.runWork("Undoing the change") { session in
            var plans: [StudioChanges.UndoPlan] = []
            for change in operation.files { plans.append(await StudioChanges.undoPlan(change, root: session.root)) }
            let (writes, conflicts) = self.sortUndo(plans)
            var next = operation
            guard conflicts.isEmpty else {
                self.undoConflicts[id] = conflicts
                next.status = .conflict
                next.conflict = "Undo overlaps later changes in " + conflicts.map(\.path).joined(separator: ", ")
                    + ". Nothing was written; resolve the conflict or keep the change."
                return session.historyStore.replace(next)
            }
            do {
                let root = session.root
                try await Task.detached { try StudioChanges.write(writes, root: root) }.value
            } catch {
                session.notice = error.localizedDescription
                return
            }
            self.undoConflicts[id] = nil
            next.status = .undone
            next.conflict = nil
            await self.verify(&next, previous: session.selection, label: "After undo: " + String(operation.request.prefix(50)))
            // The undo is a commit of its own: the files of the change as they are now (DEC-018).
            await session.handoff.add(&next, undone: true)
            session.historyStore.replace(next)
        }
    }

    /// The files an undo can write as they are planned, and those only the person can settle.
    private func sortUndo(_ plans: [StudioChanges.UndoPlan]) -> (writes: [StudioFileChange], conflicts: [(path: String, merged: String)]) {
        let unsaved = Set(session.editorBuffers().keys)
        var conflicts: [(path: String, merged: String)] = []
        var writes: [StudioFileChange] = []
        for plan in plans {
            switch plan {
            case .clean(let path, _) where unsaved.contains(path):
                conflicts.append((path, "The file has unsaved changes in the editor. Save or revert them, then undo again."))
            case .clean(let path, let text):
                let current = try? String(contentsOf: session.root.appendingPathComponent(path), encoding: .utf8)
                writes.append(StudioFileChange(path: path, before: current, after: text))
            case .conflict(let path, let merged, _):
                conflicts.append((path, merged))
            case .unchanged:
                break
            }
        }
        return (writes, conflicts)
    }

    /// Writes an undo conflict into its files with conflict markers, so it can be resolved in the editor (AR-13).
    func resolveUndoConflictInEditor(_ id: String) {
        guard let conflicts = undoConflicts[id] else { return }
        var failed: [(path: String, merged: String)] = []
        var firstError: String?
        for conflict in conflicts where conflict.merged.contains("<<<<<<<") {
            guard let url = StudioChanges.validatedURL(conflict.path, root: session.root) else {
                failed.append(conflict)
                if firstError == nil { firstError = "Invalid conflict path: \(conflict.path)" }
                continue
            }
            do {
                try AtomicFile.write(conflict.merged, to: url)
                session.openFile(url)
            } catch {
                failed.append(conflict)
                if firstError == nil { firstError = error.localizedDescription }
            }
        }
        if failed.isEmpty {
            undoConflicts[id] = nil
            session.notice = "The conflict markers are in the files; resolve them in the editor."
        } else {
            undoConflicts[id] = failed
            session.notice = "Could not write conflict markers to \(failed.map(\.path).joined(separator: ", ")): \(firstError ?? "write failed")."
        }
    }

    init(session: StudioSession) {
        self.session = session
    }
}
