"""The rules about the project and its files: shutdown order, where Swift files live, target membership, the database actor."""

from harness import app_swift, check, fresh, project, run, says, write


def clean_tree():
    """A clean tree passes, and says what it counted."""
    root = fresh()
    code, out = run(root)
    check(code == 0 and says(out, "hold", "process: 1 in 1 file(s), 1 allowed", "workspace-manager: 1 in 1 file(s), 1 allowed", "atomic-write: 1 in 1 file(s), 1 allowed"),
          "a clean tree passes and reports the ratchet numbers"
    )
    check("Subprocess.swift" not in out and "AIOperation.swift" not in out, "Subprocess.swift and AIOperation.swift are the allowed homes, not counted")
    check(says(out, "window-wiring (hooks): 0 in 0 file(s), 0 allowed", "window-wiring (back-references): 0 in 0 file(s), 0 allowed", "window-wiring (views): 0 in 0 file(s), 0 allowed"),
          "a clean tree reports the three window-wiring counts: a let closure, a struct's closure, a private or static var, a computed property and a host protocol are not wiring"
    )
    check("assistant-switch: 0 in 0 file(s), 0 allowed" in out,
          "the providers, strings, paths, member names and trailing comments do not count as naming an assistant"
    )

def window_shutdown_order():
    """window-shutdown-order"""
    root = fresh()
    composition = "MarkView/Models/Workspace/WindowComposition.swift"
    close = ("final class WindowComposition {\n    func close() {\n"
             "        tabs.shutdown()\n        project.close()\n        polling.stopAll()\n"
             "        codeXRay.close()\n        flow.close()\n        browser.close()\n"
             "        toolTabs.close()\n        terminals.stopAll()\n        gitClient.close()\n        taskBag.cancelAll()\n"
             "        connections.removeAll()\n    }\n}\n"
    )
    write(root, composition, close)
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 0, "window shutdown in dependency order passes")
    write(root, composition, close.replace("        tabs.shutdown()\n        project.close()", "        project.close()\n        tabs.shutdown()"))
    code, out = run(root)
    check(code == 1 and "[window-shutdown-order]" in out, "reordered window shutdown fails")
    write(root, composition, close.replace("        taskBag.cancelAll()", "        // taskBag.cancelAll()"))
    code, out = run(root)
    check(code == 1 and "[window-shutdown-order]" in out, "a shutdown call in a comment cannot replace the real call")
    write(root, composition, close.replace("        taskBag.cancelAll()", "        /* taskBag.cancelAll() */"))
    code, out = run(root)
    check(code == 1 and "[window-shutdown-order]" in out, "a block comment cannot replace a shutdown call")
    write(root, composition, close.replace("        taskBag.cancelAll()", "        if condition {\n            taskBag.cancelAll()\n        }"))
    code, out = run(root)
    check(code == 1 and "[window-shutdown-order]" in out, "a conditional shutdown call cannot replace an unconditional one")
    write(root, composition, close.replace("        tabs.shutdown()", "        return\n        tabs.shutdown()"))
    code, out = run(root)
    check(code == 1 and "[window-shutdown-order]" in out, "an early return cannot make shutdown calls unreachable")

def no_loose_swift():
    """no-loose-swift"""
    root = fresh()
    write(root, "MarkView/Models/Loose.swift", "struct Loose {}\n")
    write(root, "MarkView/Views/AlsoLoose.swift", "struct AlsoLoose {}\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and says(out, "[no-loose-swift] MarkView/Models/Loose.swift", "[no-loose-swift] MarkView/Views/AlsoLoose.swift"),
          "a Swift file directly in Models or Views fails and is named"
    )
    check(out.count("[no-loose-swift]") == 2, "only the loose files are reported for that rule")

def no_vendor_markview():
    """no-vendor-markview"""
    root = fresh()
    write(root, "MarkView/Models/AI/Ask.swift", "let path = \"Editor/vendor/js/markview-state.js\"\n")
    write(root, "MarkView/Resources/Editor/book.html", "<p>ok</p>\n<script src=\"vendor/js/markview-book.js\"></script>\n")
    code, out = run(root)
    check(code == 1 and says(out, "[no-vendor-markview] MarkView/Models/AI/Ask.swift:1", "[no-vendor-markview] MarkView/Resources/Editor/book.html:2"),
          "a `vendor/js/markview-` reference in Swift or HTML fails with file and line"
    )

def target_membership():
    """target-membership"""
    root = fresh()
    write(root, "MarkView/Models/Git/Orphan.swift", "struct Orphan {}\n")
    code, out = run(root)
    check(code == 1 and "[target-membership] MarkView/Models/Git/Orphan.swift: on disk but not a file reference" in out, "a Swift file on disk that the project does not know fails")
    root = fresh()
    project(root, app_swift(root), extra_refs=["MarkView/Models/Git/Gone.swift"])
    code, out = run(root)
    check(code == 1 and "[target-membership] MarkView/Models/Git/Gone.swift: referenced by MarkView.xcodeproj but missing on disk" in out,
          "a Swift file the project references but that is gone from disk fails"
    )
    root = fresh()
    hosted = "MarkViewHostedTests/Hosted.swift"
    write(root, hosted, "struct Hosted {}\n")
    project(root, app_swift(root), extra_refs=[hosted])
    code, out = run(root)
    check(code == 0, "a referenced hosted-test Swift file outside MarkView exists")
    (root / hosted).unlink()
    code, out = run(root)
    check(code == 1 and f"[target-membership] {hosted}: referenced by MarkView.xcodeproj but missing on disk" in out,
          "a missing hosted-test Swift file still fails"
    )
    root = fresh()
    files = app_swift(root)
    project(root, files, build_files=[f for f in files if not f.endswith("Ask.swift")])
    code, out = run(root)
    check(code == 1 and "[target-membership] MarkView/Models/AI/Ask.swift: referenced by MarkView.xcodeproj but not in the target's Sources build phase" in out,
          "a referenced Swift file that is not compiled by the target fails"
    )
    # Verify OpenStep ASCII pbxproj parsing works identically without plutil (used on Linux CI).
    import importlib.util, json, pathlib, shutil, subprocess
    repo_root = pathlib.Path(__file__).resolve().parents[3]
    spec = importlib.util.spec_from_file_location("arch_layout_rules", repo_root / "tools/lint/architecture/layout_rules.py")
    lr = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(lr)
    real_pbx = repo_root / "MarkView.xcodeproj/project.pbxproj"
    parsed_real = lr.parse_openstep_plist(real_pbx.read_text(encoding="utf-8"))
    if shutil.which("plutil"):
        plutil_real = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", str(real_pbx)], text=True))
        check(parsed_real == plutil_real, "the pure-Python OpenStep plist parser matches plutil on MarkView.xcodeproj")
    else:
        check("objects" in parsed_real and len(parsed_real["objects"]) > 100, "the pure-Python OpenStep plist parser reads MarkView.xcodeproj on Linux")

def semantic_database_actor():
    """semantic-database-actor"""
    root = fresh()
    write(root, "MarkView/Models/Shared/SemanticDatabase.swift", "// @MainActor in a comment does not count\nactor SemanticDatabase {\n    func search() {}\n}\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 0, "a SemanticDatabase declared as an actor passes")
    root = fresh()
    write(root, "MarkView/Models/Shared/SemanticDatabase.swift", "@MainActor\nclass SemanticDatabase {\n    func search() {}\n}\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and says(out, "[semantic-database-actor] MarkView/Models/Shared/SemanticDatabase.swift: `SemanticDatabase` must be declared as an `actor`", "[semantic-database-actor] MarkView/Models/Shared/SemanticDatabase.swift:1: `@MainActor` in the database"),
          "a SemanticDatabase that is a @MainActor class fails with both reasons"
    )
