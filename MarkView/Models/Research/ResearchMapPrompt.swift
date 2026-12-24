import Foundation

/// The AI side of research maps (DEC-008): the prompts, the parser of the node lines the agent writes
/// while it works, and the guards that decide which nodes enter the map. The limits are enforced here,
/// in code, so the result does not depend on which model the person configured. Pure (Foundation and
/// ResearchMapDocument), so `tools/tests` can compile it alone.
enum ResearchMapPrompt {
    static func system(web: Bool, webRules: String, languageLine: String, singleNode: Bool = false) -> String {
        """
        You are a research analyst working inside a software repository, which may hold code, \
        documentation or both. You research an open question and build the answer as a mind map, \
        from the inside out: first the central subject, then the main branches, then finer topics. \
        Explore the repository with your file search and read tools; never assume what a file says \
        without reading it.

        Every finding you attach to a node starts with exactly one of these labels:
        - Project fact: something you read in a repository file. The source is its workspace-relative \
        path, with a line when useful, e.g. src/app/main.swift:42.
        - External fact: something from a web page or search result you actually opened. The source is \
        its URL.
        - AI inference: your own conclusion or general knowledge without a source you opened. \
        Knowledge from training is an inference, never an external fact.
        - Open assumption: a premise that is not verified and matters for the answer.

        \(web ? webRules : "Web search is not available for this research. Rely on the repository; label general knowledge as AI inference.")

        \(singleNode ? updateFormat : nodeFormat)

        \(languageLine)
        """
    }

    /// How the agent writes a map: one NODE line per node.
    private static let nodeFormat = """
        You write the map as lines, one node per line. A node line is the word NODE, one space, and a \
        JSON object on that same line (no line breaks inside the object, no code fence, no list marker):
        NODE {"ref":"short-label","parent":"root","title":"...","description":"...","tags":["..."],"number":1,"evidence":[{"label":"Project fact","text":"...","source":"path/file.ext:42"}]}
        - ref: a short label, unique in your answer. Later nodes name it as their parent.
        - parent: "root" (see the task for what that is), the ref of a node you wrote earlier, or the id \
        of an existing node when the task lists ids.
        - title: at most 8 words; a topic, not a sentence.
        - description: Markdown, one to four sentences or a short bullet list; what matters about the topic.
        - tags: zero to four short tags.
        - number: leave it out, unless the order of sibling nodes matters (steps, phases, a ranking); then \
        number those siblings 1, 2, 3 in that order. It is shown as a badge before the title.
        - evidence: the findings behind the description, each with label (exactly one of the four above), \
        text and source (empty for AI inference and Open assumption).
        Write each node as soon as you know it, not at the end. Anything you write that is not a node \
        line is ignored, so think aloud if you need to. Never modify files.
        """

    /// How the agent answers a task on one existing node (Expand description, Correct, Research): one UPDATE line.
    private static let updateFormat = """
        You change exactly one existing node of the map; you add no nodes. Answer with one line: the word UPDATE, \
        one space and a JSON object on that same line (no line breaks inside the object, no code fence, no list marker):
        UPDATE {"title":"...","description":"...","evidence":[{"label":"Project fact","text":"...","source":"path/file.ext:42"}]}
        - Write only the keys the task asks for; leave out the others.
        - description: Markdown, the whole new text of the node's description.
        - evidence: findings, each with label (exactly one of the four above), text and source (empty for AI \
        inference and Open assumption).
        Anything you write that is not the UPDATE line is ignored, so think aloud first if you need to, and write the \
        UPDATE line last. Never modify files and never write NODE or ROOT lines.
        """

    /// The task of a new research. `scope` is the analysis scope text (ResearchPrompt.scopeText).
    static func research(question: String, targets: [String], attachments: [String], scope: String, limits: ResearchMapRun.Limits) -> String {
        var prompt = "Research question:\n\n\(question)\n\n"
        if !targets.isEmpty {
            prompt += "Target documents (the primary focus; read them in full first, never modify them):\n"
                + targets.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        }
        if !attachments.isEmpty {
            prompt += "Attachments provided by the user (read them):\n" + attachments.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        }
        prompt += """
            Build the map from the inside out.
            1. First write one line ROOT {"title":"...","description":"...","tags":[],"evidence":[]} for the central \
            subject: what the research is about (title at most 8 words, never a copy of the question) and, in the \
            description, the answer in a nutshell.
            2. Then the main branches: 3 to 6 NODE lines with "parent":"root".
            3. Then, branch by branch, their topics (2 to 5 under each branch, parent = the branch's ref) and, where it \
            matters, one more level of detail. At most \(limits.depth) levels below the root, at most \(limits.children) \
            children under a node and \(limits.nodes) nodes in total.
            Write the main branches before any detail, so the person sees the map grow outward from the centre.


            """
        return prompt + scope
    }

    /// The task of developing one node in the direction the person gave.
    static func develop(map: ResearchMap, node: ResearchMap.Node, direction: String, scope: String, limits: ResearchMapRun.Limits) -> String {
        """
        The research map so far (id, title; indentation is depth):

        \(outline(map))

        The node to develop is \(node.id), "\(node.title)".
        \(detail(node))
        \(direction.isEmpty
            ? "The person gave no direction: choose the most useful sub-topics of this node yourself (3 to 6 children), so that the node's topic is covered."
            : "The person asks to develop it in this direction:\n\n\(direction)")

        Add new nodes under this node. Use "parent":"node" for its direct children, or the ref of a node you wrote \
        earlier for a deeper level (at most \(limits.depth) levels below the node, at most \(limits.children) children \
        under a node and \(limits.nodes) nodes in total). If the direction asks for options, alternatives or \
        variants, write each option as its own child node of the node, with its trade-offs in the description. Do not \
        repeat topics the map already has. Research the repository and, if allowed, the web, for the facts behind \
        each node.


        \(scope)
        """
    }

    /// Expand description: the node's description is rewritten and extended; nothing else changes.
    static func describe(map: ResearchMap, node: ResearchMap.Node, scope: String) -> String {
        """
        The research map (id, title; indentation is depth):

        \(outline(map))

        The node to expand is \(node.id), "\(node.title)".
        \(detail(node, descriptionLimit: 4000, findings: 12))
        Expand the description of this node. Keep what is correct and useful, and add what is missing: what the topic \
        is, how it works, why it matters for the research question "\(map.question)", trade-offs and concrete examples. \
        Write about two to four short paragraphs or a compact bullet list in Markdown, not an essay. Research the \
        repository and, if allowed, the web, for the facts behind the additions.

        Write the key "description" (the whole new text, which replaces the old one) and the key "evidence" (only the \
        NEW findings behind your additions; the existing findings stay). Do not write "title".


        \(scope)
        """
    }

    /// Correct: the person says what is wrong; the node is rewritten to fit the facts.
    static func correct(map: ResearchMap, node: ResearchMap.Node, note: String, scope: String) -> String {
        """
        The research map (id, title; indentation is depth):

        \(outline(map))

        The node to correct is \(node.id), "\(node.title)".
        \(detail(node, descriptionLimit: 4000, findings: 12))
        The person says this about the node:

        \(note)

        Check the claim against the repository and, if allowed, the web. Do not take it on faith and do not defend the \
        old text: if the person is right, fix the node; if the facts show otherwise, keep what is true and say in the \
        description why. Keep what is correct. Change only this node.

        Write the keys "title" (only if the title must change), "description" (the whole corrected text) and \
        "evidence" (the complete list of findings that support the corrected node; it replaces the old list, so \
        include the old findings that still hold).


        \(scope)
        """
    }

    /// Research: facts for one node, as evidence; the description and the children stay.
    static func investigate(map: ResearchMap, node: ResearchMap.Node, scope: String) -> String {
        """
        The research map (id, title; indentation is depth):

        \(outline(map))

        The node to research is \(node.id), "\(node.title)".
        \(detail(node, descriptionLimit: 3000, findings: 12))
        Research this node and nothing else: find the facts that confirm, qualify or contradict what it says, in the \
        repository and, if allowed, on the web. Prefer primary sources. Findings that repeat an existing one are of no use.

        Write only the key "evidence": the NEW findings (the existing ones stay). Label a finding that contradicts \
        the node's description as such in its text. Do not write "title" or "description".


        \(scope)
        """
    }

    /// The task of continuing a research that stopped early.
    static func continuation(map: ResearchMap, question: String, scope: String, limits: ResearchMapRun.Limits) -> String {
        let thin = map.nodes.filter { map.children(of: $0.id).isEmpty && map.depth(of: $0.id) < limits.depth }
            .map { "- \($0.id) \"\($0.title)\"" }.joined(separator: "\n")
        return """
            Research question:

            \(question)

            The research stopped before it was finished. This is the map so far (id, title; indentation is depth):

            \(outline(map))

            Continue the research: develop the branches that are missing detail, and add main branches the question needs \
            that the map does not have yet. Nodes that have no children yet:
            \(thin.isEmpty ? "(none)" : thin)

            Use "parent":"root" for a new main branch, the id of an existing node to add under it, or the ref of a node \
            you wrote earlier. At most \(limits.depth) levels below the root, at most \(limits.children) children under a \
            node and \(limits.nodes) new nodes in total. Do not repeat topics the map already has and do not write a ROOT \
            line.


            \(scope)
            """
    }

    /// The outline of the map for a prompt: one line per node, two spaces per level.
    static func outline(_ map: ResearchMap) -> String {
        map.nodes.prefix(200).map { String(repeating: "  ", count: map.depth(of: $0.id)) + "- \($0.id) \($0.title)" }.joined(separator: "\n")
    }

    private static func detail(_ node: ResearchMap.Node, descriptionLimit: Int = 1500, findings: Int = 8) -> String {
        var text = ""
        if !node.description.isEmpty { text += "Its description:\n\(String(node.description.prefix(descriptionLimit)))\n" }
        if !node.evidence.isEmpty {
            text += "Its findings:\n" + node.evidence.prefix(findings).map { "- [\($0.label.rawValue)] \(String($0.text.prefix(300)))" }.joined(separator: "\n") + "\n"
        }
        return text
    }
}
