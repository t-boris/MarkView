#!/usr/bin/env python3
"""Check the changed app and package sources against the unused-import baseline.

Only the changed files: analyzing the files Xcode recompiled because of them (up to 120) did not fit the CI step
(Boris, 2026-11-27). A change of more than `FILE_LIMIT` files is not analyzed either: CI has to finish within 20 minutes
(Boris, 2026-12-23) and this step within its 10. Measured on the CI runner (2026-12-31, a change of 18 files, 3 workers): 14
files in 612 seconds, 44 seconds a file, so the step ended at its time limit; 10 files take about 7 minutes. The full audit
(`swiftlint-unused-import-ratchet.py --all`) covers the rest."""
import argparse
import os
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
PREFIXES = ("MarkView/", "Packages/MarkViewCore/Sources/")
FILE_LIMIT = 10
BASELINE = ROOT / "tools/lint/swiftlint-unused-import-allowlist.txt"


def parse_arguments():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", required=True)
    parser.add_argument("--compiler-log")
    parser.add_argument("--prepare", action="store_true", help="force changed sources into the next compiler log")
    args = parser.parse_args()
    if not args.prepare and not args.compiler_log:
        parser.error("--compiler-log is required unless --prepare is set")
    return args


def changed_sources(base):
    """App and package Swift files that differ between `base` and HEAD, deleted ones included."""
    valid = subprocess.run(["git", "cat-file", "-e", base + "^{commit}"], cwd=ROOT, capture_output=True)
    if valid.returncode:
        sys.exit(f"Cannot resolve comparison commit {base!r}")
    diff = ["git", "diff", "--no-renames", "--name-only", "-z", base, "HEAD", "--", *PREFIXES]
    result = subprocess.run(diff, cwd=ROOT, capture_output=True, check=True)
    return [p for p in result.stdout.decode().split("\0") if p.endswith(".swift") and p.startswith(PREFIXES)]


def present_sources(changed):
    """The changed files that still exist; a deleted file left in the baseline stops the check."""
    allowed = {line.split(maxsplit=1)[1] for line in BASELINE.read_text().splitlines() if line and not line.startswith("#")}
    deleted = [p for p in changed if not (ROOT / p).is_file() and p in allowed]
    if deleted:
        sys.exit("Remove deleted source files from the unused-import baseline: " + ", ".join(deleted))
    return [p for p in changed if (ROOT / p).is_file()]


def prepare(selected):
    for path in selected:
        os.utime(ROOT / path, None)
    print(f"Prepared {len(selected)} changed app/package Swift files for compilation")
    return 0


def analyze(selected, compiler_log):
    log = pathlib.Path(compiler_log)
    if not log.is_file():
        sys.exit(f"Compiler log does not exist: {log}")
    jobs = max(2, min(4, len(selected), os.cpu_count() or 2))
    print(f"Analyzing {len(selected)} changed app/package Swift files ({jobs} workers)", flush=True)
    ratchet = str(ROOT / "tools/lint/swiftlint-unused-import-ratchet.py")
    return subprocess.call([ratchet, "--jobs", str(jobs), "--compiler-log", str(log), "--files", *selected], cwd=ROOT)


def main():
    args = parse_arguments()
    selected = present_sources(changed_sources(args.base))
    if not selected:
        print("No changed app or package Swift files to analyze")
        return 0
    if len(selected) > FILE_LIMIT:
        print(f"::warning::Unused imports not checked: {len(selected)} changed files, the limit is {FILE_LIMIT}. "
              "Run tools/lint/swiftlint-unused-import-ratchet.py --all.")
        return 0
    if args.prepare:
        return prepare(selected)
    return analyze(selected, args.compiler_log)


if __name__ == "__main__":
    sys.exit(main())
