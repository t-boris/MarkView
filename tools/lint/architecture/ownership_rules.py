"""The ratchets measured by other tools: unowned tasks (task-ownership.sh) and domain cycles (domain-dependencies.py)."""
import importlib.util
import re
import subprocess

from count_rules import DOMAIN_CYCLES_HEADER, UNOWNED_TASK_HEADER
from ratchet import Ratchet


def check_unowned_tasks(tree, ratchets):
    command = [str(tree.lint_dir / "task-ownership.sh"), "--root", str(tree.root), "--counts"]
    ownership = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    if ownership.returncode != 0:
        tree.fail("unowned-task", f"tools/lint/task-ownership.sh failed: {ownership.stderr.strip()}")
        return
    entries = (line.split(" ", 1) for line in ownership.stdout.splitlines() if line.strip())
    spec = Ratchet("unowned-task", "unowned-task-allowlist.txt", "unowned task site(s)", UNOWNED_TASK_HEADER)
    ratchets.apply(spec, {path: int(count) for count, path in entries})


def load_measuring(lint_dir):
    spec = importlib.util.spec_from_file_location("domain_dependencies", lint_dir / "domain-dependencies.py")
    measuring = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(measuring)
    return measuring


def preferred_directions(named):
    """{layer: {(from, to)}} for the back-edges an allow-list names."""
    preferred = {}
    for key in named:
        found = re.fullmatch(r"(Models|Views)/(\w+) -> (Models|Views)/(\w+)", key)
        if found and found.group(1) == found.group(3):
            preferred.setdefault(found.group(1), set()).add((found.group(2), found.group(4)))
    return preferred


def domain_back_edges(tree, ratchets):
    """{`<layer>/<from> -> <layer>/<to>`: types} for every back-edge between domain folders: an edge that points up the layering of
    domain-dependencies.py (Appearance < Shared < AI < feature domains < Workspace), and one side of two feature domains that name
    each other. The direction an allow-list entry names stays the back-edge of such a pair; a new pair gets the lighter side."""
    measuring = load_measuring(tree.lint_dir)
    preferred = preferred_directions(ratchets.read("domain-cycles-allowlist.txt") or {})
    counts = {}
    for layer, measured in measuring.measure(tree.root).items():
        for source, target, weight, _ in measuring.back_edges(measured, preferred.get(layer, set())):
            counts[f"{layer}/{source} -> {layer}/{target}"] = weight
    return counts


def check_domain_cycles(tree, ratchets):
    noun = "type(s) named against the layering or across a cycle"
    spec = Ratchet("domain-cycles", "domain-cycles-allowlist.txt", noun, DOMAIN_CYCLES_HEADER, unit="back-edge(s)")
    ratchets.apply(spec, domain_back_edges(tree, ratchets))
