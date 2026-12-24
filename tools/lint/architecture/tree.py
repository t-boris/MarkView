"""The tree being linted and what the rules found in it."""
from functools import cached_property


def code_lines(path):
    """The lines of a Swift file that are not whole-line comments, with their numbers."""
    for number, line in enumerate(path.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
        if not line.lstrip().startswith("//"):
            yield number, line


def text_lines(path):
    return path.read_text(encoding="utf-8", errors="replace").splitlines()


class Tree:
    def __init__(self, root, tighten, lint_dir):
        self.root, self.tighten, self.lint_dir = root, tighten, lint_dir
        self.violations = []   # (rule, message)
        self.notes = []

    def fail(self, rule, message):
        self.violations.append((rule, message))

    def rel(self, path):
        return path.relative_to(self.root).as_posix()

    def swift_files(self, *folders):
        found = []
        for folder in folders:
            base = self.root / folder
            if base.is_dir():
                found += sorted(p for p in base.rglob("*.swift") if p.is_file())
        return found

    @cached_property
    def app_swift(self):
        return self.swift_files("MarkView")

    @cached_property
    def package_swift(self):
        return self.swift_files("Packages")
