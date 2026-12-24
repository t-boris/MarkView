"""js-interpolation (AR-04): no script for a web view is built by Swift string interpolation."""
import re
from dataclasses import dataclass

from swift_text import expression, function_bodies, literal_interpolates


@dataclass
class ScriptCall:
    """One `evaluateJavaScript(` / `callAsyncJavaScript(` call: its file, the file's text and where the call starts."""
    path: object
    text: str
    start: int
    where: str


class Scripts:
    def __init__(self, tree):
        self.tree = tree
        self.files = tree.swift_files("MarkView", "Packages")
        self.functions = function_bodies(self.files)

    def fail(self, message):
        self.tree.fail("js-interpolation", message)

    def check_file(self, path):
        text = path.read_text(encoding="utf-8", errors="replace")
        for match in re.finditer(r"\b(?:evaluateJavaScript|callAsyncJavaScript)\(", text):
            line_start = text.rfind("\n", 0, match.start()) + 1
            if text[line_start:match.start()].lstrip().startswith("//"):
                continue
            number = text.count("\n", 0, match.start()) + 1
            call = ScriptCall(path, text, match.start(), f"{self.tree.rel(path)}:{number}")
            self.check_call(call, match.end())

    def check_call(self, call, argument_start):
        argument, interpolates = expression(call.text, argument_start, True)
        argument = argument.strip()
        if argument.startswith("JS."):
            return
        if interpolates:
            advice = "use JS.call(function, args:) or a constant script with `arguments:`"
            self.fail(f"{call.where}: the script is built by string interpolation; {advice}")
            return
        name = re.match(r"^(?:[A-Za-z_]\w*\.)*([A-Za-z_]\w*)\s*(\(|$)", argument)
        if not name:
            return
        if name.group(2) == "(":   # a helper function builds the script
            self.check_helper(name.group(1), f"{call.where}: `{name.group(1)}`", " builds the script by string interpolation")
            return
        self.check_variable(call, argument, name.group(1))

    def check_helper(self, helper, subject, verdict):
        for helper_path, helper_line, body in self.functions.get(helper, []):
            if literal_interpolates(body):
                self.fail(f"{subject} ({self.tree.rel(helper_path)}:{helper_line}){verdict}")

    def declaration(self, call, argument, name):
        """(the match of the variable's `let`/`var` ... `=`, the text it is in), or (None, None) for a parameter."""
        pattern = r"\b(?:static\s+)?(?:let|var)\s+" + re.escape(name) + r"\b[^=\n{]*=\s*"
        declaration = None
        for candidate in re.finditer(pattern, call.text):
            if declaration is None or candidate.start() < call.start:
                declaration = candidate
        if declaration is not None:
            return declaration, call.text
        if "." not in argument.split("(")[0]:
            return None, None
        return self.declaration_anywhere(pattern)

    def declaration_anywhere(self, pattern):
        for other in self.files:
            other_text = other.read_text(encoding="utf-8", errors="replace")
            found = re.search(pattern, other_text)
            if found:
                return found, other_text
        return None, None

    def check_variable(self, call, argument, name):
        """A variable or a property: its initializer (a bare name is looked up in this file, a qualified one in all files)."""
        declaration, text = self.declaration(call, argument, name)
        if declaration is None:
            return   # a parameter: the caller builds the script
        initializer, interpolates = expression(text, declaration.end(), False)
        if initializer.strip().startswith("JS."):
            return
        if interpolates:
            self.fail(f"{call.where}: `{name}` is built by string interpolation; use JS.call(function, args:)")
            return
        helper = re.match(r"\s*(?:[A-Za-z_]\w*\.)*([A-Za-z_]\w*)\s*\(", initializer)
        if helper:
            subject = f"{call.where}: `{name}` comes from `{helper.group(1)}`"
            self.check_helper(helper.group(1), subject, ", which builds the script by string interpolation")


def check_js_interpolation(tree):
    scripts = Scripts(tree)
    for path in scripts.files:
        if "/Tests/" not in tree.rel(path):
            scripts.check_file(path)
