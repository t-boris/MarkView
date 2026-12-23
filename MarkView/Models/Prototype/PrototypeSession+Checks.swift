import Foundation

/// Checking the preview after a change: its errors, its blank screens and the screens that show less than their source.
extension PrototypeSession {
    /// Lets the reloaded page run, opens every screen in the preview, and when the page reported JavaScript errors or a
    /// screen is blank, stuck or a placeholder, has the assistant fix them once. What is still wrong afterwards is named in the
    /// chat and in `unresolvedProblems`, whatever the way the round ended (BUG-062).
    ///
    /// The problems name the files they come from. Up to `PrototypeAudit.directFixLimit` files go to one run; more are not asked of
    /// one answer (the assistant would decline, and nothing would be fixed): each file gets a run of its own, side by side, and each
    /// run sees the whole list.
    func settleAndFix(language: String, audit shouldAudit: Bool = true) async {
        for _ in 0..<Self.autoFixRounds {
            try? await Task.sleep(nanoseconds: Self.settleDelay)
            guard !Task.isCancelled else { return }
            let findings = await previewFindings(audit: shouldAudit)
            guard !Task.isCancelled else { return }
            guard !findings.problems.isEmpty else { unresolvedProblems = []; return }
            guard await fixRound(findings, language: language, audit: shouldAudit) else { return }
        }
    }

    /// What the preview shows to be wrong: the problems of one round, and whether they are only the page's JavaScript errors.
    private struct PreviewFindings {
        var problems: [String]
        var onlyScriptErrors: Bool
    }

    private func previewFindings(audit shouldAudit: Bool) async -> PreviewFindings {
        let found = shouldAudit ? await auditedProblems() : []
        guard !Task.isCancelled else { return PreviewFindings(problems: [], onlyScriptErrors: false) }
        let lint = shouldAudit ? await loaderProblems(besides: found) : []
        let problems = Array((runtimeErrors + found + lint).prefix(Self.fixLimit))
        return PreviewFindings(problems: problems, onlyScriptErrors: found.isEmpty && problems.count == runtimeErrors.count)
    }

    /// One run of the assistant on the findings, then a second look. False when the fixing ends here: nothing was written,
    /// the run failed, or it was cancelled.
    private func fixRound(_ findings: PreviewFindings, language: String, audit shouldAudit: Bool) async -> Bool {
        let errors = findings.problems
        stage = "Fixing errors found in the preview"; log("Fixing errors found in the preview")
        messages.append(Message(role: .assistant, text: "The preview reported \(errors.count) problem\(errors.count == 1 ? "" : "s"); fixing:\n" + errors.map { "• \($0)" }.joined(separator: "\n")))
        do {
            let outcome = try await reviseForProblems(findings, language: language)
            guard !outcome.written.isEmpty else {
                messages.append(Message(role: .assistant, text: outcome.summary))
                unresolvedProblems = errors
                return false
            }
            try accept(instruction: "Fix preview errors", summary: outcome.summary)
            messages.append(Message(role: .assistant, text: outcome.summary))
            try? await Task.sleep(nanoseconds: Self.settleDelay)
            guard !Task.isCancelled else { return false }
            await checkAfterFix(audit: shouldAudit)
            return true
        } catch {
            messages.append(Message(role: .error, text: error.localizedDescription))
            unresolvedProblems = errors
            return false
        }
    }

    private func reviseForProblems(_ findings: PreviewFindings, language: String) async throws -> PrototypeAI.Outcome {
        let instruction = findings.onlyScriptErrors
            ? "Fix the JavaScript errors reported by the preview. Change nothing else."
            : "Fix the errors and the blank or unfinished screens reported by the preview. Change nothing else."
        let named = await fixFiles(for: findings.problems)
        let split = named.count > PrototypeAudit.directFixLimit
        if split { log("The problems are in \(named.count) files: one run for each") }
        let revision = PrototypeAI.Revision(folder: folder, instruction: instruction, runtimeErrors: findings.problems,
                                            mode: manifest.mode, sources: manifest.sources, sweep: true,
                                            sweepFiles: split ? named : [], sweepEffort: "medium")
        let context = PrototypeAI.RunContext(root: root, language: language, record: record, stage: stageReporter())
        return try await PrototypeAI.revise(revision, in: context)
    }

    private func checkAfterFix(audit shouldAudit: Bool) async {
        let left = shouldAudit ? await auditedProblems() : []
        let leftLint = shouldAudit ? await loaderProblems(besides: left) : []
        unresolvedProblems = Array((runtimeErrors + left + leftLint).prefix(Self.fixLimit))
        guard !unresolvedProblems.isEmpty else { return }
        messages.append(Message(role: .assistant, text: "Still not right after the fix:\n" + unresolvedProblems.map { "• \($0)" }.joined(separator: "\n")
            + "\nUse Fix again in the header, or ask me to rebuild these screens."))
    }

    /// Runs the fix round again on the reviewer's request, for the problems the header lists.
    func fixProblems() {
        guard !isBusy, hasSite else { return }
        beginRun("Fixing errors found in the preview")
        task = Task { [self] in
            defer { endRun() }
            await settleAndFix(language: promptLanguage)
        }
    }

    /// The editable files of the prototype that `problems` point to, read off the main actor.
    private func fixFiles(for problems: [String]) async -> [String] {
        let site = siteFolder
        return await Task.detached {
            PrototypeAudit.fixFiles(problems: problems, existing: Set(PrototypeFiles.read(site: site).map(\.path)))
        }.value
    }

    /// Screens whose script clears the element its loader sits in (`PrototypeAudit.loadProblem`), found by reading the files, not by the
    /// preview; the screens `reported` already names are left out. Covers a prototype built before the check existed.
    private func loaderProblems(besides reported: [String]) async -> [String] {
        let site = siteFolder
        let ids = await Task.detached { () -> [(id: String, problem: String)] in
            PrototypeFiles.read(site: site).compactMap { file in
                guard file.path.hasPrefix("screens/"), file.path.hasSuffix(".js") else { return nil }
                let id = String(file.path.dropFirst("screens/".count).dropLast(".js".count))
                return PrototypeAudit.loadProblem(id: id, content: file.content).map { (id, $0) }
            }
        }.value
        return ids.filter { entry in !reported.contains { $0.contains("screens/\(entry.id).js") } }.map(\.problem)
    }

    /// What follows every build and sync of a prototype from code: the preview fix round, the comparison with the source, and, when that
    /// repaired a screen, the preview fix round again, because a repair can break a screen. `only` limits the comparison to the screens a
    /// sync wrote again.
    func settleFixAndCompare(language: String, only: Set<String>? = nil) async {
        await settleAndFix(language: language)
        guard await fixThinScreens(language: language, only: only) else { return }
        await settleAndFix(language: language)
    }

    /// BUG-059: a screen written from a large widget can show a small part of it. Compares the labels of each screen's source files with the
    /// screen's script (`PrototypeFidelity`, no assistant run) and gives the thinnest screens one repair pass each, with the list of what is
    /// absent. A screen is repaired at most once per run, whatever the second comparison says: the rest is named, and the reviewer can ask for
    /// a rebuild. True when a repair changed the prototype.
    private func fixThinScreens(language: String, only: Set<String>?) async -> Bool {
        guard manifest.mode == .code, !Task.isCancelled else { return false }
        stage = "Comparing the screens with their source"; log("Comparing the screens with their source")
        let reports = await sourceReports(only: only)
        let thin = thinScreens(in: reports)
        log("Compared \(reports.count) screen\(reports.count == 1 ? "" : "s") with their source; \(thin.count) show much less than the source defines")
        guard !thin.isEmpty else { return false }
        let repaired = Array(thin.prefix(PrototypeFidelity.maxRepairs))
        announceRepairs(of: thin, repairing: repaired.count)
        var changed = false
        for report in repaired {
            guard !Task.isCancelled else { return changed }
            stage = "Adding what \"\(report.name)\" is missing"; log("Adding what \"\(report.name)\" is missing")
            do {
                if try await repair(report, language: language) { changed = true }
            } catch is CancellationError {
                return changed
            } catch {
                messages.append(Message(role: .error, text: error.localizedDescription))
                return changed
            }
        }
        return changed
    }

    /// The screens that show much less than their source, thinnest first, without the ones the build could not write.
    private func thinScreens(in reports: [PrototypeFidelity.Report]) -> [PrototypeFidelity.Report] {
        reports.filter { $0.isThin && !failedScreens.contains($0.id) && !failedScreens.contains($0.name) }
            .sorted { $0.coverage < $1.coverage }
    }

    private func announceRepairs(of thin: [PrototypeFidelity.Report], repairing count: Int) {
        var text = "Source check: \(thin.count) screen\(thin.count == 1 ? " shows" : "s show") much less than the source files define:\n" +
            thin.map { "• " + PrototypeFidelity.summary($0) }.joined(separator: "\n")
        text += thin.count > count
            ? "\nThe \(count) thinnest are repaired now; ask me to rebuild the others."
            : "\nAdding what is missing."
        messages.append(Message(role: .assistant, text: text))
    }

    /// One repair pass for one screen, compared again afterwards. True when the prototype changed.
    private func repair(_ report: PrototypeFidelity.Report, language: String) async throws -> Bool {
        let revision = PrototypeAI.Revision(folder: folder, instruction: PrototypeFidelity.repairInstruction(report), pick: nil,
                                            mode: manifest.mode, sources: manifest.sources, sweep: false,
                                            target: .screen(id: report.id, name: report.name))
        let context = PrototypeAI.RunContext(root: root, language: language, record: record, stage: stageReporter())
        let outcome = try await PrototypeAI.revise(revision, in: context)
        guard !outcome.written.isEmpty else {
            messages.append(Message(role: .assistant, text: "\"\(report.name)\": " + outcome.summary))
            return false
        }
        try accept(instruction: "Source check: \(report.name)", summary: outcome.summary)
        messages.append(Message(role: .assistant, text: outcome.summary))
        if let after = await sourceReports(only: [report.id]).first {
            messages.append(Message(role: .assistant, text: after.isThin
                ? "Still thin: " + PrototypeFidelity.summary(after) + ". Ask me to rebuild this screen."
                : "Now " + PrototypeFidelity.summary(after) + "."))
        }
        return true
    }

    /// The comparison of every screen (or of `only`) of the live version with its source files. The files are read off the main actor, and
    /// a source file is read only when it is a regular file under the project root and not larger than `maxSourceFile`.
    private func sourceReports(only: Set<String>?) async -> [PrototypeFidelity.Report] {
        let root = self.root, folder = self.folder, site = siteFolder, version = manifest.version, sizeLimit = Self.maxSourceFile
        return await Task.detached { () -> [PrototypeFidelity.Report] in
            guard let record = PrototypeBaseline.load(folder: folder, version: version) else { return [] }
            let screens = record.units.filter { $0.kind == .screen && !$0.sources.isEmpty }
            func read(_ path: String) -> String? {
                guard PrototypeFiles.isSourceFile(root: root, path: path) else { return nil }
                let url = root.appendingPathComponent(path)
                let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
                guard let size = attributes?[.size] as? Int, size <= sizeLimit else { return nil }
                return try? String(contentsOf: url, encoding: .utf8)
            }
            return screens.filter { only?.contains($0.id) ?? true }.compactMap { unit in
                let others = Set(screens.filter { $0.id != unit.id }.flatMap(\.sources))
                let script = (try? String(contentsOf: site.appendingPathComponent(PrototypeBaseline.screenFile(unit.id)), encoding: .utf8)) ?? ""
                return PrototypeFidelity.report(of: .init(id: unit.id, name: unit.name, evidence: unit.sources, script: script),
                                                otherEvidence: others, read: read)
            }
        }.value
    }
    private static let maxSourceFile = 300_000

    /// How long the reloaded page runs before it is looked at.
    private static let settleDelay: UInt64 = 2_500_000_000

    /// At most this many problems go to one fix round.
    private static let fixLimit = 12
    /// The preview must start the audit within this time, or there is no preview to ask.
    private static let auditAcknowledgeLimit: TimeInterval = 8
    private static let auditLimit: TimeInterval = 240

    /// Opens every screen in the preview and describes the ones that are blank, stuck or placeholders, except the
    /// screens the build already reported as failed. Empty when no preview took the request.
    private func auditedProblems() async -> [String] {
        stage = "Checking every screen in the preview"; log("Checking every screen in the preview")
        guard let report = await audit() else {
            log("The preview did not check the screens")
            return []
        }
        let found = report.findings.filter { !failedScreens.contains($0.name) }
        log("Checked \(report.checked) screen\(report.checked == 1 ? "" : "s"); \(found.count) with a problem")
        return found.map(PrototypeAudit.message(for:))
    }

    /// Asks the preview to run the audit and waits for its report; nil when nobody answered.
    private func audit() async -> PrototypeAudit.Report? {
        auditReport = nil
        auditAcknowledged = false
        auditActive = true
        auditToken += 1
        let started = Date()
        while auditActive, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 250_000_000)
            let waited = Date().timeIntervalSince(started)
            if (!auditAcknowledged && waited > Self.auditAcknowledgeLimit) || waited > Self.auditLimit { break }
        }
        auditActive = false
        return auditReport
    }

    /// The preview began the audit.
    func auditStarted() { auditAcknowledged = true }

    /// The preview's answer: the report, or nil when the page could not be audited.
    func finishAudit(_ report: PrototypeAudit.Report?) {
        auditReport = report
        auditActive = false
    }
}
