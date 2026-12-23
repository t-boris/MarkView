"""Contracts that one named file must keep: the database actor, the Cockpit tool classes and the window's shutdown order."""
import re

from tree import code_lines

TOOL_SOURCES = ("ProjectAgentTools", "ControlAgentTools", "DeploymentAgentTools", "DiscussionAgentTools")
SHUTDOWN_ORDER = [
    "tabs.shutdown()", "project.close()", "polling.stopAll()", "codeXRay.close()", "flow.close()", "browser.close()",
    "toolTabs.close()", "terminals.stopAll()", "gitClient.close()", "taskBag.cancelAll()", "connections.removeAll()",
]


def check_database_actor(tree):
    database = tree.root / "MarkView" / "Models" / "Shared" / "SemanticDatabase.swift"
    if not database.is_file():
        return
    if not any(re.match(r"\s*actor\s+SemanticDatabase\b", line) for _, line in code_lines(database)):
        advice = "`SemanticDatabase` must be declared as an `actor`; its SQLite calls must not run on the main thread"
        tree.fail("semantic-database-actor", f"{tree.rel(database)}: {advice}")
    for number, line in code_lines(database):
        if "@MainActor" in line:
            advice = "`@MainActor` in the database; its SQLite calls must stay off the main thread"
            tree.fail("semantic-database-actor", f"{tree.rel(database)}:{number}: {advice}")


def check_tool_classes(tree):
    """The Cockpit gate must classify exactly the tool names registered in these sources."""
    policy_path = tree.root / "MarkView/Models/Cockpit/CockpitStepPolicy.swift"
    if not policy_path.is_file():
        return
    tool_paths = [tree.root / f"MarkView/Models/AgentTools/{name}.swift" for name in TOOL_SOURCES]
    if any(not path.is_file() for path in tool_paths):
        tree.fail("cockpit-tool-classes", "a tool registration source is missing")
        return
    source = policy_path.read_text()
    match = re.search(r"static\s+let\s+classes\s*:\s*\[String:\s*ToolClass\]\s*=\s*\[(.*?)\n\s*\]", source, re.S)
    if not match:
        tree.fail("cockpit-tool-classes", "the classification table could not be read")
        return
    declared = set()
    for path in tool_paths:
        declared.update(re.findall(r'tool\("(markview_[a-z_]+)"', path.read_text()))
    classified = set(re.findall(r'"(markview_[a-z_]+)"\s*:', match.group(1)))
    compare_tool_names(tree, declared, classified)


def compare_tool_names(tree, declared, classified):
    if len(declared) <= 50:
        tree.fail("cockpit-tool-classes", f"only {len(declared)} registered tools were found")
    for name in sorted(declared - classified):
        tree.fail("cockpit-tool-classes", f"unclassified tool {name}")
    for name in sorted(classified - declared):
        tree.fail("cockpit-tool-classes", f"stale classification {name}")


def check_shutdown_order(tree):
    """The window shuts down its parts in dependency order, and disconnects event handlers last."""
    composition = tree.root / "MarkView/Models/Workspace/WindowComposition.swift"
    if not composition.is_file():
        return
    source = re.sub(r"/\*.*?\*/", "", composition.read_text(), flags=re.S)
    source = "\n".join(line.split("//", 1)[0] for line in source.splitlines())
    close = re.search(r"(?ms)^    func close\(\)\s*\{\s*\n(.*?)^    \}", source)
    statements = [line.strip() for line in close.group(1).splitlines() if line.strip()] if close else []
    if statements != SHUTDOWN_ORDER:
        advice = "close() must stop each window part once in the required order"
        tree.fail("window-shutdown-order", f"{tree.rel(composition)}: {advice}")
