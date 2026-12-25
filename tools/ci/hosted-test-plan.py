#!/usr/bin/env python3
"""Plan and verify CI's hosted XCTest runs from the exact built product."""

import argparse
from collections import Counter
import json
import math
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
TARGET = "MarkViewHostedTests"
LANES = 5
CORE_PACKAGE = "Packages/MarkViewCore"
CORE_TEST_PATH = f"{CORE_PACKAGE}/Tests/MarkViewCoreTests"
# These entry points run on Linux in pure-tests. They are outside both Xcode targets,
# are invoked as separate Node processes, and are not resources or hosted fixtures.
PURE_ENTRY_POINTS = {
    "tools/tests/code-organism-web-tests.mjs": "code-organism-web-tests",
    "tools/tests/document-files.test.js": "document-files-tests",
    "tools/tests/process-graph-layout-tests.mjs": "process-graph-layout-tests",
    "tools/tests/xray-projections.test.js": "xray-projections",
}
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
    "workflow-editor-layout-tests": ("WorkflowEditorLayoutHostTests",),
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


def classify(event, base):
    if event not in {"pull_request", "push"}:
        return False, [f"{event} requests the full automated inventory"]
    if not re.fullmatch(r"[0-9a-f]{40}", base) or base == "0" * 40:
        return False, ["comparison commit missing or invalid"]
    diff = subprocess.run(
        ["git", "diff", "--no-renames", "--name-status", "-z", base, "HEAD", "--"],
        cwd=ROOT, capture_output=True,
    )
    if diff.returncode:
        return False, ["Git could not establish the change set"]
    fields = diff.stdout.split(b"\0")[:-1]
    if not fields or len(fields) % 2:
        return False, ["Git returned an empty or unrecognized change set"]
    manifest = json.loads((ROOT / "tools/tests/manifest.json").read_text())
    pure_suites = {suite["name"]: suite for suite in manifest["suites"] if suite["tier"] == "pure"}
    other_suite_sources = {
        path for suite in manifest["suites"] if suite["tier"] != "pure" for path in suite["sources"]
    }
    core_sources = None
    reasons = []
    for status, raw_path in zip(fields[::2], fields[1::2]):
        path = raw_path.decode("utf-8", errors="backslashreplace")
        if status != b"M":
            return False, [f"full inventory required by {status.decode(errors='replace')} {path}"]
        if path in PURE_ENTRY_POINTS and path not in other_suite_sources:
            suite = pure_suites.get(PURE_ENTRY_POINTS[path])
            if not suite or (path != suite["script"] and path not in suite["sources"]):
                return False, [f"cannot confirm the pure CI entry point for {path}"]
            reasons.append(f"{path} runs in pure-tests as {suite['name']}")
        elif path.startswith(f"{CORE_TEST_PATH}/") and path.endswith(".swift") and path not in other_suite_sources:
            if core_sources is None:
                core_sources = core_unit_test_sources()
            if path not in core_sources:
                return False, [f"cannot confirm package test target ownership of {path}"]
            reasons.append(f"{path} belongs to the MarkViewCoreTests target run by the build job")
        else:
            return False, [f"full inventory required by {path}"]
    return True, reasons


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
    focused, reasons = classify(event, base)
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
        if focused and name not in REGRESSION:
            deferred[name] = "unchanged hosted inputs, covered by full CI"
            continue
        groups[group].append(name)

    # Charge startup once per selector batch per runner, and once per scripted
    # process (including the three-phase Keychain wrappers), calibrated from ARM CI logs.
    startup = {
        "standard": 22,
        "studio": 16,
        "qa-isolated": 40,
        "terminal-host-tests": 14,
        "welcome-screen-tests": 16,
        "theme-web-tests": 18,
        "workflow-editor-layout-tests": 15,
        "research-map-web-tests": 8,
        "ui-studio-web-tests": 5,
        "project-ai-choice-tests": 4,
    }
    tasks = []
    for group, tests in groups.items():
        if not tests:
            continue
        batches = [tests] if group in ISOLATED else [[test] for test in tests]
        for batch in batches:
            weight = sum(timings.get(inventory[name], 3.0) for name in batch)
            if group in ISOLATED:
                weight += startup.get(group, 9)
            tasks.append((weight, group, batch))

    lanes = [{} for _ in range(LANES)]
    loads = [0.0] * LANES
    # The small focused selection shares one host. Full CI balances all five runners.
    eligible = range(1 if focused else LANES)
    for weight, group, batch in sorted(tasks, key=lambda task: (-task[0], task[1], task[2])):
        cost = [weight + (startup.get(group, 0) if group not in ISOLATED and group not in lane else 0) for lane in lanes]
        index = min(eligible, key=lambda lane: (loads[lane] + cost[lane], lane))
        lanes[index].setdefault(group, []).extend(batch)
        loads[index] += cost[index]

    allocated = [test for lane in lanes for tests in lane.values() for test in tests]
    if Counter(allocated) != Counter(inventory.keys() - deferred.keys()):
        raise ValueError("The lane plan must cover every selected XCTest exactly once")
    if not focused and any(not lane for lane in lanes):
        raise ValueError("A hosted lane is empty")
    return {
        "mode": "focused" if focused else "full",
        "reasons": reasons,
        "deferred": deferred,
        "inventory": inventory,
        "lanes": lanes,
        "estimated_seconds": [round(load) for load in loads],
    }


def summary(planned, path):
    rows = [f"### Hosted tests · {planned['mode']}", ""]
    rows += [f"- {json.dumps(reason, ensure_ascii=False)}" for reason in planned["reasons"]]
    rows += ["", "| Lane | XCTest IDs | Estimated work (s) |", "|---|---:|---:|"]
    for index, lane in enumerate(planned["lanes"]):
        rows.append(f"| {index} | {sum(map(len, lane.values()))} | {planned['estimated_seconds'][index]} |")
    rows += ["", "<details><summary>Deferred test IDs and reasons</summary>", ""]
    rows += [f"- `{name}` · {reason}" for name, reason in planned["deferred"].items()]
    rows += ["", "</details>", ""]
    with path.open("a") as output:
        output.write("\n".join(rows))


def verify(lane, text):
    expected = Counter({name: PHASES.get(name, 1) for tests in lane.values() for name in tests})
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
    print(f"Verified {sum(observed.values())} XCTest results ({len(skipped)} environment-gated skips)")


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
        verify(lane, args.log.read_text(errors="replace"))
        return 0
    if not lane:
        if planned["mode"] != "focused":
            raise ValueError("Full mode must execute a selection on every runner")
        print("Focused change: the regression and affected test selections fit on the other lanes")
    status = 0
    for group, tests in lane.items():
        print(f"\n--- Hosted selection: {group} ({len(tests)} XCTest IDs) ---", flush=True)
        selectors = [planned["inventory"][test] for test in sorted(tests)]
        result = subprocess.run(["tools/ci/run-hosted-lane.sh", group, *selectors], cwd=ROOT)
        status |= int(result.returncode != 0)
    return status


if __name__ == "__main__":
    try:
        sys.exit(main())
    except ValueError as error:
        sys.exit(str(error))
