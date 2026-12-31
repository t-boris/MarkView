import Foundation

extension PrototypeAI {
    /// One unit's description is a short answer; a run that has not finished by then is given up and the unit keeps the text made from the review requests.
    static let describeTimeout: TimeInterval = 240

    /// One changed unit and what the assistant is given to describe it.
    struct ChangeEvidence {
        var scratch: URL
        var versionSite: URL
        var liveSite: URL
        var unit: PrototypeHandoff.Unit
        var draft: PrototypeHandoff.Draft
        var diff: String
    }

    /// One assistant run that says what the application's code must change for one changed unit of a prototype (feature "Prototype and
    /// code stay in step", REQ-018): it is given the unit's files before and after, the line difference, the review requests and the two
    /// screenshots, and answers with a short list. It reads only `scratch` (the pictures) and the two folders of the prototype, never the
    /// application's source, and writes nothing. `record` counts the run in the workspace's usage like every other prototype run.
    static func describeChange(root: URL, evidence: ChangeEvidence, record: @escaping Record) async throws -> [String] {
        let fm = FileManager.default
        let unit = evidence.unit, draft = evidence.draft
        func existing(_ folder: URL) -> [String] {
            unit.files.map { folder.appendingPathComponent($0).path }.filter { fm.fileExists(atPath: $0) }
        }
        let prompt = PrototypeHandoff.describePrompt(unit: unit, draft: draft, beforeFiles: existing(evidence.versionSite),
                                                     afterFiles: existing(evidence.liveSite), diff: evidence.diff)
        let pictures = [unit.before, unit.after].compactMap { $0.path.map { URL(fileURLWithPath: $0) } }
        let ask = Ask(system: PrototypeHandoff.describeSystem, prompt: prompt, schema: PrototypeHandoff.describeSchema,
                      operation: .prototypeHandoff, detail: draft.prototypeSlug, effort: "low", images: pictures,
                      reading: "the prototype's versions", readable: evidence.scratch,
                      alsoReadable: [evidence.versionSite, evidence.liveSite], timeout: Self.describeTimeout)
        let result = try await call(ask, in: RunContext(root: root, language: "", record: record, stage: { _ in }))
        guard let lines = PrototypeHandoff.parseDescription(result.structured) else {
            throw PrototypeFiles.Failure.edits(["The assistant's answer is not a list of changes."])
        }
        return lines
    }
}
