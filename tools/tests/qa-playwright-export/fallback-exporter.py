import json
import re
import shutil
import sys
from dataclasses import dataclass
from pathlib import Path

repo_root = Path(sys.argv[1])
out_root = Path(sys.argv[2])
port = sys.argv[3]
work_dir = Path(sys.argv[4])

swift_src = (repo_root / "MarkView/Models/QA/QARegressionExporter+Runner.swift").read_text(encoding="utf-8")

def extract_raw_multiline(constant: str) -> str:
    anchor = f"static let {constant} = "
    for name in ("QARegressionRuntime.swift", "QARegressionRuntime+PNG.swift"):
        runtime_text = (repo_root / "MarkView/Models/QA" / name).read_text(encoding="utf-8")
        start = runtime_text.find(anchor)
        if start == -1:
            continue
        open_marker = '#"""\n'
        open_idx = runtime_text.find(open_marker, start)
        assert open_idx != -1, f"missing raw open in {constant}"
        body_start = open_idx + len(open_marker)
        close_idx = runtime_text.find('\n"""#', body_start)
        assert close_idx != -1, f"missing raw close in {constant}"
        return runtime_text[body_start:close_idx]
    raise AssertionError(f"missing {constant}")

def extract_indented_multiline(func_name: str, declaration: str = "static func {}(") -> str:
    anchor = declaration.format(func_name)
    start = swift_src.find(anchor)
    assert start != -1, f"missing {func_name}"
    open_marker = '"""\n'
    open_idx = swift_src.find(open_marker, start)
    assert open_idx != -1, f"missing open in {func_name}"
    body_start = open_idx + len(open_marker)
    m = re.search(r'\n([ \t]*)"""', swift_src[body_start:])
    assert m is not None, f"missing close in {func_name}"
    indent = m.group(1)
    raw = swift_src[body_start:body_start + m.start()]
    lines = []
    for line in raw.split("\n"):
        if line.startswith(indent):
            lines.append(line[len(indent):])
        elif line.strip() == "":
            lines.append("")
        else:
            lines.append(line)
    return "\n".join(lines)

def js_str(s: str) -> str:
    return json.dumps(s, ensure_ascii=False)

runtime_js = "\n\n".join(extract_raw_multiline(name) for name in (
    "approvalSource", "setupSource", "pngDecodingSource", "visualComparisonSource"
))
config_js = extract_indented_multiline("renderConfig").replace("\\\\", "\\")
runner_tpl = "\n\n".join([extract_indented_multiline("renderLocalRunner")] + [
    extract_indented_multiline(name, "static let {} = ") for name in ("localRunnerProcess", "localRunnerMain")
])

def render_runner(base_url: str, target_kind: str, changes: list[str]) -> str:
    if not changes:
        changes_lit = "[]"
    else:
        items = "\n".join(f"  {js_str(c)}," for c in changes)
        changes_lit = f"[\n{items}\n]"
    return (
        runner_tpl
        .replace(r"\(runtimeFileName)", "regression-runtime.mjs")
        .replace(r"\(jsString(configFileName))", '"playwright.config.mjs"')
        .replace(r"\(jsString(cleanTargetURL))", js_str(base_url))
        .replace(r"\(jsString(draft.targetKind.rawValue))", js_str(target_kind))
        .replace(r"\(changesLiteral)", changes_lit)
        .replace("\\\\", "\\")
    )

@dataclass
class Target:
    """What the bundle's local runner replays against."""
    base_url: str
    kind: str
    changes: list[str]

@dataclass
class Bundle:
    """The files of one exported bundle that differ from the other bundles'."""
    subdir: str
    spec_name: str
    spec_src: str
    readme: str
    ref_png: Path | None = None

def write_bundle(bundle: Bundle, target: Target):
    d = out_root / bundle.subdir
    d.mkdir(parents=True, exist_ok=True)
    (d / bundle.spec_name).write_text(bundle.spec_src, encoding="utf-8")
    (d / "regression-runtime.mjs").write_text(runtime_js, encoding="utf-8")
    (d / "playwright.config.mjs").write_text(config_js, encoding="utf-8")
    (d / "run-local.mjs").write_text(render_runner(target.base_url, target.kind, target.changes), encoding="utf-8")
    (d / "README.md").write_text(bundle.readme, encoding="utf-8")
    if bundle.ref_png is not None:
        shutil.copyfile(bundle.ref_png, d / "reference.png")

seed_editor_cmd = f"node {work_dir}/seed-editor.mjs"
seed_prod_cmd = f"node {work_dir}/seed-prod.mjs"

# Bundle 1: Behavioral + external setup + env-var secret + linked bug
b1_url = f"http://127.0.0.1:{port}/buggy/editor"
b1_spec = f"""// MarkView QA Regression Test
// Finding: F-BEH-01 — Save button displays typo Save darft (defect, severity: high)
// Scenario: Editor save flow (editor-save)
// Branch: open>submit>verify
// QA Run: run-e2e-beh
// Linked Bug: BUG-496 (docs/bugs/BUG-496.md)
// Target Environment: Local (local)
// Required Setup: Maintained by: project team

import {{ test, expect }} from '@playwright/test';
import {{ assertProductionApproval, computeChangesHash, expectVisualRegionMatch, requiredEnv, runRequiredSetup }} from './regression-runtime.mjs';

test.use({{
  viewport: {{ width: 1280, height: 800 }},
  deviceScaleFactor: 1,
  colorScheme: "light",
  reducedMotion: "reduce",
  locale: "en-US",
  timezoneId: "UTC",
}});

test("F-BEH-01: Save button displays typo Save darft", async ({{ page }}, testInfo) => {{
  testInfo.annotations.push(
    {{ type: 'qa-finding', description: "F-BEH-01" }},
    {{ type: 'qa-run', description: "run-e2e-beh" }},
    {{ type: 'qa-scenario', description: "editor-save" }},
    {{ type: 'qa-branch', description: "open>submit>verify" }},
    {{ type: 'bug', description: "BUG-496" }},
    {{ type: 'bug-path', description: "docs/bugs/BUG-496.md" }}
  );

  const baseURL = process.env.QA_BASE_URL || {js_str(b1_url)};
  const targetKind = (process.env.QA_TARGET_ENV || "local").toLowerCase();
  const intendedChanges = [];
  const intendedChangesHash = computeChangesHash(baseURL, intendedChanges);
  testInfo.annotations.push({{ type: 'qa-changes-hash', description: intendedChangesHash }});

  await test.step("Required setup (Maintained by: project team)", async () => {{
    runRequiredSetup({{
      command: {js_str(seed_editor_cmd)},
      workingDirectory: ".",
      maintainer: "Project team",
      baseURL,
    }});
  }});

  await test.step("Step 1: Open editor", async () => {{
    await page.goto(new URL('', baseURL).toString());
  }});

  await test.step("Step 2: Enter editor token", async () => {{
    await page.getByTestId("editor-token").fill(requiredEnv("QA_EDITOR_TOKEN"));
  }});

  await test.step("Step 3: Enter draft title", async () => {{
    await page.getByTestId("draft-title").fill("Release notes");
  }});

  await test.step("Step 4: Click Apply changes", async () => {{
    await page.getByRole("button", {{ name: "Apply changes", exact: true }}).click();
  }});

  await test.step("Expected result: testId \\"save-label\\" (unique) has text \\"Save draft\\"", async () => {{
    await expect(page.getByTestId("save-label")).toHaveText("Save draft");
  }});
}});
"""
b1_readme = f"""# Regression Test: Save button displays typo Save darft

- **Finding:** `F-BEH-01`
- **Linked Bug:** `BUG-496` ([`docs/bugs/BUG-496.md`](docs/bugs/BUG-496.md))
- **Maintained by:** Project team
- **Run Locally:** `npx playwright test --config=playwright.config.mjs`
- **Run in CI:** `CI=true npx playwright test --config=playwright.config.mjs`
"""
write_bundle(Bundle("behavioral-setup", "save-label-typo.spec.mjs", b1_spec, b1_readme), Target(b1_url, "local", []))

# Bundle 2: Visual regional screenshot match
b2_url = f"http://127.0.0.1:{port}/buggy/visual"
b2_spec = f"""// MarkView QA Regression Test
// Finding: F-VIS-01 — Heading banner clips on right edge (layout, severity: high)
// Scenario: Heading visual check (heading-visual)
// Branch: open>verify
// QA Run: run-e2e-vis
// Linked Bug: BUG-497 (docs/bugs/BUG-497.md)
// Target Environment: Local (local)

import {{ test, expect }} from '@playwright/test';
import {{ assertProductionApproval, computeChangesHash, expectVisualRegionMatch, requiredEnv, runRequiredSetup }} from './regression-runtime.mjs';

test.use({{
  viewport: {{ width: 1280, height: 800 }},
  deviceScaleFactor: 1,
  colorScheme: "light",
  reducedMotion: "reduce",
  locale: "en-US",
  timezoneId: "UTC",
}});

test("F-VIS-01: Heading banner clips on right edge", async ({{ page }}, testInfo) => {{
  testInfo.annotations.push(
    {{ type: 'qa-finding', description: "F-VIS-01" }},
    {{ type: 'qa-run', description: "run-e2e-vis" }},
    {{ type: 'qa-scenario', description: "heading-visual" }},
    {{ type: 'qa-branch', description: "open>verify" }},
    {{ type: 'bug', description: "BUG-497" }},
    {{ type: 'bug-path', description: "docs/bugs/BUG-497.md" }}
  );

  const baseURL = process.env.QA_BASE_URL || {js_str(b2_url)};
  const targetKind = (process.env.QA_TARGET_ENV || "local").toLowerCase();
  const intendedChanges = [];
  const intendedChangesHash = computeChangesHash(baseURL, intendedChanges);
  testInfo.annotations.push({{ type: 'qa-changes-hash', description: intendedChangesHash }});

  await test.step("Step 1: Open visual fixture", async () => {{
    await page.goto(new URL('', baseURL).toString());
  }});

  await test.step("Expected result: Visual match against reference.png (Element: testId \\"heading-banner\\" (unique), max diff ratio 0.020)", async () => {{
    await expectVisualRegionMatch(page, testInfo, {{
      referencePath: new URL("./reference.png", import.meta.url),
      region: {{ kind: 'element', locator: page.getByTestId("heading-banner") }},
      rendering: {{
        viewport: {{ width: 1280, height: 800 }},
        deviceScaleFactor: 1,
        colorScheme: "light",
        reducedMotion: "reduce",
        animations: "disabled",
        locale: "en-US",
        timezoneId: "UTC",
      }},
      tolerance: {{
        maxDiffPixelRatio: 0.02,
        maxDiffPixels: null,
        threshold: 0.2,
      }},
    }});
  }});
}});
"""
b2_readme = "# Visual Regression Test (F-VIS-01 / BUG-497)\n"
b2_reference = repo_root / "Tests/Fixtures/qa-regression/expected-heading.png"
write_bundle(
    Bundle("visual-heading", "heading-banner-visual.spec.mjs", b2_spec, b2_readme, ref_png=b2_reference),
    Target(b2_url, "local", []),
)

# Bundle 3: Production replay — mutating setup + browser write
b3_url = f"http://127.0.0.1:{port}/prod-setup"
b3_changes = [
    "setup:Seed production verification record",
    "browserStep:Step 2: Submit production change",
]
b3_spec = f"""// MarkView QA Regression Test
// Finding: F-PROD-SETUP — Production setup and submit flow (defect, severity: high)
// Scenario: Production setup flow (prod-setup)
// Branch: open>submit>verify
// QA Run: run-e2e-prod-setup
// Linked Bug: BUG-498 (docs/bugs/BUG-498.md)
// Target Environment: Production (production)
// Required Setup: Maintained by: project team

import {{ test, expect }} from '@playwright/test';
import {{ assertProductionApproval, computeChangesHash, expectVisualRegionMatch, requiredEnv, runRequiredSetup }} from './regression-runtime.mjs';

test.use({{
  viewport: {{ width: 1280, height: 800 }},
  deviceScaleFactor: 1,
  colorScheme: "light",
  reducedMotion: "reduce",
  locale: "en-US",
  timezoneId: "UTC",
}});

test("F-PROD-SETUP: Production setup and submit flow", async ({{ page }}, testInfo) => {{
  testInfo.annotations.push(
    {{ type: 'qa-finding', description: "F-PROD-SETUP" }},
    {{ type: 'qa-run', description: "run-e2e-prod-setup" }},
    {{ type: 'qa-scenario', description: "prod-setup" }},
    {{ type: 'qa-branch', description: "open>submit>verify" }},
    {{ type: 'bug', description: "BUG-498" }},
    {{ type: 'bug-path', description: "docs/bugs/BUG-498.md" }}
  );

  const baseURL = process.env.QA_BASE_URL || {js_str(b3_url)};
  const targetKind = (process.env.QA_TARGET_ENV || "production").toLowerCase();
  const intendedChanges = [
    "setup:Seed production verification record",
    "browserStep:Step 2: Submit production change",
  ];
  const intendedChangesHash = computeChangesHash(baseURL, intendedChanges);
  testInfo.annotations.push({{ type: 'qa-changes-hash', description: intendedChangesHash }});

  await test.step("Required setup (Maintained by: project team)", async () => {{
    assertProductionApproval({{ target: baseURL, targetKind, intendedChanges, phase: 'setup' }});
    runRequiredSetup({{
      command: {js_str(seed_prod_cmd)},
      workingDirectory: ".",
      maintainer: "Project team",
      baseURL,
    }});
  }});

  await test.step("Step 1: Open production page", async () => {{
    await page.goto(new URL('', baseURL).toString());
  }});

  await test.step("Step 2: Submit production change", async () => {{
    assertProductionApproval({{ target: baseURL, targetKind, intendedChanges, phase: 'browser-write' }});
    await page.getByTestId("prod-submit").click();
  }});

  await test.step("Expected result: testId \\"prod-status\\" (unique) has text \\"Written (setup+browser)\\"", async () => {{
    await expect(page.getByTestId("prod-status")).toHaveText("Written (setup+browser)");
  }});
}});
"""
write_bundle(Bundle("prod-setup-write", "prod-setup-change.spec.mjs", b3_spec, "# Prod Setup (F-PROD-SETUP)\n"), Target(b3_url, "production", b3_changes))

# Bundle 4: Production replay — browser-only write
b4_url = f"http://127.0.0.1:{port}/prod-browser"
b4_changes = ["browserStep:Step 2: Save production setting"]
b4_spec = f"""// MarkView QA Regression Test
// Finding: F-PROD-BROWSER — Production browser-only write flow (defect, severity: high)
// Scenario: Production browser flow (prod-browser)
// Branch: open>submit>verify
// QA Run: run-e2e-prod-browser
// Linked Bug: BUG-499 (docs/bugs/BUG-499.md)
// Target Environment: Production (production)

import {{ test, expect }} from '@playwright/test';
import {{ assertProductionApproval, computeChangesHash, expectVisualRegionMatch, requiredEnv, runRequiredSetup }} from './regression-runtime.mjs';

test.use({{
  viewport: {{ width: 1280, height: 800 }},
  deviceScaleFactor: 1,
  colorScheme: "light",
  reducedMotion: "reduce",
  locale: "en-US",
  timezoneId: "UTC",
}});

test("F-PROD-BROWSER: Production browser-only write flow", async ({{ page }}, testInfo) => {{
  testInfo.annotations.push(
    {{ type: 'qa-finding', description: "F-PROD-BROWSER" }},
    {{ type: 'qa-run', description: "run-e2e-prod-browser" }},
    {{ type: 'qa-scenario', description: "prod-browser" }},
    {{ type: 'qa-branch', description: "open>submit>verify" }},
    {{ type: 'bug', description: "BUG-499" }},
    {{ type: 'bug-path', description: "docs/bugs/BUG-499.md" }}
  );

  const baseURL = process.env.QA_BASE_URL || {js_str(b4_url)};
  const targetKind = (process.env.QA_TARGET_ENV || "production").toLowerCase();
  const intendedChanges = [
    "browserStep:Step 2: Save production setting",
  ];
  const intendedChangesHash = computeChangesHash(baseURL, intendedChanges);
  testInfo.annotations.push({{ type: 'qa-changes-hash', description: intendedChangesHash }});

  await test.step("Step 1: Open production settings", async () => {{
    await page.goto(new URL('', baseURL).toString());
  }});

  await test.step("Step 2: Save production setting", async () => {{
    assertProductionApproval({{ target: baseURL, targetKind, intendedChanges, phase: 'browser-write' }});
    await page.getByTestId("prod-write-btn").click();
  }});

  await test.step("Expected result: testId \\"write-result\\" (unique) has text \\"Saved in production\\"", async () => {{
    await expect(page.getByTestId("write-result")).toHaveText("Saved in production");
  }});
}});
"""
write_bundle(Bundle("prod-browser-write", "prod-browser-change.spec.mjs", b4_spec, "# Prod Browser (F-PROD-BROWSER)\n"), Target(b4_url, "production", b4_changes))
