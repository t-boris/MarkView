"""Command line of capture-recording.sh: package an OTLP/JSON trace into a Code Organism local recording bundle."""
import argparse
import json
import re
import shutil
import sys
import time
import uuid
from pathlib import Path
from typing import Dict, List, Optional, Set

from recording_git import CaptureError, normalize_relpath, resolve_inside_repo, run_git
from recording_source import CaptureInputs, Checkout, LocalEdits, collect_local_edits, path_order, snapshot_id
from recording_spans import UINT_RE, inspect_spans_json

SHA_RE = re.compile(r"^[0-9a-f]{40}([0-9a-f]{24})?$")


def add_recording_options(parser: argparse.ArgumentParser) -> None:
    """The options that describe the recording itself."""
    parser.add_argument("--name", help="Human-readable recording name (defaults to bundle directory name)")
    parser.add_argument("--recording-id", help="Unique recording ID (defaults to generated UUIDv4)")
    start_help = "Recording start timestamp in Unix nanoseconds (elapsed time 0); defaults to earliest span start"
    parser.add_argument("--start-unix-nano", help=start_help)


def parse_args(argv: List[str]) -> argparse.Namespace:
    description = "Package an OTLP/JSON trace into a MarkView Code Organism local recording bundle."
    parser = argparse.ArgumentParser(prog="capture-recording.sh", description=description)
    parser.add_argument("--repo", required=True, help="Path to the Git repository")
    parser.add_argument("--spans", required=True, help="Path to OTLP/JSON spans file")
    parser.add_argument("--out", required=True, help="Output recording bundle directory")
    add_recording_options(parser)
    extra_help = "Additional repo-relative file to capture (repeatable; forces local-edits mode)"
    parser.add_argument("--extra-file", action="append", default=[], help=extra_help)
    force_help = "Write sourceMode='local-edits' and sourceSnapshotId even if working tree is clean"
    parser.add_argument("--force-local-edits", action="store_true", help=force_help)
    parser.add_argument("--overwrite", action="store_true", help="Overwrite an existing recording bundle in --out")
    return parser.parse_args(argv)


def open_checkout(repo: str) -> Checkout:
    repo_arg = Path(repo)
    if not repo_arg.is_dir():
        raise CaptureError(f"--repo is not an existing directory: {repo_arg}")
    root = Path(run_git(repo_arg, ["rev-parse", "--show-toplevel"]).decode("utf-8").strip()).resolve(strict=True)
    commit = run_git(root, ["rev-parse", "--verify", "HEAD"]).decode("utf-8").strip()
    if not SHA_RE.fullmatch(commit):
        raise CaptureError(f"HEAD did not resolve to a valid full Git commit hash: {commit!r}")
    return Checkout(root=root, commit=commit)


def existing_spans_file(spans: str) -> Path:
    spans_path = Path(spans)
    if not spans_path.is_file():
        raise CaptureError(f"--spans file does not exist: {spans_path}")
    return spans_path.resolve(strict=True)


def recording_start(requested: Optional[str], earliest_span_ns: Optional[int]) -> str:
    """--start-unix-nano, else the earliest span start, else now."""
    if requested is None:
        return str(earliest_span_ns if earliest_span_ns is not None else time.time_ns())
    raw_start = requested.strip()
    if not UINT_RE.fullmatch(raw_start):
        raise CaptureError(f"--start-unix-nano must be a non-negative base-10 integer: {requested!r}")
    return raw_start


def check_output(out_dir: Path, overwrite: bool) -> None:
    if out_dir.exists() and not out_dir.is_dir():
        raise CaptureError(f"--out exists and is not a directory: {out_dir}")
    markers = [out_dir / "manifest.json", out_dir / "spans.json", out_dir / "source"]
    if any(p.exists() for p in markers) and not overwrite:
        raise CaptureError(
            f"Output directory already contains recording artifacts ({out_dir}); pass --overwrite to replace."
        )


def extra_file_set(repo_root: Path, raw_files: List[str]) -> Set[str]:
    extra_files: Set[str] = set()
    for raw_extra in raw_files:
        rel = normalize_relpath(raw_extra, allow_dot_prefix=True)
        resolve_inside_repo(repo_root, rel)
        extra_files.add(rel)
    return extra_files


def base_manifest(args: argparse.Namespace, commit: str, start_ns: str) -> Dict[str, object]:
    out_name = Path(args.out).name or "recording"
    name = args.name if args.name is not None and args.name.strip() else out_name
    requested_id = args.recording_id.strip() if args.recording_id else ""
    manifest: Dict[str, object] = {"schemaVersion": 1, "gitCommit": commit}
    manifest["recordingId"] = requested_id or str(uuid.uuid4())
    manifest["name"] = name
    manifest["recordingStartUnixNano"] = start_ns
    return manifest


def prepare_bundle(out_dir: Path, spans: Path, overwrite: bool) -> None:
    """Create the bundle folder, drop an earlier source/ and copy the spans in."""
    out_dir.mkdir(parents=True, exist_ok=True)
    source_dir = out_dir / "source"
    if overwrite and source_dir.exists():
        shutil.rmtree(source_dir)
    out_spans_path = out_dir / "spans.json"
    if spans != out_spans_path.resolve(strict=False):
        shutil.copyfile(spans, out_spans_path)


def write_source(source_dir: Path, captured: Dict[str, bytes]) -> None:
    source_dir.mkdir(parents=True, exist_ok=True)
    for rel in path_order(captured.keys()):
        dest = source_dir / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(captured[rel])


def source_fields(checkout: Checkout, edits: LocalEdits, source_dir: Path, local: bool) -> Dict[str, object]:
    """The manifest's description of the sources; in local-edits mode it also writes source/."""
    if not local:
        return {"sourceMode": "committed", "capturedFiles": [], "deletedFiles": []}
    fields: Dict[str, object] = {"sourceMode": "local-edits"}
    fields["sourceSnapshotId"] = snapshot_id(checkout, edits)
    write_source(source_dir, edits.captured)
    fields["capturedFiles"] = path_order(edits.captured.keys())
    fields["deletedFiles"] = path_order(edits.deleted)
    return fields


def print_summary(out_dir: Path, manifest: Dict[str, object]) -> None:
    git_commit = manifest["gitCommit"]
    summary_snapshot = manifest.get("sourceSnapshotId", f"commit:{git_commit}")
    print(
        f"Captured recording bundle: {out_dir}\n"
        f"  sourceMode: {manifest['sourceMode']}\n"
        f"  gitCommit: {git_commit}\n"
        f"  snapshotId: {summary_snapshot}\n"
        f"  capturedFiles: {len(manifest['capturedFiles'])}, deletedFiles: {len(manifest['deletedFiles'])}"
    )


def main(argv: List[str]) -> int:
    args = parse_args(argv)
    checkout = open_checkout(args.repo)
    spans = existing_spans_file(args.spans)
    start_ns = recording_start(args.start_unix_nano, inspect_spans_json(spans, checkout.commit))

    out_dir = Path(args.out)
    check_output(out_dir, args.overwrite)
    out_resolved = out_dir.resolve(strict=False)
    extra_files = extra_file_set(checkout.root, args.extra_file)
    inputs = CaptureInputs(out=out_resolved, spans=spans, extra_files=extra_files)
    edits = collect_local_edits(checkout, inputs)
    local = bool(edits.captured or edits.deleted or inputs.extra_files or args.force_local_edits)

    manifest = base_manifest(args, checkout.commit, start_ns)
    prepare_bundle(out_dir, spans, args.overwrite)
    manifest.update(source_fields(checkout, edits, out_dir / "source", local))
    manifest_path = out_dir / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")

    print_summary(out_dir, manifest)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except CaptureError as exc:
        print(f"error: {exc}", file=sys.stderr)
        sys.exit(1)
