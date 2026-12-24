import Foundation

/// The prompts after the build: the reviewer's changes, their prototype-wide sweep and the specification of the export.
extension PrototypePrompts {
    static func reviseSystem(language: String) -> String {
        craft + """


        You revise an existing prototype on the reviewer's request. Change what was asked and keep everything else \
        as it is, including the look, the data and the behaviour of the screens that were not mentioned. Make the \
        smallest set of changes that fully does the job, and keep every flow working end to end afterwards.
        Answer with the JSON object only: `summary` (what you changed, in one or two sentences, written for the \
        reviewer), `screens` (the screen names after the change), and the change itself:
        - `edits`: path, `find` (text that occurs exactly once in that file; include enough surrounding lines to be \
        unique) and `replace`. Prefer edits for local changes.
        - `files`: path and the full new content, for new files or when most of a file changes.
        - `delete`: paths to remove.
        - `remaining`: for a request that needs changes in more than three files (translating, renaming or restyling \
        the whole prototype, for example), make no change yourself and list here the path of every file the request \
        needs, relative to the prototype folder. Each listed file is then revised by a run of its own, so you do not \
        need to read or rewrite them. Leave it empty for any other request.
        Leave an unused list empty.\(language)
        """
    }


    /// What the reviewer asks for, with what they pointed at and what the preview reported.
    struct ReviewerRequest {
        var instruction: String
        var pick: Pick? = nil
        var attachments: [Attachment] = []
        var runtimeErrors: [String] = []
        var target: Target? = nil
    }

    /// The prototype a request is about.
    struct RevisedPrototype {
        var siteRelative: String
        var files: [PrototypeFiles.File] = []
        var mode = PrototypeFiles.Mode.requirements
        /// Code mode: the implementation the prototype reconstructs; empty means the whole project.
        var sources: [String] = []
    }

    /// The answer of an earlier run that was sent back.
    struct PreviousAnswer {
        var failure: String
        var isEmpty = false
    }

    static func revisePrompt(_ request: ReviewerRequest, of prototype: RevisedPrototype, after previous: PreviousAnswer? = nil,
                             fanOut: Bool = true) -> String {
        var out = location(of: prototype)
        out += currentFiles(prototype.files)
        if let pick = request.pick { out += pickedElement(pick) }
        if !request.attachments.isEmpty {
            out += "\n\nImages the reviewer sent (open each one with your Read tool before you answer; they show what the request means):\n"
                + request.attachments.map { "- \($0.path): \($0.note)" }.joined(separator: "\n")
        }
        if !request.runtimeErrors.isEmpty {
            out += "\n\nJavaScript errors the preview reported (fix them as part of this change):\n"
                + request.runtimeErrors.map { "- \($0)" }.joined(separator: "\n")
        }
        if let previous { out += sentBack(previous) }
        if let target = request.target {
            out += "\n\n" + targetParagraph(target, siteRelative: prototype.siteRelative, mode: prototype.mode)
        }
        // A request that is not split across runs cannot be declined into `remaining`: nothing would ever revise those files (BUG-062).
        if !fanOut {
            out += "\n\nThis request is answered in this one run: make every change it needs in this answer, whatever the number of " +
                "files, and leave `remaining` empty."
        }
        out += "\n\nReviewer's request:\n\(request.instruction)"
        return out
    }

    /// Where the prototype is and what it follows.
    private static func location(of prototype: RevisedPrototype) -> String {
        guard prototype.mode == .code else {
            return "The prototype lives in `\(prototype.siteRelative)/` (relative to the project root). Its requirements come from the project's documents; read them when the request touches behaviour they define.\n\n"
        }
        var scope = "the project's own source code"
        if !prototype.sources.isEmpty {
            scope = "the project's source code in " + prototype.sources.map { "`\($0)`" }.joined(separator: ", ")
        }
        return "The prototype lives in `\(prototype.siteRelative)/` (relative to the project root). It is a reconstruction of the " +
            "existing interface implemented in \(scope); read those sources when the request touches a look or behaviour " +
            "they define, and keep the reconstruction faithful where the request does not ask for a change.\n\n"
    }

    /// The files whole while they are small enough for a prompt, else their names and sizes.
    private static func currentFiles(_ files: [PrototypeFiles.File]) -> String {
        let total = files.reduce(0) { $0 + $1.content.utf8.count }
        var out = ""
        if total <= 150_000 {
            out += "Current files:\n"
            for file in files { out += "\n=== \(file.path) ===\n\(file.content)\n" }
        } else {
            out += "Files (read the ones you need with your tools):\n"
            for file in files { out += "- \(file.path) (\(file.content.utf8.count) bytes)\n" }
        }
        return out
    }

    private static func pickedElement(_ pick: Pick) -> String {
        var out = """


        The reviewer pointed at this element in the preview (screen \(pick.screen.isEmpty ? "#/" : pick.screen)):
        selector: \(pick.selector)
        text: \(pick.text)
        html: \(pick.html)
        """
        if let component = pick.component, !component.isEmpty {
            out += "\nsource component: \(component) (the element or its nearest marked ancestor reproduces this file)"
        }
        return out
    }

    private static func sentBack(_ previous: PreviousAnswer) -> String {
        if previous.isEmpty { return "\n\nYour previous answer was empty: \(previous.failure)" }
        return "\n\nYour previous answer could not be applied:\n\(previous.failure)\nAnswer again with edits whose `find` text matches the current files exactly once, or give whole files."
    }

    /// The scope of a request the reviewer aimed at a screen or a source component: the target, the files that implement it, and the
    /// rule that the change stays inside it unless the request says otherwise (REQ-008).
    static func targetParagraph(_ target: Target, siteRelative: String, mode: PrototypeFiles.Mode) -> String {
        switch target {
        case .screen(let id, let name):
            return "The reviewer aimed this request at one screen: \"\(name)\", implemented in `\(siteRelative)/screens/\(id).js`. " +
                "Limit the change to that screen's script. Touch another file only when the request cannot be done without a shared " +
                "change (the shell, the styles or the sample data), and say which file and why in your summary; do not change other " +
                "screens unless the request says so."
        case .component(let path, let label, let page, let screens):
            var out = "The reviewer aimed this request at one source component: \"\(label)\" (`\(path)`). "
            if mode == .code {
                out += "Its source file `\(path)` is what the prototype reproduces; read it when the request touches its look or behaviour. "
            }
            out += "Every element that reproduces it carries `data-mv-component=\"\(path)\"`"
            if !screens.isEmpty {
                out += " in the screens \(screens.map { "\"\($0)\"" }.joined(separator: ", "))"
            }
            if let page { out += ", and its isolated view is `\(siteRelative)/\(page)`" }
            out += ". Change those elements, wherever they appear, and nothing else unless the request says otherwise; if a shared file " +
                "must change, say which one and why in your summary."
            return out
        }
    }

    /// The request of a run that revises one file of a prototype-wide change: the file is given whole, the other
    /// runs handle the other files. The run may read the rest of the prototype to keep the files consistent.
    static func sweepPrompt(instruction: String, siteRelative: String, file: PrototypeFiles.File, priorFailure: String?) -> String {
        var out = "The prototype lives in `\(siteRelative)/` (relative to the project root). The reviewer's request applies to the whole " +
            "prototype; this run revises one file of it, `\(file.path)`, and other runs revise the other files. Change this file only. " +
            "If the request does not affect it, leave `files`, `edits` and `delete` empty. Leave `remaining` empty.\n\n"
        out += "Change only what the request asks for. Keep identifiers, object keys, route names, element ids, class names and every " +
            "value that another file reads or compares with exactly as they are, so the files stay consistent with each other; read the " +
            "other files of the prototype with your tools when you need to check how something in this file is used. When many places " +
            "of the file change, answer with the whole new file in `files` (path `\(file.path)`); otherwise use `edits`.\n\n"
        out += "=== \(file.path) ===\n\(file.content)\n"
        if let priorFailure {
            out += "\n\nYour previous answer could not be applied:\n\(priorFailure)\nAnswer again with edits whose `find` text matches the file exactly once, or give the whole file."
        }
        out += "\n\nReviewer's request:\n\(instruction)"
        return out
    }

    /// The paths a revise answer left in `remaining` that name a file of the prototype, in the order given and
    /// without repeats. A path may carry the prototype folder as the prompt names it; a file the answer
    /// changed itself (`touched`) is not listed again, and a path that is not a file of the prototype is dropped.
    static func sweepTargets(_ raw: Any?, siteRelative: String, existing: Set<String>, touched: Set<String>) -> [String] {
        var out: [String] = []
        for item in (raw as? [Any] ?? []).compactMap({ $0 as? String }) {
            var text = item.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix(siteRelative + "/") { text = String(text.dropFirst(siteRelative.count + 1)) }
            guard let path = try? PrototypeFiles.validate(path: text), existing.contains(path), !touched.contains(path),
                  !out.contains(path) else { continue }
            out.append(path)
        }
        return out
    }

    static let specSystem = """
    You write the implementation specification that travels with an approved prototype. A developer who has not \
    seen the prototype must be able to build the real product from the specification and the prototype files. \
    Read the prototype files and the requirement sources with your tools; state only what they show. Answer with \
    the Markdown document only: no preface, no code fence around it.
    """

    /// The specification of a code-mode prototype: the change is described against the original sources.
    static let codeSpecSystem = """
    You write the implementation specification that travels with an approved prototype reconstructed from the \
    project's existing web interface and edited during review. A developer who has not seen the prototype must be \
    able to change the real product from the specification and the prototype files. Read the prototype files and \
    the original sources with your tools; state only what they show, and never present simulated behaviour as a \
    verified reproduction of the original. Answer with the Markdown document only: no preface, no code fence around it.
    """

    /// The SPEC.md request for the export. Requirements mode is unchanged; code mode traces screens to the
    /// sources and adds the reconstruction section with the known gaps (REQ-001, REQ-002).
    static func specPrompt(manifest: PrototypeFiles.Manifest, siteRelative relative: String, language: String) -> String {
        let decisions = manifest.history.map { "- v\($0.version): \($0.instruction.isEmpty ? "initial build" : $0.instruction) → \($0.summary)" }
            .joined(separator: "\n")
        if manifest.mode == .code {
            let sources = manifest.sources.isEmpty ? "- the project folder" : manifest.sources.map { "- \($0)" }.joined(separator: "\n")
            let assumptions = manifest.assumptions.isEmpty ? "(none)" : manifest.assumptions.map { "- \($0)" }.joined(separator: "\n")
            let gaps = manifest.gaps.isEmpty ? "(none)" : manifest.gaps.map { "- \($0)" }.joined(separator: "\n")
            return """
            Write SPEC.md for the approved prototype "\(manifest.title)" (version \(manifest.version)). The prototype files are in \
            `\(relative)/`. It is a reconstruction of the existing interface implemented in these sources (relative to the \
            project root; read them to verify what the prototype reproduces):
            \(sources)

            Sections, in this order:
            1. Purpose and users (as the code and the prototype show them).
            2. Screens: for each, its route, purpose, the data it shows, every control and what it does, and its empty, loading, error and permission states.
            3. Navigation and flows: the transitions between screens as a table (from, trigger, to, condition).
            4. Data model: entities, fields, types, relations, validation rules and the sample data shape used by data.js.
            5. Business rules and behaviours the prototype demonstrates (numbered, testable statements).
            6. Source traceability: a table of source file or view → screens and rules that reproduce it, and parts of the sources not reproduced.
            7. Decisions made during review (below), and assumptions the code did not settle.
            8. Reconstruction: sources, evidence, known gaps — the sources the prototype was reconstructed from, the source files that served as evidence for each screen, and the known gaps (below): behaviour of the original that the prototype simulates or lacks. Mark what is simulated; do not present it as verified reproduction.
            9. Out of scope for the prototype, and what the real implementation keeps that the prototype replaced (backend, authentication, Electron main process, native integrations).

            Decisions made during review:
            \(decisions.isEmpty ? "(none)" : decisions)

            Assumptions recorded at the first build:
            \(assumptions)

            Known gaps recorded at the first build:
            \(gaps)\(language)
            """
        }
        return """
        Write SPEC.md for the approved prototype "\(manifest.title)" (version \(manifest.version)). The prototype files are in \
        `\(relative)/`; the requirement sources are:
        \(manifest.sources.isEmpty ? "- the project folder" : manifest.sources.map { "- \($0)" }.joined(separator: "\n"))

        Sections, in this order:
        1. Purpose and users (from the requirements).
        2. Screens: for each, its route, purpose, the data it shows, every control and what it does, and its empty, loading, error and permission states.
        3. Navigation and flows: the transitions between screens as a table (from, trigger, to, condition).
        4. Data model: entities, fields, types, relations, validation rules and the sample data shape used by data.js.
        5. Business rules and behaviours the prototype demonstrates (numbered, testable statements).
        6. Requirements traceability: a table of requirement (quote or reference to the source) → screens and rules that satisfy it, and requirements not covered.
        7. Decisions made during review (below), and assumptions the requirements did not settle.
        8. Out of scope for the prototype, and what the real implementation must add (authentication, persistence, integrations).

        Decisions made during review:
        \(decisions.isEmpty ? "(none)" : decisions)

        Assumptions recorded at the first build:
        \(manifest.assumptions.isEmpty ? "(none)" : manifest.assumptions.map { "- \($0)" }.joined(separator: "\n"))\(language)
        """
    }
}
