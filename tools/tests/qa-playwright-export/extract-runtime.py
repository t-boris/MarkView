import re
import sys
from pathlib import Path

swift_path = Path(sys.argv[1])
out_dir = Path(sys.argv[2])
text = swift_path.read_text(encoding="utf-8")
runtime_paths = [swift_path.parent / name for name in ("QARegressionRuntime.swift", "QARegressionRuntime+PNG.swift")]

def extract_raw_multiline(constant: str) -> str:
    anchor = f"static let {constant} = "
    for source in runtime_paths:
        runtime_text = source.read_text(encoding="utf-8")
        start = runtime_text.find(anchor)
        if start == -1:
            continue
        open_marker = '#"""\n'
        open_idx = runtime_text.find(open_marker, start)
        assert open_idx != -1, f"Could not find raw multiline opening of {constant}"
        body_start = open_idx + len(open_marker)
        close_idx = runtime_text.find('\n"""#', body_start)
        assert close_idx != -1, f"Could not find raw multiline closing of {constant}"
        return runtime_text[body_start:close_idx]
    raise AssertionError(f"Could not find {constant} in the runtime sources")

def extract_indented_multiline(func_name: str, declaration: str = "static func {}(") -> str:
    anchor = declaration.format(func_name)
    start = text.find(anchor)
    assert start != -1, f"Could not find {func_name} in {swift_path}"
    open_marker = '"""\n'
    open_idx = text.find(open_marker, start)
    assert open_idx != -1, f"Could not find multiline opening in {func_name}"
    body_start = open_idx + len(open_marker)
    m = re.search(r'\n([ \t]*)"""', text[body_start:])
    assert m is not None, f"Could not find multiline closing in {func_name}"
    indent = m.group(1)
    raw = text[body_start:body_start + m.start()]
    lines = []
    for line in raw.split("\n"):
        if line.startswith(indent):
            lines.append(line[len(indent):])
        elif line.strip() == "":
            lines.append("")
        else:
            lines.append(line)
    return "\n".join(lines)

runtime_js = "\n\n".join(extract_raw_multiline(name) for name in (
    "approvalSource", "setupSource", "pngDecodingSource", "visualComparisonSource"
))
config_js = extract_indented_multiline("renderConfig").replace("\\\\", "\\")
runner_template = "\n\n".join([extract_indented_multiline("renderLocalRunner")] + [
    extract_indented_multiline(name, "static let {} = ") for name in ("localRunnerProcess", "localRunnerMain")
])

runner_js = (
    runner_template
    .replace(r"\(runtimeFileName)", "regression-runtime.mjs")
    .replace(r"\(jsString(configFileName))", '"playwright.config.mjs"')
    .replace(r"\(jsString(cleanTargetURL))", '"https://prod.example.com/checkout"')
    .replace(r"\(jsString(draft.targetKind.rawValue))", '"production"')
    .replace(r"\(changesLiteral)", '[\n  "setup:Seed production verification record",\n  "browserStep:Step 4: Submit checkout",\n]')
    .replace("\\\\", "\\")
)

(out_dir / "regression-runtime.mjs").write_text(runtime_js, encoding="utf-8")
(out_dir / "playwright.config.mjs").write_text(config_js, encoding="utf-8")
(out_dir / "run-local.mjs").write_text(runner_js, encoding="utf-8")
