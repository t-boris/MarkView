"""Where files live: workflow test paths, loose Swift files, vendor references and Xcode target membership."""
import json
import re
import subprocess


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
    command = ["plutil", "-convert", "json", "-o", "-", str(project)]
    converted = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    if converted.returncode != 0:
        raise RuntimeError(f"plutil could not read {tree.rel(project)}: {converted.stderr.strip()}")
    return json.loads(converted.stdout)["objects"]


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
