import Foundation
import os

extension PrototypeAI {
    /// One reviewer request and how it may be carried out.
    struct Revision: Sendable {
        var folder: URL
        var instruction: String
        var pick: Pick?
        var attachments: [(url: URL, note: String)] = []
        var runtimeErrors: [String] = []
        var mode: PrototypeFiles.Mode = .requirements
        var sources: [String] = []
        var sweep = true
        var concurrency = 4
        var target: Target?
        var sweepFiles: [String] = []
        var sweepEffort = "low"
    }

    /// Why an answer to a revision was sent back; the next run is told.
    private struct Rejection {
        var reason: String
        var emptyAnswer = false
        var error: PrototypeFiles.Failure
    }

    private enum Attempt {
        case finished(Outcome)
        case rejected(Rejection)
    }

    /// The answer of the first run of a revision, or what stands for it when the files are already known.
    private struct Proposal {
        var object: [String: Any]
        var change = PrototypeFiles.Change()
        var summary = ""
    }

    /// What the runs of a sweep did: the changes of the files that changed, in the order asked, and the files that failed.
    private struct Sweep {
        var changes: [PrototypeFiles.Change] = []
        var failed: [(path: String, problem: String)] = []

        func report(of targets: Int) -> String {
            let revised = changes.count
            let unchanged = targets - revised - failed.count
            return "Revised \(revised) of \(targets) files"
                + (unchanged > 0 ? "; \(unchanged) needed no change" : "")
                + (failed.isEmpty ? "." : "; could not revise " + failed.map(\.path).joined(separator: ", ")
                    + " (they are unchanged; ask again to retry them).")
        }
    }

    /// What every run of one sweep is told.
    private struct SweepBrief: Sendable {
        var siteRelative: String
        var instruction: String
        var effort: String
    }

    /// The most files one sweep revises; the rest of a longer list is dropped (a prototype has far fewer).
    static let maxSweepFiles = 100

    /// The changes of a sweep, written by the runs that finish side by side.
    private final class SweepChanges: Sendable {
        private let changes = OSAllocatedUnfairLock(initialState: [String: PrototypeFiles.Change]())
        func set(_ path: String, _ change: PrototypeFiles.Change) { changes.withLock { $0[path] = change } }
        func change(for path: String) -> PrototypeFiles.Change? { changes.withLock { $0[path] } }
    }

    /// Applies one reviewer request. A change that cannot apply is sent back to the assistant once with the reason.
    /// In `.code` mode `sources` name the implementation the prototype reconstructs, so the assistant reads
    /// them instead of requirement documents.
    ///
    /// A request that needs many files (translating the whole prototype, for example) cannot be answered in one run:
    /// the first run then lists the files in `remaining` and changes nothing itself, and each file is revised by a
    /// read-only run of its own, `concurrency` at a time, as the build writes its screens. Every run's change is checked
    /// in memory first; one `apply` at the end writes them all, so a cancelled or failed sweep leaves the site as it
    /// was. A file whose run failed twice is reported in the summary and stays as it is; if no file could be revised
    /// the request fails. `sweep` false never fans out (a request aimed at one screen or component, the source comparison).
    ///
    /// `sweepFiles` are the files the caller already knows the request needs (the fix round names them from the problems the
    /// preview reported): no first run decides that again, each file gets a run of its own at once. `runtimeErrors` travel with
    /// each of those runs, which fix what concerns their file and leave the rest to the others (BUG-062).
    ///
    /// An answer with no change that explains itself in `summary` is the assistant's reply, not an error: nothing is
    /// written (`written` is empty) and the summary says so.
    static func revise(_ revision: Revision, in context: RunContext) async throws -> Outcome {
        var rejection: Rejection?
        for attempt in 0..<2 {
            switch try await attemptRevision(revision, after: rejection, in: context) {
            case .finished(let outcome):
                return outcome
            case .rejected(let rejected):
                if attempt == 1 { throw rejected.error }
                rejection = rejected
            }
        }
        throw PrototypeFiles.Failure.edits([rejection?.reason ?? "The change could not be applied."])
    }

    private static func attemptRevision(_ revision: Revision, after rejection: Rejection?, in context: RunContext) async throws -> Attempt {
        let site = PrototypeFiles.site(of: revision.folder)
        let relative = relativePath(site, root: context.root)
        let current = PrototypeFiles.read(site: site)
        let proposal = try await propose(revision, siteRelative: relative, files: current, after: rejection, in: context)
        let existing = Dictionary(uniqueKeysWithValues: current.map { ($0.path, $0.content) })
        let targets = sweepTargets(of: proposal, revision: revision, siteRelative: relative, existing: existing)
        let change = proposal.change, summary = proposal.summary
        guard !change.isEmpty || !targets.isEmpty else { return unchanged(explanation: summary) }
        // Checked in memory: a change that cannot apply is sent back before any run of the sweep is paid for.
        if let refused = try refusal(of: change, to: existing) { return .rejected(refused) }

        var merged = change
        var report = ""
        if !targets.isEmpty {
            let brief = SweepBrief(siteRelative: relative, instruction: sweepInstruction(revision), effort: revision.sweepEffort)
            let swept = try await sweep(targets, of: existing, brief: brief, concurrency: revision.concurrency, in: context)
            for one in swept.changes {
                merged.files += one.files
                merged.edits += one.edits
            }
            if swept.changes.isEmpty && change.isEmpty && !swept.failed.isEmpty {
                throw PrototypeFiles.Failure.edits(swept.failed.prefix(5).map { "\($0.path): \($0.problem)" })
            }
            report = swept.report(of: targets.count)
            if merged.isEmpty {
                return .finished(Outcome(summary: [summary, report, "No files were changed."].filter { !$0.isEmpty }.joined(separator: "\n\n"),
                                         screens: [], assumptions: [], written: []))
            }
        }
        return try save(merged, proposal: proposal, report: report, to: site, in: context)
    }

    /// Why `change` cannot apply to `existing`, or nil when it can.
    private static func refusal(of change: PrototypeFiles.Change, to existing: [String: String]) throws -> Rejection? {
        guard !change.isEmpty else { return nil }
        do {
            _ = try PrototypeFiles.applying(change, to: existing)
            return nil
        } catch let error as PrototypeFiles.Failure {
            return Rejection(reason: error.localizedDescription, error: error)
        }
    }

    /// Nothing to write. An explanation is an answer; silence is not.
    private static func unchanged(explanation summary: String) -> Attempt {
        if !summary.isEmpty {
            return .finished(Outcome(summary: summary + "\n\nNo files were changed.", screens: [], assumptions: [], written: []))
        }
        let reason = "it had no summary, no change and no files in `remaining`. Make the change the request asks for; " +
            "if nothing needs to change, say why in `summary`."
        return .rejected(Rejection(reason: reason, emptyAnswer: true,
                                   error: .edits(["The assistant answered with nothing: no change and no explanation."])))
    }

    private static func propose(_ revision: Revision, siteRelative: String, files: [PrototypeFiles.File], after rejection: Rejection?,
                                in context: RunContext) async throws -> Proposal {
        // The caller knows which files the request needs: no run decides that again (BUG-062).
        if revision.sweep && !revision.sweepFiles.isEmpty { return Proposal(object: ["remaining": revision.sweepFiles]) }
        let attachments = revision.attachments.map { Attachment(path: relativePath($0.url, root: context.root), note: $0.note) }
        let prompt = PrototypePrompts.revisePrompt(
            .init(instruction: revision.instruction, pick: revision.pick, attachments: attachments,
                  runtimeErrors: revision.runtimeErrors, target: revision.target),
            of: .init(siteRelative: siteRelative, files: files, mode: revision.mode, sources: revision.sources),
            after: rejection.map { .init(failure: $0.reason, isEmpty: $0.emptyAnswer) },
            fanOut: revision.sweep)
        let ask = Ask(system: PrototypePrompts.reviseSystem(language: context.language), prompt: prompt,
                      schema: PrototypeSchemas.reviseSchema, operation: .prototypeRevise, images: revision.attachments.map(\.url))
        let result = try await call(ask, in: context)
        let object = result.structured as? [String: Any] ?? [:]
        return Proposal(object: object, change: PrototypeFiles.change(from: result.structured),
                        summary: (object["summary"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The files that get a run of their own: those listed in `remaining` that the first run did not touch.
    private static func sweepTargets(of proposal: Proposal, revision: Revision, siteRelative: String,
                                     existing: [String: String]) -> [String] {
        guard revision.sweep else { return [] }
        var touched = Set<String>()
        for path in proposal.change.files.map(\.path) + proposal.change.edits.map(\.path) + proposal.change.deletes {
            if let normal = try? PrototypeFiles.validate(path: path) { touched.insert(normal) }
        }
        let targets = PrototypePrompts.sweepTargets(proposal.object["remaining"], siteRelative: siteRelative,
                                                    existing: Set(existing.keys), touched: touched)
        return Array(targets.prefix(maxSweepFiles))
    }

    /// What the preview reported goes to every run: each fixes what concerns its file and leaves the rest to the others.
    private static func sweepInstruction(_ revision: Revision) -> String {
        if revision.runtimeErrors.isEmpty { return revision.instruction }
        return revision.instruction + "\n\nWhat the preview reported (fix what concerns this file; the other runs handle the other files):\n"
            + revision.runtimeErrors.map { "- \($0)" }.joined(separator: "\n")
    }

    private static func sweep(_ targets: [String], of existing: [String: String], brief: SweepBrief, concurrency: Int,
                              in context: RunContext) async throws -> Sweep {
        let stage = context.stage
        stage(.step("Revising \(targets.count) file\(targets.count == 1 ? "" : "s"), \(max(1, concurrency)) at a time"))
        let changes = SweepChanges()
        var swept = Sweep()
        var finished = 0
        try await sideBySide(targets, concurrency: concurrency, work: { path in
            let one = try await reviseFile(PrototypeFiles.File(path: path, content: existing[path] ?? ""), brief: brief,
                                           in: context.scoped(path))
            changes.set(path, one)
        }, done: { path, problem in
            finished += 1
            if let problem {
                swept.failed.append((path, problem))
                stage(.log("Could not revise \(path): \(problem)"))
            } else {
                stage(.log(changes.change(for: path)?.isEmpty == false ? "Revised \(path)" : "No change needed in \(path)"))
            }
            stage(.status("Revised \(finished) of \(targets.count) files"))
        })
        swept.changes = targets.compactMap { changes.change(for: $0) }.filter { !$0.isEmpty }
        return swept
    }

    /// The one `apply` of a revision; a change that cannot be written is sent back.
    private static func save(_ change: PrototypeFiles.Change, proposal: Proposal, report: String, to site: URL,
                             in context: RunContext) throws -> Attempt {
        do {
            context.stage(.step("Saving the change"))
            let written = try PrototypeFiles.apply(change, to: site)
            let fallback = "Updated \(written.joined(separator: ", "))"
            let summary = proposal.summary
            let text = [summary.isEmpty && report.isEmpty ? fallback : summary, report].filter { !$0.isEmpty }.joined(separator: "\n\n")
            return .finished(Outcome(summary: text, screens: proposal.object["screens"] as? [String] ?? [], assumptions: [], written: written))
        } catch let error as PrototypeFiles.Failure {
            return .rejected(Rejection(reason: error.localizedDescription, error: error))
        }
    }

    /// One file of a sweep: a run that owns `file`, answers for it alone and is tried twice. An answer that
    /// changes nothing is a result (the request does not affect the file); a change that cannot apply to the file is
    /// sent back once with the reason, then the file fails.
    private static func reviseFile(_ file: PrototypeFiles.File, brief: SweepBrief, in context: RunContext) async throws -> PrototypeFiles.Change {
        var failure: String?
        for attempt in 0..<2 {
            let prompt = PrototypePrompts.sweepPrompt(instruction: brief.instruction, siteRelative: brief.siteRelative, file: file,
                                                      priorFailure: failure)
            let ask = Ask(system: PrototypePrompts.reviseSystem(language: context.language), prompt: prompt,
                          schema: PrototypeSchemas.reviseSchema, operation: .prototypeRevise, detail: file.path, effort: brief.effort)
            let result = try await call(ask, in: context)
            var change = PrototypeFiles.change(from: result.structured)
            // The run owns one file: whatever it says about another one, or a delete, is not applied.
            change.files = change.files.filter { (try? PrototypeFiles.validate(path: $0.path)) == file.path }
            change.edits = change.edits.filter { (try? PrototypeFiles.validate(path: $0.path)) == file.path }
            change.deletes = []
            if change.isEmpty { return change }
            do {
                _ = try PrototypeFiles.applying(change, to: [file.path: file.content])
                return change
            } catch let error as PrototypeFiles.Failure {
                failure = error.localizedDescription
                if attempt == 1 { throw error }
            }
        }
        throw PrototypeFiles.Failure.edits([failure ?? "The change could not be applied."])
    }

    /// SPEC.md for the export: screens, states, transitions, data, rules and traceability to the sources.
    static func specification(folder: URL, manifest: PrototypeFiles.Manifest, in context: RunContext) async throws -> String {
        let site = PrototypeFiles.site(of: folder)
        let relative = relativePath(site, root: context.root)
        let system = manifest.mode == .code ? PrototypePrompts.codeSpecSystem : PrototypePrompts.specSystem
        let prompt = PrototypePrompts.specPrompt(manifest: manifest, siteRelative: relative, language: context.language)
        let result = try await call(Ask(system: system, prompt: prompt, schema: nil, operation: .prototypeSpec), in: context)
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw CLICompletion.Failure.invalidOutput(AIAssistantPreferences.backend(project: context.root), "the specification is empty")
        }
        return text
    }
}
