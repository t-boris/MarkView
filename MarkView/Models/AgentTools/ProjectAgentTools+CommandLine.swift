import Foundation

/// The way in without MCP: `--project-call` from a shell, and the Skill that teaches agents to use it.
extension ProjectAgentTools {
    // MARK: - Command line

    /// `MarkView --project-call <tool> ['<json>']`: one tool call from a shell, for agents that cannot use MCP
    /// servers. Prints the reply; exit status 1 when the call failed.
    static func runCall(arguments: [String]) -> Never {
        guard let flag = arguments.firstIndex(of: "--project-call"), flag + 1 < arguments.count else {
            print("usage: MarkView --project-call <tool> ['<json arguments>']   (tools: \(tools.map(\.name).joined(separator: ", ")))")
            exit(2)
        }
        let name = arguments[flag + 1]
        var args: [String: Any] = [:]
        if flag + 2 < arguments.count, !arguments[flag + 2].hasPrefix("--") {
            guard let data = arguments[flag + 2].data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                print("The arguments are not a JSON object.")
                exit(2)
            }
            args = object
        }
        guard toolNames.contains(name) else {
            print("Unknown tool. Tools: \(tools.map(\.name).joined(separator: ", "))")
            exit(2)
        }
        let reply = BrowserAgentTools.callApp(profile: profile, arguments: arguments, tool: name, args: args)
        print(reply.text)
        exit(reply.isError ? 1 : 0)
    }

    // MARK: - Skill

    /// The text of the Skill (`SKILL.md`) that teaches agents the same, for those without MCP.
    static func skillText(executable: String) -> String {
        """
        ---
        name: markview
        description: Read and extend the MarkView project you are working in: features, requirements, decisions, questions, bugs and prototypes. Use it to turn a prototype or an idea into MarkView features, to add requirements or bugs, or to see what the project's specification says.
        ---

        # MarkView project tools

        MarkView is the documentation environment of this project. Its features, bugs and prototypes are Markdown files in the \
        repository, and MarkView must write them so that they keep its exact format. You do that by running the command below; \
        never create or edit files under docs/features or docs/bugs by hand.

        The command works only while MarkView is running with this project open; otherwise it prints that nothing is available \
        and touches nothing. It writes only to the project of the window you work in.

        ```
        "\(executable)" --project-call <tool> '<json arguments>'
        ```

        Start with `--project-call markview_guide '{"topic":"overview"}'`, then read before you add.

        Tools: \(tools.map { "`\($0.name)`" }.joined(separator: ", ")).

        Each tool's arguments:
        \(tools.map { "- `\($0.name)`: " + $0.description + " Arguments: " + argumentSummary($0) }.joined(separator: "\n"))

        ## Turning a prototype into features

        1. `markview_list_prototypes`, then `markview_get_prototype` with `{"prototype":"<slug>"}` (read SPEC.md and screens).
        2. `markview_list_features` to see what already exists.
        3. For each capability (not each screen): `markview_create_feature`, then one `markview_add_requirement` per behaviour, with \
        testable acceptance criteria; `markview_add_decision` for choices; `markview_add_question` for what the prototype leaves open.
        4. Report the slugs you created.

        ## A prototype handed to you as a reference

        A person copies a prototype's reference from Prototype Studio, `markview://prototype/<slug>`, and gives it to you as \
        the basis for implementation changes. Pass it to `markview_get_prototype` as `prototype` (the slug, the reference or \
        the `docs/prototypes/<slug>` path all work): you get its latest saved version, files, assumptions, known gaps, review \
        history and SPEC.md when it was exported. The reference names the prototype, not a version, so it always resolves to \
        the latest saved version and stays valid after further edits. It resolves in a checkout of the project that holds \
        `docs/prototypes/<slug>/` (committed with the project): it works for agents with the same project open and is not a \
        link to publish. \
        Reading it changes no source file; the implementation is yours to make from what the prototype shows.

        ## Deployments

        `deployments` in the guide (`--project-call markview_guide '{"topic":"deployments"}'`): where the project runs and how each place \
        is doing. `markview_deployments` shows it, `markview_deployments_propose` suggests a place you found, `markview_deployments_status` \
        looks now, `markview_deployments_logs` and `markview_deployments_run` read logs and run commands, `markview_deployments_db` looks into a \
        connected PostgreSQL database (size, tables, rows, read-only queries). Read-only commands run at once; \
        anything else waits for the person's yes in the app. Never put a password, token or key into a call.

        ## How work is done

        The project's own instructions (CLAUDE.md, AGENTS.md, CONTRIBUTING.md) come first. Where they are silent: read the feature \
        and treat approved requirements, accepted decisions and answered questions as binding; work on one branch per feature or bug \
        (feat/<slug>, fix/<BUG-id>-<slug>), never on main; verify against the acceptance criteria; open one pull request per feature or \
        bug; leave status changes after "ready" to MarkView, which records them from git and GitHub. The full text: \
        `--project-call markview_guide '{"topic":"process"}'`.
        """
    }

    private static func argumentSummary(_ tool: BrowserAgentTools.Tool) -> String {
        if tool.properties.isEmpty { return "none." }
        return tool.properties.keys.sorted().map { $0 + (tool.required.contains($0) ? " (required)" : "") }.joined(separator: ", ") + "."
    }
}
