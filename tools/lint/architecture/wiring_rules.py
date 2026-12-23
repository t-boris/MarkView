"""window-wiring (AR-17).

A window's object graph is built in one place (WindowComposition). A feature gets what it needs of the window through a narrow
protocol or an initializer parameter, never through a closure that another object assigns after construction, never by holding the
window's whole `WorkspaceManager`, and never by a view that writes a hook into a model."""
import re

from ratchet import Ratchet
from tree import code_lines

WIRING_TYPE = [(re.compile(r"\b(?:class|actor)\s+[A-Za-z_]"), "class"), (re.compile(r"\bprotocol\s+[A-Za-z_]"), "protocol"),
               (re.compile(r"\b(?:struct|enum)\s+[A-Za-z_]"), "value"), (re.compile(r"\bextension\s+[A-Za-z_]"), "extension")]
WIRING_DECL = re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*((?:(?:private|fileprivate|internal|public|open|static|weak|unowned|lazy|nonisolated(?:\(unsafe\))?|final|override|private\(set\)|fileprivate\(set\)|internal\(set\)|public\(set\))\s+)*)(var|let)\s+([A-Za-z_]\w*)\s*:\s*(.*)$")
BACKREF_SET = re.compile(r"(?<![A-Za-z0-9_])\w+\??\.(?:workspace|manager|workspaceManager|host|presenter)\s*=\s*self\b")
VIEW_HOOK = re.compile(r"\b(?:workspaceManager|workspace|manager|wm)\.[A-Za-z_][\w.]*\s*=\s*(?:\{|\[(?:weak|unowned)|self\b)")

HOOKS_HEADER = (
    "# Closure-typed `var` properties of classes, actors and protocols in MarkView/Models that other code assigns after construction (AR-17).\n"
    "# `<count> <path>`; a ratchet that only falls. A feature takes a narrow protocol or an initializer parameter from WindowComposition\n"
    "# (an event is a publisher); run tools/lint/architecture-lint.sh --tighten after removing a site."
)
BACKREFS_HEADER = (
    "# Models that hold the window's whole WorkspaceManager, and back-references set after construction (`x.host = self`) (AR-17).\n"
    "# `<count> <path>`; a ratchet that only falls. A feature holds a narrow host protocol that WindowComposition passes at init;\n"
    "# run tools/lint/architecture-lint.sh --tighten after removing a site."
)
VIEWS_HEADER = (
    "# Views that assign a closure or `self` to a part of the window's manager (AR-17). `<count> <path>`; a ratchet that only falls.\n"
    "# The model publishes what happened and the view subscribes, or the model is given its collaborator at construction."
)


def wiring_scrub(line):
    return re.sub(r'"(?:\\.|[^"\\])*"', '""', line).split("//")[0]


def wiring_kind(prefix):
    if re.search(r"\bfunc\b|\binit\b|\bdeinit\b|\bsubscript\b|=\s*$|\bget\b|\bset\b|\bdidSet\b|\bwillSet\b", prefix):
        return "other"
    for matcher, kind in WIRING_TYPE:
        if matcher.search(prefix):
            return kind
    return "other"


def is_function_type(rest):
    """Whether the text after `name:` declares a value of function type."""
    declared = re.split(r"\s=\s|\s=$", rest)[0].strip()
    declared = re.sub(r"\{\s*get\s+set\s*\}\s*$", "", declared).strip()
    declared = re.sub(r"^(?:@\w+(?:\([^)]*\))?\s+)+", "", declared)
    return "->" in declared and declared.startswith("(") and "{" not in declared and "}" not in declared


def is_assignable_hook(top, keyword, modifiers):
    return top != "value" and keyword == "var" and not re.search(r"\b(?:static|private|fileprivate)\b", modifiers)


class WiringScan:
    """The hooks and back-references of one file, found line by line."""

    def __init__(self):
        self.hooks, self.backrefs = 0, 0
        self.stack = []
        self.carry = ""   # the start of a declaration that continues on this line (`class A: B,` then `C {`)

    def read(self, raw):
        line = wiring_scrub(raw)
        if not line.strip():
            return
        head = self.carry
        self.carry = (head + " " + line.strip()) if line.rstrip().endswith((",", "&", ":", "(")) else ""
        self.read_declaration(line)
        if BACKREF_SET.search(line):
            self.backrefs += 1
        self.track_braces(head, line)

    def read_declaration(self, line):
        top = self.stack[-1] if self.stack else None
        match = WIRING_DECL.match(line)
        if not match or top not in ("class", "protocol", "value"):
            return
        modifiers, keyword, _, rest = match.groups()
        if "WorkspaceManager" in rest:
            self.backrefs += 1
        elif is_assignable_hook(top, keyword, modifiers) and is_function_type(rest):
            self.hooks += 1

    def track_braces(self, head, line):
        for index, char in enumerate(line):
            if char == "{":
                self.stack.append(wiring_kind(head + " " + line[:index]))
            elif char == "}" and self.stack:
                self.stack.pop()


def wiring_sites(tree, files):
    """(hooks, backrefs) per file. A hook is a stored `var` of function type that other code assigns after the object exists: declared
    in a class, an actor or a protocol (`{ get set }`), not private, not static (a `let` is an initializer parameter and is fine).
    A back-reference is a stored property or requirement that mentions `WorkspaceManager`, or an assignment `x.host = self` (or
    `.workspace`, `.manager`, `.workspaceManager`, `.presenter`) made after construction."""
    hooks, backrefs = {}, {}
    for path in files:
        scan = WiringScan()
        for _, raw in code_lines(path):
            scan.read(raw)
        if scan.hooks:
            hooks[tree.rel(path)] = scan.hooks
        if scan.backrefs:
            backrefs[tree.rel(path)] = scan.backrefs
    return hooks, backrefs


def view_hook_sites(tree):
    view_hooks = {}
    for path in tree.swift_files("MarkView/Views"):
        hits = sum(1 for _, line in code_lines(path) if VIEW_HOOK.search(re.split(r"\s//", line)[0]))
        if hits:
            view_hooks[tree.rel(path)] = hits
    return view_hooks


def check_window_wiring(tree, ratchets):
    model_files = [path for path in tree.app_swift if tree.rel(path).startswith("MarkView/Models/")]
    hooks, backrefs = wiring_sites(tree, model_files)
    noun = "closure wiring propert(ies) (a `var` of function type in a class or protocol; inject a protocol or an initializer parameter)"
    spec = Ratchet("window-wiring", "window-wiring-hooks.txt", noun, HOOKS_HEADER, label="window-wiring (hooks)")
    ratchets.apply(spec, hooks)
    noun = "reference(s) to the window's WorkspaceManager (a property of its type, or `x.host = self` after construction)"
    spec = Ratchet("window-wiring", "window-wiring-backrefs.txt", noun, BACKREFS_HEADER, label="window-wiring (back-references)")
    ratchets.apply(spec, backrefs)
    noun = "hook(s) a view writes into the window's models (`manager.part.x = { ... }` or `= self`)"
    spec = Ratchet("window-wiring", "window-wiring-views.txt", noun, VIEWS_HEADER, label="window-wiring (views)")
    ratchets.apply(spec, view_hook_sites(tree))
