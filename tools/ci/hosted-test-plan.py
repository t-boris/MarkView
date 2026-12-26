#!/usr/bin/env python3
"""Plan and verify CI's hosted XCTest runs from the exact built product."""

import argparse
from collections import Counter, defaultdict
import importlib.util
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
TARGET = "MarkViewHostedTests"
LANES = 5
CORE_PACKAGE = "Packages/MarkViewCore"
CORE_TEST_PATH = f"{CORE_PACKAGE}/Tests/MarkViewCoreTests"
SHARED_DOMAINS = {"Appearance", "Shared", "AI", "Workspace"}
# These entry points run on Linux in pure-tests. They are outside both Xcode targets,
# are invoked as separate Node processes, and are not resources or hosted fixtures.
PURE_ENTRY_POINTS = {
    "tools/tests/document-files.test.js": "document-files-tests",
    "tools/tests/process-graph-layout-tests.mjs": "process-graph-layout-tests",
    "tools/tests/xray-projections.test.js": "xray-projections",
}
SCOPED_EDITOR_JS_RULES = (
    (
        ("MarkView/Resources/Editor/js/markview-document-files.js",),
        ("EditorHostTests/testDocumentFile",),
        "document-files editor script",
    ),
    (
        (
            "MarkView/Resources/Editor/js/markview-process-model.js",
            "MarkView/Resources/Editor/js/markview-process-layout.js",
            "MarkView/Resources/Editor/js/markview-process-panel.js",
            "MarkView/Resources/Editor/js/markview-process-viewport.js",
            "MarkView/Resources/Editor/js/markview-process-view.js",
        ),
        ("EditorHostTests/testProcess", "PRWorkflowImpactHostTests/", "DevelopmentRulesHostTests/"),
        "process-graph editor script",
    ),
)
REGRESSION = {
    "BridgeContractHostTests/testEditorAndDiscussionBridge",
    "BridgeContractValidationHostTests/testContractValidation",
    "EditorHostTests/testEditorLoadsDocumentWithScopedWindowParts",
    "EditorHostTests/testEditorMessagesCarryDocumentIdentity",
    "EditorHostTests/testRealWindowCompositionConstructsPartsOnDemand",
    "EditorHostTests/testThemeModelAndStoredSettings",
}
# The Cockpit runtime has its own packaged-runtime workflow. The remainder
# require explicit live providers or user-controlled fixtures.
EXTERNAL = {
    "CockpitRuntimeIntegrationHostTests": "Copilot Cockpit Checks (packaged runtime)",
    "ManualNativeQAHostTests": "manual native QA",
    "ManualPrototypeLiveHostTests": "manual prototype provider",
    "ManualProviderLiveHostTests": "manual assistant provider",
    "ManualRemoteProviderHostTests": "manual remote provider",
    "ManualUIStudioLiveHostTests": "manual UI Studio provider",
}
KNOWN_SKIPS = {
    "AuditHostTests/testManualLiveSemanticPass",
    "EditorHostTests/testDatabaseExplorerLocalPostgres",
    "FeaturePreviewHostTests/testTheDiscussionWithTheRealAssistant",
    "GraphPerformanceProbe/testLargeProjectActionTimings",
    "GraphPerformanceProbe/testOpenContentsOnProjectDocument",
    "GraphPerformanceProbe/testOpenGraphCreatorOnProject",
    "GraphPerformanceProbe/testProcessUpdateSizeOnSavedArchitecture",
}
# Preserve the environments and process boundaries established by the suite scripts.
# A class selector covers additions automatically. Method selectors follow the
# wrappers' exact selections; any newly enumerated method requires an explicit owner.
ISOLATED = {
    "terminal-host-tests": ("TerminalLayoutHostTests", "TerminalLinkHostTests"),
    "welcome-screen-tests": ("WelcomeScreenHostTests",),
    "theme-web-tests": ("ThemeWebHostTests/testWebThemes",),
    "research-map-web-tests": ("ResearchMapWebHostTests/testResearchMapWeb",),
    "ui-studio-web-tests": ("UIStudioWebHostTests/testUIStudioWebRuntime",),
    "project-ai-choice-tests": ("ProjectAIChoiceHostTests/testProjectAssistantChoices",),
    "qa-isolated": (
        "RemoteWorkspaceHostTests", "PersistentRemoteHostTests", "RemoteRelaySettingsHostTests/testRelayCredentials",
        "SavedRemoteConnectionsHostTests/testSavedConnections", "CLICompletionTimeoutHostTests",
        "AssistantExtensionHostTests", "ACPContinuationHostTests",
    ),
}
PHASES = {
    "RemoteRelaySettingsHostTests/testRelayCredentials": 3,
    "SavedRemoteConnectionsHostTests/testSavedConnections": 3,
}
VERSION_DIFF_LINE = re.compile(
    r"^[+-]\s*(?:MARKETING_VERSION|CURRENT_PROJECT_VERSION)\s*=\s*[0-9]+(?:\.[0-9]+)*;\s*$"
)
TOP_FUNC_OR_VAR = re.compile(r"^(?:@\w+(?:\([^)\n]*\))?\s+)*(?:func|let|var)\s+([A-Za-z_]\w*)", re.M)
TEST_FUNC = re.compile(r"\bfunc\s+(test[A-Za-z0-9_]+)\s*\(")
CLASS_OR_EXT = re.compile(r"^(?:@\w+(?:\([^)\n]*\))?\s+)*(?:final\s+)?(?:class|extension)\s+([A-Za-z_]\w*)", re.M)
EDITOR_HOST_CLASS = re.compile(r"^(?:@\w+(?:\([^)\n]*\))?\s+)*(?:final\s+)?class\s+EditorHostTests\b", re.M)


def _load_domdep():
    path = ROOT / "tools/lint/domain-dependencies.py"
    if not path.is_file():
        return None
    prev = sys.dont_write_bytecode
    sys.dont_write_bytecode = True
    try:
        spec = importlib.util.spec_from_file_location("markview_domain_dependencies", path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module
    except (OSError, ImportError, SyntaxError, ValueError):
        return None
    finally:
        sys.dont_write_bytecode = prev


def core_unit_test_sources():
    try:
        result = subprocess.run(
            ["swift", "package", "--package-path", CORE_PACKAGE, "describe", "--type", "json"],
            cwd=ROOT, capture_output=True, check=True,
        )
        targets = json.loads(result.stdout)["targets"]
        tests = next(target for target in targets if target["name"] == "MarkViewCoreTests")
        if tests["type"] != "test" or tests.get("product_memberships"):
            return set()
        project = (ROOT / "MarkView.xcodeproj/project.pbxproj").read_text()
        return {
            f"{CORE_PACKAGE}/{tests['path']}/{name}"
            for name in tests["sources"] if Path(name).name not in project
        }
    except (OSError, ValueError, KeyError, TypeError, StopIteration, subprocess.CalledProcessError):
        return set()


def is_docs_only_path(path):
    return (
        path.startswith(("docs/", "tasks/"))
        or ("/" not in path and path.endswith(".md"))
        or path.startswith("MarkView-Presentation.")
    )


def is_version_only_pbxproj(base):
    diff = subprocess.run(
        ["git", "diff", "-U0", "--no-renames", base, "HEAD", "--", "MarkView.xcodeproj/project.pbxproj"],
        cwd=ROOT, capture_output=True, text=True,
    )
    raw = diff.stdout.decode("utf-8", errors="replace") if isinstance(diff.stdout, bytes) else (diff.stdout or "")
    if diff.returncode != 0 or not raw.strip():
        return False
    removed = 0
    added = 0
    in_hunk = False
    for line in raw.splitlines():
        if line.startswith("@@"):
            in_hunk = True
            continue
        if not in_hunk:
            continue
        if line.startswith("---") or line.startswith("+++") or line.startswith("\\"):
            continue
        if line.startswith("-"):
            if not VERSION_DIFF_LINE.match(line):
                return False
            removed += 1
        elif line.startswith("+"):
            if not VERSION_DIFF_LINE.match(line):
                return False
            added += 1
        else:
            return False
    return removed > 0 and removed == added


def _build_source_index(domdep, inventory):
    """Build Swift type & helper reference graph across MarkView/ and MarkViewHostedTests/."""
    files_by_dom = {}
    views_by_dom = {}
    for layer in ("Models", "Views"):
        for dom, paths in domdep.domain_files(str(ROOT), layer).items():
            if dom not in SHARED_DOMAINS:
                files_by_dom.setdefault(dom, []).extend(paths)
                if layer == "Views":
                    views_by_dom[dom] = paths
    decls = domdep.LayerDeclarations(files_by_dom)
    unique_type_to_dom = {name: next(iter(owners)) for name, owners in decls.toplevel.items() if len(owners) == 1}
    ambiguous_feature_types = {name: owners for name, owners in decls.toplevel.items() if len(owners) > 1}
    view_decls = domdep.LayerDeclarations(views_by_dom)

    # Check if any MarkView/Models file references any top-level View type (should be empty by layering).
    models_ref_view_domains = set()
    models_root = ROOT / "MarkView/Models"
    if models_root.is_dir():
        for path in sorted(models_root.rglob("*.swift")):
            text = path.read_text(encoding="utf-8", errors="replace")
            for ident in domdep.identifiers(text):
                for vdom in view_decls.toplevel.get(ident, ()):
                    models_ref_view_domains.add(vdom)

    ht_texts = {}
    ht_local_decls = defaultdict(set)
    ht_top_syms = defaultdict(set)
    file_tests = defaultdict(set)
    file_classes = defaultdict(set)
    class_files = defaultdict(set)
    class_tests = defaultdict(set)
    editor_host_base_files = set()
    for name in inventory:
        cls = name.split("/")[0]
        if cls not in EXTERNAL:
            class_tests[cls].add(name)

    ht_root = ROOT / "MarkViewHostedTests"
    if ht_root.is_dir():
        for path in sorted(ht_root.rglob("*.swift")):
            rel = path.relative_to(ROOT).as_posix()
            text = path.read_text(encoding="utf-8", errors="replace")
            ht_texts[rel] = text
            if EDITOR_HOST_CLASS.search(text):
                editor_host_base_files.add(rel)
            for match in domdep.DECLARATION.finditer(text):
                sym = match.group("name")
                ht_local_decls[rel].add(sym)
                if not match.group("indent") and not re.search(r"private|fileprivate", match.group("mods")):
                    ht_top_syms[sym].add(rel)
            for match in TOP_FUNC_OR_VAR.finditer(text):
                ht_top_syms[match.group(1)].add(rel)
            owners = [(m.start(), m.group(1)) for m in CLASS_OR_EXT.finditer(text)]
            for _, cls in owners:
                file_classes[rel].add(cls)
                class_files[cls].add(rel)
            for fm in TEST_FUNC.finditer(text):
                pos, fn = fm.start(), fm.group(1)
                cls = None
                for opos, oname in owners:
                    if opos < pos:
                        cls = oname
                if cls:
                    key = f"{cls}/{fn}"
                    if key in inventory and cls not in EXTERNAL:
                        file_tests[rel].add(key)

    ht_refs_doms = defaultdict(set)
    ht_used_by = defaultdict(set)
    for rel, text in ht_texts.items():
        ids = domdep.identifiers(text) - ht_local_decls[rel]
        for ident in ids:
            dom = unique_type_to_dom.get(ident)
            if dom:
                ht_refs_doms[rel].add(dom)
            owners = ht_top_syms.get(ident)
            if owners and len(owners) == 1:
                owner = next(iter(owners))
                if owner != rel:
                    ht_used_by[owner].add(rel)

    return {
        "unique_type_to_dom": unique_type_to_dom,
        "ambiguous_feature_types": ambiguous_feature_types,
        "models_ref_view_domains": models_ref_view_domains,
        "ht_texts": ht_texts,
        "file_tests": file_tests,
        "file_classes": file_classes,
        "class_files": class_files,
        "class_tests": class_tests,
        "editor_host_base_files": editor_host_base_files,
        "ht_refs_doms": ht_refs_doms,
        "ht_used_by": ht_used_by,
    }


def _collect_tests_from_ht_files(seed_files, idx, inventory, manifest_suites, changed_path):
    reached = set(seed_files)
    queue = list(seed_files)
    while queue:
        cur = queue.pop()
        if cur in idx["editor_host_base_files"]:
            return None
        for caller in idx["ht_used_by"].get(cur, ()):
            if caller not in reached:
                reached.add(caller)
                queue.append(caller)
        for cls in idx["file_classes"].get(cur, ()):
            if cls != "EditorHostTests":
                for sibling in idx["class_files"].get(cls, ()):
                    if sibling not in reached:
                        reached.add(sibling)
                        queue.append(sibling)
        if len(reached) > 60:
            return None

    selected = set()
    for rel in reached:
        for test_name in idx["file_tests"].get(rel, ()):
            selected.add(test_name)
        for cls in idx["file_classes"].get(rel, ()):
            if cls != "EditorHostTests":
                selected.update(idx["class_tests"].get(cls, ()))

    # Also include any dedicated isolated manifest suite naming changed_path.
    for suite in manifest_suites:
        if suite["name"] in ISOLATED and changed_path in suite.get("sources", []):
            entries = ISOLATED[suite["name"]]
            for name in inventory:
                cls = name.split("/")[0]
                if cls not in EXTERNAL and (cls in entries or name in entries):
                    selected.add(name)
    return selected if selected else None


def _scoped_editor_js_tests(path, inventory):
    for paths, prefixes, label in SCOPED_EDITOR_JS_RULES:
        if path in paths:
            matched = {
                name for name in inventory
                if name.split("/")[0] not in EXTERNAL and any(name.startswith(prefix) for prefix in prefixes)
            }
            return (matched, label) if matched else (None, label)
    return None, None


def select_scope(event, base, inventory=None):
    """Return (mode, selected_tests_or_None, reasons) where mode is 'full', 'focused', or 'scoped'."""
    if event not in {"pull_request", "push"}:
        return "full", None, [f"{event} requests the full automated inventory"]
    if not re.fullmatch(r"[0-9a-f]{40}", base) or base == "0" * 40:
        return "full", None, ["comparison commit missing or invalid"]
    diff = subprocess.run(
        ["git", "diff", "--no-renames", "--name-status", "-z", base, "HEAD", "--"],
        cwd=ROOT, capture_output=True,
    )
    if diff.returncode:
        return "full", None, ["Git could not establish the change set"]
    fields = diff.stdout.split(b"\0")[:-1]
    if not fields or len(fields) % 2:
        return "full", None, ["Git returned an empty or unrecognized change set"]
    manifest = json.loads((ROOT / "tools/tests/manifest.json").read_text())
    manifest_suites = manifest["suites"]
    pure_suites = {suite["name"]: suite for suite in manifest_suites if suite["tier"] == "pure"}
    other_suite_sources = {
        path for suite in manifest_suites if suite["tier"] != "pure" for path in suite["sources"]
    }
    core_sources = None
    domdep = None
    measured = None
    src_index = None
    reasons = []
    extra_tests = set()
    has_substantive_change = False

    def ensure_graph():
        nonlocal domdep, measured, src_index
        if inventory is None:
            return False
        if domdep is None:
            domdep = _load_domdep()
            if domdep is None:
                return False
            measured = domdep.measure(str(ROOT))
            if domdep.back_edges(measured["Models"]) or domdep.back_edges(measured["Views"]):
                return False
            src_index = _build_source_index(domdep, inventory)
        return True

    for status, raw_path in zip(fields[::2], fields[1::2]):
        path = raw_path.decode("utf-8", errors="backslashreplace")
        if status != b"M":
            return "full", None, [f"full inventory required by {status.decode(errors='replace')} {path}"]
        if is_docs_only_path(path):
            reasons.append(f"{path} is documentation ignored by CI triggers")
            continue
        if path == "MarkView.xcodeproj/project.pbxproj":
            if not is_version_only_pbxproj(base):
                return "full", None, [f"full inventory required by non-version change in {path}"]
            reasons.append(f"{path} only bumps MARKETING_VERSION/CURRENT_PROJECT_VERSION")
            continue
        if path in PURE_ENTRY_POINTS and path not in other_suite_sources:
            suite = pure_suites.get(PURE_ENTRY_POINTS[path])
            if not suite or (path != suite["script"] and path not in suite["sources"]):
                return "full", None, [f"cannot confirm the pure CI entry point for {path}"]
            has_substantive_change = True
            reasons.append(f"{path} runs in pure-tests as {suite['name']}")
            continue
        if path.startswith(f"{CORE_TEST_PATH}/") and path.endswith(".swift") and path not in other_suite_sources:
            if core_sources is None:
                core_sources = core_unit_test_sources()
            if path not in core_sources:
                return "full", None, [f"cannot confirm package test target ownership of {path}"]
            has_substantive_change = True
            reasons.append(f"{path} belongs to the MarkViewCoreTests target run by the build job")
            continue
        if inventory is not None:
            js_tests, js_label = _scoped_editor_js_tests(path, inventory)
            if js_tests:
                has_substantive_change = True
                extra_tests.update(js_tests)
                reasons.append(f"{path} ({js_label}) selects {len(js_tests)} hosted tests plus core regressions")
                continue
            if path.startswith("MarkViewHostedTests/") and path.endswith(".swift"):
                if not ensure_graph() or path not in src_index["ht_texts"]:
                    return "full", None, [f"cannot prove hosted test isolation for {path}"]
                matched = _collect_tests_from_ht_files({path}, src_index, inventory, manifest_suites, path)
                if not matched:
                    return "full", None, [f"full inventory required by shared or unmapped hosted test {path}"]
                has_substantive_change = True
                extra_tests.update(matched)
                reasons.append(f"{path} selects {len(matched)} affected hosted tests plus core regressions")
                continue
            parts = path.split("/")
            if len(parts) >= 4 and parts[0] == "MarkView" and parts[1] in ("Models", "Views") and path.endswith(".swift"):
                layer, domain = parts[1], parts[2]
                if domain in SHARED_DOMAINS:
                    return "full", None, [f"full inventory required by shared layer {layer}/{domain}: {path}"]
                if not ensure_graph():
                    return "full", None, [f"cannot verify domain dependency graph for {path}"]
                ambig_domains = {d for owners in measured[layer]["ambiguous"].values() for d in owners}
                ambig_domains |= {d for owners in src_index["ambiguous_feature_types"].values() for d in owners}
                if domain in ambig_domains:
                    return "full", None, [f"full inventory required by ambiguous type ownership in {layer}/{domain}"]
                views_consumers = {
                    src for (src, dst) in measured["Views"]["edges"]
                    if dst == domain and src not in SHARED_DOMAINS
                }
                if layer == "Views":
                    if views_consumers or domain in src_index["models_ref_view_domains"]:
                        return "full", None, [f"full inventory required by non-leaf view domain {domain}"]
                else:
                    models_consumers = {
                        src for (src, dst) in measured["Models"]["edges"]
                        if dst == domain and src not in SHARED_DOMAINS
                    }
                    if models_consumers or views_consumers:
                        return "full", None, [f"full inventory required by non-leaf model domain {domain}"]
                seed_ht = {rel for rel, doms in src_index["ht_refs_doms"].items() if domain in doms}
                matched = _collect_tests_from_ht_files(seed_ht, src_index, inventory, manifest_suites, path) if seed_ht else None
                if not matched:
                    return "full", None, [f"cannot map leaf domain {layer}/{domain} to bounded hosted tests"]
                has_substantive_change = True
                extra_tests.update(matched)
                reasons.append(f"{path} (verified leaf {layer}/{domain}) selects {len(matched)} hosted tests plus core regressions")
                continue
        return "full", None, [f"full inventory required by {path}"]

    if not has_substantive_change:
        return "full", None, ["change set contains no classified code or test target; running full inventory"]
    if extra_tests:
        return "scoped", set(REGRESSION) | extra_tests, reasons
    return "focused", set(REGRESSION), reasons


def classify(event, base):
    mode, _, reasons = select_scope(event, base, inventory=None)
    return mode != "full", reasons


def read_inventory(path):
    data = json.loads(path.read_text())
    if data.get("errors") or len(data.get("values", [])) != 1:
        raise ValueError("Xcode enumeration did not return exactly one successful test plan")
    names = {}
    for test in data["values"][0].get("enabledTests", []):
        ident = test["identifier"]
        if not re.fullmatch(rf"{TARGET}/\w+/\w+(?:\(\))?", ident):
            raise ValueError(f"Unexpected XCTest identifier: {ident}")
        key = ident.removeprefix(f"{TARGET}/").removesuffix("()")
        if key in names:
            raise ValueError(f"Duplicate XCTest identifier: {ident}")
        names[key] = ident
    if not REGRESSION <= names.keys():
        raise ValueError(f"Missing required regression tests: {sorted(REGRESSION - names.keys())}")
    return names


def validate_timings(timings):
    if not isinstance(timings, dict) or any(
        not isinstance(key, str) or isinstance(value, bool)
        or not isinstance(value, (int, float)) or not math.isfinite(value) or value < 0
        for key, value in timings.items()
    ):
        raise ValueError("Invalid hosted test timings")
    return timings


def plan(inventory, event, base, timings):
    validate_timings(timings)
    mode, selected, reasons = select_scope(event, base, inventory=inventory)
    # Charge startup once per selector batch per runner, and once per scripted
    # process (including the three-phase Keychain wrappers), calibrated from ARM CI logs.
    startup = {
        "standard": 23,
        "studio": 16,
        "qa-isolated": 45,
        "terminal-host-tests": 11,
        "welcome-screen-tests": 15,
        "theme-web-tests": 5,
        "research-map-web-tests": 11,
        "ui-studio-web-tests": 6,
        "project-ai-choice-tests": 7,
    }
    if mode == "scoped" and selected is not None:
        automatic = {name for name in inventory if name.split("/")[0] not in EXTERNAL}
        full_weight = sum(timings.get(inventory[name], 3.0) for name in automatic)
        selected_weight = sum(timings.get(inventory[name], 3.0) for name in selected if name in automatic)
        if full_weight > 0 and selected_weight > 0.60 * full_weight:
            mode = "full"
            selected = None
            reasons.append(f"scoped selection ({round(selected_weight)}s / {round(full_weight)}s) exceeds 60% threshold; expanding to full inventory")

    deferred, groups = {}, {"standard": [], "studio": [], **{suite: [] for suite in ISOLATED}}
    owners = {entry.split("/")[0] for entries in ISOLATED.values() for entry in entries}
    for name in sorted(inventory):
        cls = name.split("/")[0]
        if cls in EXTERNAL:
            deferred[name] = EXTERNAL[cls]
            continue
        if cls.startswith("Manual"):
            raise ValueError(f"New manual test needs an explicit execution workflow: {name}")
        isolated = [suite for suite, entries in ISOLATED.items() if cls in entries or name in entries]
        if len(isolated) > 1 or (cls in owners and not isolated):
            raise ValueError(f"Isolated test needs exactly one script owner: {name}")
        group = isolated[0] if isolated else "studio" if cls == "UIStudioSessionHostTests" else "standard"
        if mode != "full" and selected is not None and name not in selected:
            deferred[name] = "unchanged hosted inputs, covered by full CI"
            continue
        groups[group].append(name)

    tasks = []
    for group, tests in groups.items():
        if not tests:
            continue
        if group in ISOLATED:
            batches = [tests]
        elif group == "studio" and len(tests) > 1:
            # Pack UIStudioSessionHostTests into ~160s buckets (3 lanes on full runs) so
            # variance in server/auth checks does not stack on one lane while saving 2 launches.
            studio_total = sum(timings.get(inventory[name], 3.0) for name in tests)
            bucket_count = max(1, min(LANES, len(tests), math.ceil(studio_total / 160.0)))
            buckets = [[] for _ in range(bucket_count)]
            bucket_loads = [0.0] * bucket_count
            for name in sorted(tests, key=lambda n: (-timings.get(inventory[n], 3.0), n)):
                idx = min(range(bucket_count), key=lambda i: (bucket_loads[i], i))
                buckets[idx].append(name)
                bucket_loads[idx] += timings.get(inventory[name], 3.0)
            batches = [bucket for bucket in buckets if bucket]
        else:
            batches = [[test] for test in tests]
        for batch in batches:
            weight = sum(timings.get(inventory[name], 3.0) for name in batch)
            if group in ISOLATED:
                weight += startup.get(group, 9)
            tasks.append((weight, group, batch))

    total_task_weight = sum(task[0] for task in tasks)
    if mode == "full":
        active_lanes = LANES
    elif mode == "focused":
        active_lanes = 1
    else:
        active_lanes = max(1, min(LANES, len(tasks), math.ceil(total_task_weight / 140.0)))

    lanes = [{} for _ in range(LANES)]
    loads = [0.0] * LANES
    eligible = range(active_lanes)
    for weight, group, batch in sorted(tasks, key=lambda task: (-task[0], task[1], task[2])):
        cost = [weight + (startup.get(group, 0) if group not in ISOLATED and group not in lane else 0) for lane in lanes]
        index = min(eligible, key=lambda lane: (loads[lane] + cost[lane], lane))
        lanes[index].setdefault(group, []).extend(batch)
        loads[index] += cost[index]

    allocated = [test for lane in lanes for tests in lane.values() for test in tests]
    if Counter(allocated) != Counter(inventory.keys() - deferred.keys()):
        raise ValueError("The lane plan must cover every selected XCTest exactly once")
    if any(not lanes[index] for index in range(active_lanes)):
        raise ValueError("An active hosted lane is empty")
    return {
        "mode": mode,
        "active_lanes": active_lanes,
        "reasons": reasons,
        "deferred": deferred,
        "inventory": inventory,
        "lanes": lanes,
        "estimated_seconds": [round(load) for load in loads],
    }


def summary(planned, path):
    active = planned.get("active_lanes", LANES)
    rows = [f"### Hosted tests · {planned['mode']} ({active}/{LANES} macOS lanes)", ""]
    rows += [f"- {json.dumps(reason, ensure_ascii=False)}" for reason in planned["reasons"]]
    rows += ["", "| Lane | XCTest IDs | Estimated work (s) |", "|---|---:|---:|"]
    for index, lane in enumerate(planned["lanes"]):
        rows.append(f"| {index} | {sum(map(len, lane.values()))} | {planned['estimated_seconds'][index]} |")
    rows += ["", "<details><summary>Deferred test IDs and reasons</summary>", ""]
    rows += [f"- `{name}` · {reason}" for name, reason in planned["deferred"].items()]
    rows += ["", "</details>", ""]
    with path.open("a") as output:
        output.write("\n".join(rows))


def _read_xcresult_outcomes(xcresult_dir):
    bundles = sorted(p for p in Path(xcresult_dir).rglob("*.xcresult") if p.is_dir())
    if not bundles:
        raise ValueError(f"No xcresult bundles found in {xcresult_dir}")
    observed = Counter()
    skipped = []
    unexpected_skips = []

    def walk(nodes, in_target):
        for node in nodes:
            ntype = node.get("nodeType")
            name = node.get("name", "")
            now_in_target = in_target or (ntype == "Unit test bundle" and name == TARGET)
            if now_in_target and ntype == "Test Case":
                ident = node.get("nodeIdentifier", "")
                if not ident or "/" not in ident:
                    raise ValueError(f"Unexpected xcresult test identifier: {node}")
                key = ident.removeprefix(f"{TARGET}/").removesuffix("()")
                result = node.get("result", "")
                if result == "Failed" or result not in {"Passed", "Skipped", "Expected Failure"}:
                    raise ValueError(f"Hosted test failed: {key} ({result})")
                observed[key] += 1
                if result == "Skipped":
                    skipped.append(key)
                    if key not in KNOWN_SKIPS:
                        unexpected_skips.append(key)
            else:
                walk(node.get("children", []), now_in_target)

    for bundle in bundles:
        proc = subprocess.run(
            ["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(bundle)],
            capture_output=True, text=True,
        )
        if proc.returncode != 0:
            raise ValueError(f"xcresulttool failed for {bundle}: {proc.stderr.strip()}")
        data = json.loads(proc.stdout)
        walk(data.get("testNodes", []), False)
    return observed, skipped, unexpected_skips


def verify(lane, text, xcresult_dir=None):
    expected = Counter({name: PHASES.get(name, 1) for tests in lane.values() for name in tests})
    if xcresult_dir is not None:
        if not expected:
            print("Verified 0 XCTest results (unused lane)")
            return
        observed, skipped, unexpected_skips = _read_xcresult_outcomes(xcresult_dir)
    else:
        observed = Counter()
        skipped = []
        unexpected_skips = []
        for cls, method, result in re.findall(
            rf"Test Case '-\[{TARGET}\.(\w+) (\w+)\]' (passed|skipped|failed) \(", text,
        ):
            name = f"{cls}/{method}"
            if result == "failed":
                raise ValueError(f"Hosted test failed: {name}")
            observed[name] += 1
            if result == "skipped":
                skipped.append(name)
                if name not in KNOWN_SKIPS:
                    unexpected_skips.append(name)
    if skipped:
        print("Reported XCTest skips:", ", ".join(skipped))
    if observed != expected or unexpected_skips:
        raise ValueError(
            f"Unexpected XCTest results. Missing: {list((expected - observed).elements())}; "
            f"extra: {list((observed - expected).elements())}; unexpected skips: {unexpected_skips}"
        )
    source = "xcresult" if xcresult_dir is not None else "log"
    print(f"Verified {sum(observed.values())} XCTest results via {source} ({len(skipped)} environment-gated skips)")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    create = commands.add_parser("create")
    create.add_argument("enumeration", type=Path)
    create.add_argument("output", type=Path)
    create.add_argument("--event", required=True)
    create.add_argument("--base", default="")
    create.add_argument("--summary", type=Path, required=True)
    for command in ("run", "verify"):
        lane = commands.add_parser(command)
        lane.add_argument("plan", type=Path)
        lane.add_argument("lane", type=int, choices=range(LANES))
        lane.add_argument("--xcresult-dir", type=Path, default=None)
        if command == "verify":
            lane.add_argument("log", type=Path)
    args = parser.parse_args()
    if args.command == "create":
        scored = json.loads(Path(__file__).with_name("hosted-test-seconds.json").read_text())
        planned = plan(read_inventory(args.enumeration), args.event, args.base, scored)
        args.output.write_text(json.dumps(planned, indent=2) + "\n")
        summary(planned, args.summary)
        return 0
    planned = json.loads(args.plan.read_text())
    lane = planned["lanes"][args.lane]
    if args.command == "verify":
        verify(lane, args.log.read_text(errors="replace"), xcresult_dir=args.xcresult_dir)
        return 0
    if not lane:
        if planned["mode"] == "full":
            raise ValueError("Full mode must execute a selection on every runner")
        print("Focused/scoped change: the regression and affected test selections fit on the other lanes")
    child_env = dict(os.environ)
    if args.xcresult_dir is not None:
        if args.xcresult_dir.exists():
            shutil.rmtree(args.xcresult_dir)
        args.xcresult_dir.mkdir(parents=True, exist_ok=True)
        child_env["MARKVIEW_XCRESULT_DIR"] = str(args.xcresult_dir)
    status = 0
    for group, tests in lane.items():
        print(f"\n--- Hosted selection: {group} ({len(tests)} XCTest IDs) ---", flush=True)
        selectors = [planned["inventory"][test] for test in sorted(tests)]
        result = subprocess.run(["tools/ci/run-hosted-lane.sh", group, *selectors], cwd=ROOT, env=child_env)
        status |= int(result.returncode != 0)
    return status


if __name__ == "__main__":
    try:
        sys.exit(main())
    except ValueError as error:
        sys.exit(str(error))
