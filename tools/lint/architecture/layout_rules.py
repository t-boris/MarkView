"""Where files live: workflow test paths, loose Swift files, vendor references and Xcode target membership."""
import json
import plistlib
import re
import shutil
import subprocess


class _OpenStepPlistParser:
    """Strict parser for Apple OpenStep ASCII property lists (Xcode project.pbxproj)."""

    def __init__(self, text):
        self.text = text
        self.pos = 0
        self.length = len(text)

    def _skip_ws(self):
        text, length = self.text, self.length
        while self.pos < length:
            ch = text[self.pos]
            if ch in " \t\r\n":
                self.pos += 1
            elif text.startswith("//", self.pos):
                end = text.find("\n", self.pos + 2)
                self.pos = length if end == -1 else end + 1
            elif text.startswith("/*", self.pos):
                end = text.find("*/", self.pos + 2)
                if end == -1:
                    raise ValueError("Unterminated block comment in plist")
                self.pos = end + 2
            else:
                break

    def parse(self):
        self._skip_ws()
        value = self._parse_value()
        self._skip_ws()
        if self.pos != self.length:
            raise ValueError(f"Unexpected trailing plist content at offset {self.pos}")
        return value

    def _parse_value(self):
        self._skip_ws()
        if self.pos >= self.length:
            raise ValueError("Unexpected end of plist")
        ch = self.text[self.pos]
        if ch == "{":
            return self._parse_dict()
        if ch == "(":
            return self._parse_array()
        if ch == '"':
            return self._parse_quoted()
        return self._parse_unquoted()

    def _parse_dict(self):
        self.pos += 1
        result = {}
        while True:
            self._skip_ws()
            if self.pos >= self.length:
                raise ValueError("Unterminated dictionary in plist")
            if self.text[self.pos] == "}":
                self.pos += 1
                return result
            key = self._parse_string()
            self._skip_ws()
            if self.pos >= self.length or self.text[self.pos] != "=":
                raise ValueError(f"Expected '=' after plist key {key!r}")
            self.pos += 1
            value = self._parse_value()
            self._skip_ws()
            if self.pos >= self.length or self.text[self.pos] != ";":
                raise ValueError(f"Expected ';' after plist value for {key!r}")
            self.pos += 1
            result[key] = value

    def _parse_array(self):
        self.pos += 1
        items = []
        while True:
            self._skip_ws()
            if self.pos >= self.length:
                raise ValueError("Unterminated array in plist")
            if self.text[self.pos] == ")":
                self.pos += 1
                return items
            items.append(self._parse_value())
            self._skip_ws()
            if self.pos < self.length and self.text[self.pos] == ",":
                self.pos += 1
            elif self.pos < self.length and self.text[self.pos] == ")":
                continue
            else:
                raise ValueError(f"Expected ',' or ')' in plist array at offset {self.pos}")

    def _parse_string(self):
        self._skip_ws()
        if self.pos < self.length and self.text[self.pos] == '"':
            return self._parse_quoted()
        return self._parse_unquoted()

    def _parse_quoted(self):
        self.pos += 1
        chars = []
        text, length = self.text, self.length
        while self.pos < length:
            ch = text[self.pos]
            self.pos += 1
            if ch == '"':
                return "".join(chars)
            if ch != "\\":
                chars.append(ch)
                continue
            if self.pos >= length:
                raise ValueError("Unterminated escape in plist string")
            esc = text[self.pos]
            self.pos += 1
            if esc in ('"', "\\"):
                chars.append(esc)
            elif esc == "n":
                chars.append("\n")
            elif esc == "r":
                chars.append("\r")
            elif esc == "t":
                chars.append("\t")
            elif esc == "U":
                chars.append(chr(int(text[self.pos:self.pos + 4], 16)))
                self.pos += 4
            elif esc in "01234567":
                octal = esc
                for _ in range(2):
                    if self.pos < length and text[self.pos] in "01234567":
                        octal += text[self.pos]
                        self.pos += 1
                    else:
                        break
                chars.append(chr(int(octal, 8)))
            else:
                chars.append(esc)
        raise ValueError("Unterminated quoted string in plist")

    def _parse_unquoted(self):
        start = self.pos
        text, length = self.text, self.length
        while self.pos < length and text[self.pos] not in ' \t\r\n=;,{}()"<>':
            if text.startswith("//", self.pos) or text.startswith("/*", self.pos):
                break
            self.pos += 1
        if self.pos == start:
            raise ValueError(f"Unexpected character {text[self.pos]!r} at offset {self.pos}")
        return text[start:self.pos]


def parse_openstep_plist(text):
    """Parse an OpenStep ASCII property list into Python dicts, lists and strings."""
    return _OpenStepPlistParser(text).parse()


def check_workflow_test_paths(tree):
    """Literal test paths in workflow commands and path filters must not outlive their files."""
    for workflow in sorted((tree.root / ".github/workflows").glob("*.yml")):
        named = set(re.findall(r"tools/tests/[A-Za-z0-9_.-]+\.(?:sh|swift|py|js)", workflow.read_text()))
        for test_path in sorted(named):
            if not (tree.root / test_path).is_file():
                tree.fail("workflow-test-paths", f"{workflow.relative_to(tree.root)}: missing {test_path}")


def check_no_loose_swift(tree):
    for folder in ("MarkView/Models", "MarkView/Views"):
        base = tree.root / folder
        if not base.is_dir():
            continue
        for path in sorted(base.glob("*.swift")):
            tree.fail("no-loose-swift", f"{tree.rel(path)}: a Swift file directly in {folder}; move it into a domain folder")


def check_no_vendor_markview(tree):
    pattern = "vendor/js/markview-"
    app = tree.root / "MarkView"
    if not app.is_dir():
        return
    for path in sorted(p for p in app.rglob("*") if p.is_file() and p.suffix in (".swift", ".html")):
        report_references(tree, path, pattern)


def report_references(tree, path, pattern):
    advice = "the editor scripts live in Resources/Editor/js"
    for number, line in enumerate(path.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
        if pattern in line:
            tree.fail("no-vendor-markview", f"{tree.rel(path)}:{number}: references `{pattern}`; {advice}")


def project_objects(tree):
    project = tree.root / "MarkView.xcodeproj" / "project.pbxproj"
    if shutil.which("plutil"):
        command = ["plutil", "-convert", "json", "-o", "-", str(project)]
        converted = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        if converted.returncode != 0:
            raise RuntimeError(f"plutil could not read {tree.rel(project)}: {converted.stderr.strip()}")
        return json.loads(converted.stdout)["objects"]
    raw = project.read_bytes()
    if raw.lstrip().startswith((b"<?xml", b"<!DOCTYPE", b"<plist", b"bplist00")):
        return plistlib.loads(raw)["objects"]
    return parse_openstep_plist(raw.decode("utf-8"))["objects"]


def group_parents(objects):
    parent = {}
    for key, obj in objects.items():
        if obj["isa"] == "PBXGroup":
            for child in obj.get("children", []):
                parent[child] = key
    return parent


def full_path(objects, parent, key):
    """The repo-relative path of a file reference, joined along its groups."""
    parts = []
    while key:
        obj = objects[key]
        where, name = obj.get("sourceTree"), obj.get("path")
        if where == "<group>" and name:
            parts.append(name)
        elif where in ("SOURCE_ROOT", "<absolute>") and name:
            parts.append(name)
            break
        key = parent.get(key)
    return "/".join(reversed(parts))


def source_build_files(objects):
    """The build files of the Sources phases of the native targets."""
    targets = (obj for obj in objects.values() if obj["isa"] == "PBXNativeTarget")
    phases = (objects[key] for target in targets for key in target.get("buildPhases", []))
    for phase in phases:
        if phase["isa"] == "PBXSourcesBuildPhase":
            yield from phase.get("files", [])


def is_swift_reference(obj):
    return obj["isa"] == "PBXFileReference" and obj.get("path", "").endswith(".swift")


def project_swift_files(tree):
    """(files referenced by the project, files in the Sources build phases of its native targets), as repo-relative paths."""
    objects = project_objects(tree)
    parent = group_parents(objects)
    refs = {key: full_path(objects, parent, key) for key, obj in objects.items() if is_swift_reference(obj)}
    built = set()
    for build_key in source_build_files(objects):
        ref = objects[build_key].get("fileRef")
        if ref in refs:
            built.add(refs[ref])
    return set(refs.values()), built


def compare_membership(tree):
    referenced, built = project_swift_files(tree)
    on_disk = {tree.rel(p) for p in tree.swift_files("MarkView")}
    for path in sorted(on_disk - referenced):
        tree.fail("target-membership", f"{path}: on disk but not a file reference of MarkView.xcodeproj")
    for path in sorted((on_disk & referenced) - built):
        tree.fail("target-membership", f"{path}: referenced by MarkView.xcodeproj but not in the target's Sources build phase")
    for path in sorted(referenced):
        if not (tree.root / path).is_file():
            tree.fail("target-membership", f"{path}: referenced by MarkView.xcodeproj but missing on disk")
    for path in sorted(built - referenced):
        tree.fail("target-membership", f"{path}: in the Sources build phase but not on disk")


def check_target_membership(tree):
    if not (tree.root / "MarkView.xcodeproj" / "project.pbxproj").is_file():
        tree.fail("target-membership", "MarkView.xcodeproj/project.pbxproj is missing")
        return
    try:
        compare_membership(tree)
    except (RuntimeError, OSError, KeyError, ValueError) as error:
        tree.fail("target-membership", f"could not compare the project with the disk: {error}")
