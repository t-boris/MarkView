import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The call that has the assistant read the project and propose its layers. The assistant explores the folder on its own
/// with read-only tools; it is told what the layers are for, never what to open.
enum AuditLayersPass {
    /// Asks once. `refining` are the saved layers to correct; without them the request says nothing of saved layers.
    /// There is no time limit: how long reading takes depends on the project, and the person can cancel. An answer whose
    /// form is broken is not asked for again, because that reads the whole project again: the person decides. The assumptions are what
    /// the assistant went on with when nobody answered its question.
    static func propose(refining: AuditRules?, session: AuditSemanticPass.Session) async throws -> (answer: AuditLayersAnswer, assumptions: [String]) {
        let name = "Audit: define layers"
        let request = CLICompletion.Request(project: session.root, prompt: prompt(refining: refining), systemPrompt: system,
                                            jsonSchema: schema, readableFolder: session.root).with {
            $0.timeout = nil
            $0.assistantOverride = session.assistant
            // One model of the whole project: subagents would each read the same code again.
            $0.subagents = false
            $0.readsLinkedFolders = false
        }
        let operation = AIOperation<CLICompletion.Request, AuditLayersAnswer>(name: name, parse: { result in
            let json = AIJSONSalvage.extractJSONString(from: AIJSONSalvage.answerText(result))
            return try AuditLayersAnswer.read(Data(json.utf8)).get()
        }, onResult: { $0.record(in: session.database) })
        let run = try await operation.execute(request)
        return (run.output, run.result.assumptions)
    }

    // MARK: What the assistant is asked

    static let system = """
        You find the architecture layers of a software project by reading its code. You only read: you never change, create or \
        delete a file and you run no command that changes the project. You stay inside the project folder. You say only what \
        you saw in the code.
        """

    static func prompt(refining: AuditRules?) -> String {
        """
        Read this project and \(refining == nil ? "propose its architecture layers" : "correct its architecture layers"). A \
        dependency check will use them to find code that depends in the wrong direction, so wrong layers give wrong problems.

        Explore the project folder on your own and decide yourself which files to open. Look at the folder structure, then \
        read enough code and imports to know what each part does and what depends on what. Judge by what the code does, not by \
        what a folder is called.
        \(task(refining: refining))

        # How the check uses the layers

        - The list goes from inner to outer. The first layer is the core of the project and knows nothing of the others; the \
        last one is the outermost, for example what the person sees. Code may use its own layer and the layers before it in \
        the list. Every use of a layer after it is reported as a problem.
        - A layer holds folders, given as patterns relative to the project folder. `App/UI/**` is everything under App/UI; `**` \
        is any number of folders; `*` and `?` stay inside one name, as in `src/*/model/**`; a pattern may also name one file.
        - A file belongs to the layer of the longest pattern that matches it. `App/**` in one layer and `App/UI/**` in another \
        mean: the UI folder, and the rest of App.
        - "pure" is true for a layer that must not use UI, storage, network or process frameworks: every such use in it is \
        reported. Set it when the layer is meant to be free of them, even if a few files are not.
        - Test files are not checked and need no layer.

        # What to give

        For each layer, in the order from inner to outer:
        - name: short and unique, in the project's own words where it has them
        - paths: one or more folder patterns that exist in the project
        - pure: true or false
        - reason: one to three sentences on why these folders are one layer at this place, naming what you saw in the code

        Give every folder with source code to exactly one layer. Give as many layers as the code really has, not a textbook \
        set. Describe the structure the code follows for the most part: where a few files break it, keep the layer and let the \
        check report them.

        Answer with JSON only: {"layers": [{"name": "...", "paths": ["..."], "pure": true, "reason": "..."}]}
        """
    }

    /// What the two requests do not share. A fresh proposal must not be steered by the rules file it would find in the folder.
    private static func task(refining: AuditRules?) -> String {
        guard let refining else {
            return """

                Do not open \(AuditRules.fileName) in the project folder: it is a settings file of the tool that asks you, not \
                code of the project. Decide from the code alone.
                """
        }
        return """

            # The layers now

            The project declares these layers in \(AuditRules.fileName). The person may have corrected them by hand:

            \(refining.text())
            Start from them. Keep every name, folder, place and flag the code supports, and change only what the code \
            contradicts or what is missing. Answer with the full list, the unchanged layers too. The reason of a layer says \
            what you changed in it and why, or why it stays as it is.
            """
    }

    private static var schema: [String: Any] {
        let properties: [String: Any] = [
            "name": ["type": "string"],
            "paths": ["type": "array", "items": ["type": "string"]],
            "pure": ["type": "boolean"],
            "reason": ["type": "string"],
        ]
        let layer: [String: Any] = ["type": "object", "additionalProperties": false, "required": properties.keys.sorted(), "properties": properties]
        return ["type": "object", "additionalProperties": false, "required": ["layers"],
                "properties": ["layers": ["type": "array", "items": layer]]]
    }
}
