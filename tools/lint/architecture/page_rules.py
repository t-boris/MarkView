"""The editor page: it sends through mvBridge.send only and escapes HTML in one place."""
import re

from tree import code_lines, text_lines

BRIDGE_SENDERS = {"mv-kit.js", "editor.bundle.js"}   # generated bundle is checked through its source files
ESCAPERS = {"mv-kit.js", "editor.bundle.js"}


def js_dir(tree):
    return tree.root / "MarkView" / "Resources" / "Editor" / "js"


def is_page_script(path):
    return path.is_file() and path.name not in BRIDGE_SENDERS and not path.name.startswith("markview-ui-studio-")


def check_bridge_senders(tree):
    scripts = js_dir(tree)
    page_files = sorted(p for p in scripts.glob("*.js") if is_page_script(p)) if scripts.is_dir() else []
    prefs = tree.root / "MarkView" / "Models" / "Workspace" / "EditorWindowPrefs.swift"
    page_files += [p for p in [prefs] if p.is_file()]
    for path in page_files:
        check_direct_handlers(tree, path)


def check_direct_handlers(tree, path):
    advice = "talks to `messageHandlers` directly; send through mvBridge.send so the contract is checked"
    for number, line in enumerate(text_lines(path), 1):
        if "messageHandlers" in line and not line.lstrip().startswith(("//", "*", "/*")):
            tree.fail("bridge-no-bypass", f"{tree.rel(path)}:{number}: {advice}")


def check_typed_handlers(tree):
    for relative in ("MarkView/Bridge/WebViewBridge.swift",):
        path = tree.root / relative
        if path.is_file():
            check_string_cases(tree, path, relative)


def check_string_cases(tree, path, relative):
    advice = "a string `case` on a message type; register a typed handler (TypedWebBridge.on) instead"
    for number, line in code_lines(path):
        if re.match(r'\s*case\s+"', line):
            tree.fail("bridge-no-bypass", f"{relative}:{number}: {advice}")


def check_private_escapes(tree):
    scripts = js_dir(tree)
    if not scripts.is_dir():
        return
    for path in sorted(p for p in scripts.glob("*.js") if p.is_file() and p.name not in ESCAPERS):
        check_escapes(tree, path)


def check_escapes(tree, path):
    lines = text_lines(path)
    advice = "escapes HTML itself; use window.mvKit.escapeHtml / escapeAttr"
    for index, line in enumerate(lines):
        if "&amp;" in line and not any("mvkit-exempt:" in near for near in lines[max(0, index - 3):index + 1]):
            tree.fail("no-private-escape", f"{tree.rel(path)}:{index + 1}: {advice}")


def check_page(tree):
    check_bridge_senders(tree)
    check_typed_handlers(tree)
    check_private_escapes(tree)
