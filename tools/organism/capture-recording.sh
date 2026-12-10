#!/usr/bin/env bash
# Package an OpenTelemetry OTLP/JSON trace into a MarkView Code Organism local recording bundle.
#
# Usage:
#   tools/organism/capture-recording.sh \
#     --repo <repo> \
#     --spans <spans.json> \
#     --out <bundle-dir> \
#     [--name <label>] \
#     [--recording-id <id>] \
#     [--start-unix-nano <ns>] \
#     [--extra-file <relpath> ...] \
#     [--force-local-edits] \
#     [--overwrite]
#
# Produces a bundle conforming to MarkView Code Organism Local Recording Bundle Contract v1
# (docs/architecture/code-organism-profile.md):
#   - manifest.json (schemaVersion: 1, gitCommit, recordingStartUnixNano, sourceMode, ...)
#   - spans.json    (copied OTLP/JSON ExportTraceServiceRequest)
#   - source/       (when sourceMode == "local-edits": exact modified & untracked files)
set -euo pipefail

exec python3 - "$@" <<'PY'
import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
import uuid
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Set, Tuple

SHA_RE = re.compile(r"^[0-9a-f]{40}([0-9a-f]{24})?$")
UINT_RE = re.compile(r"^[0-9]+$")


class CaptureError(RuntimeError):
    pass


def run_git(repo: Path, args: List[str], binary: bool = False) -> bytes:
    proc = subprocess.run(
        ["git", "-C", str(repo), *args],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        raise CaptureError(f"git {' '.join(args)} failed: {err}")
    return proc.stdout if binary else proc.stdout


def normalize_relpath(raw: str, *, allow_dot_prefix: bool = False) -> str:
    if "\x00" in raw:
        raise CaptureError(f"Invalid path containing NUL byte: {raw!r}")
    p = raw.replace("\\", "/") if os.sep == "\\" else raw
    if allow_dot_prefix:
        while p.startswith("./"):
            p = p[2:]
    if not p or p.startswith("/") or p.endswith("/"):
        raise CaptureError(f"Path must be a clean repository-relative file path: {raw!r}")
    parts = p.split("/")
    for seg in parts:
        if seg in ("", ".", ".."):
            raise CaptureError(f"Path contains disallowed segment: {raw!r}")
    if parts[0] == ".git":
        raise CaptureError(f"Path must not target .git metadata: {raw!r}")
    return "/".join(parts)


def is_within(child: Path, parent: Path) -> bool:
    try:
        child.relative_to(parent)
        return True
    except ValueError:
        return False


def resolve_inside_repo(repo_root: Path, relpath: str) -> Path:
    candidate = repo_root / relpath
    if not os.path.lexists(candidate):
        raise CaptureError(f"File does not exist in repository: {relpath}")
    resolved = candidate.resolve(strict=True)
    if not is_within(resolved, repo_root):
        raise CaptureError(f"File resolves outside repository root: {relpath}")
    if resolved.is_dir():
        raise CaptureError(f"Expected file, found directory: {relpath}")
    return resolved


def parse_otlp_int(val: object) -> Optional[int]:
    if isinstance(val, bool):
        return None
    if isinstance(val, int):
        return val
    if isinstance(val, str) and UINT_RE.fullmatch(val.strip()):
        return int(val.strip())
    return None


def inspect_spans_json(spans_path: Path, git_commit: str) -> Optional[int]:
    try:
        raw = spans_path.read_text(encoding="utf-8")
        payload = json.loads(raw)
    except Exception as exc:
        raise CaptureError(f"Failed to read/parse spans JSON {spans_path}: {exc}") from exc

    if not isinstance(payload, dict):
        raise CaptureError("spans.json must be a JSON object (OTLP ExportTraceServiceRequest)")

    resource_spans = payload.get("resourceSpans", [])
    if resource_spans is None:
        resource_spans = []
    if not isinstance(resource_spans, list):
        raise CaptureError("spans.json field 'resourceSpans' must be an array")

    earliest_ns: Optional[int] = None
    for rs in resource_spans:
        if not isinstance(rs, dict):
            continue
        resource = rs.get("resource")
        if isinstance(resource, dict):
            attrs = resource.get("attributes") or []
            if isinstance(attrs, list):
                for attr in attrs:
                    if not isinstance(attr, dict):
                        continue
                    key = attr.get("key")
                    if key in ("markview.git.commit", "vcs.revision.id"):
                        val = attr.get("value")
                        if isinstance(val, dict):
                            sval = val.get("stringValue")
                            if isinstance(sval, str) and sval.strip():
                                if sval.strip() != git_commit:
                                    raise CaptureError(
                                        f"Revision conflict: spans.json resource attribute "
                                        f"{key}={sval.strip()!r} does not match HEAD {git_commit!r}"
                                    )

        scope_spans = rs.get("scopeSpans") or []
        if not isinstance(scope_spans, list):
            continue
        for ss in scope_spans:
            if not isinstance(ss, dict):
                continue
            spans = ss.get("spans") or []
            if not isinstance(spans, list):
                continue
            for span in spans:
                if not isinstance(span, dict):
                    continue
                ts = parse_otlp_int(span.get("startTimeUnixNano"))
                if ts is not None and ts > 0:
                    if earliest_ns is None or ts < earliest_ns:
                        earliest_ns = ts

    return earliest_ns


def list_base_blobs(repo_root: Path, git_commit: str) -> Dict[str, str]:
    """Return {relpath: oid} for every blob entry in git_commit."""
    out = run_git(repo_root, ["ls-tree", "-r", "-z", "--full-tree", git_commit], binary=True)
    blobs: Dict[str, str] = {}
    for entry in out.split(b"\x00"):
        if not entry:
            continue
        tab_idx = entry.find(b"\t")
        if tab_idx < 0:
            raise CaptureError(f"Unexpected git ls-tree entry: {entry!r}")
        meta = entry[:tab_idx].decode("ascii").split(" ")
        if len(meta) != 3:
            raise CaptureError(f"Unexpected git ls-tree metadata: {meta!r}")
        _mode, obj_type, oid = meta
        if obj_type != "blob":
            continue
        relpath = normalize_relpath(entry[tab_idx + 1 :].decode("utf-8"))
        blobs[relpath] = oid
    return blobs


def read_git_blobs(repo_root: Path, oids: Iterable[str]) -> Dict[str, bytes]:
    """Fetch multiple git blob objects in one streaming git cat-file --batch process."""
    unique_oids = list(dict.fromkeys(oids))
    if not unique_oids:
        return {}

    proc = subprocess.Popen(
        ["git", "-C", str(repo_root), "cat-file", "--batch"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    assert proc.stdin is not None and proc.stdout is not None and proc.stderr is not None

    write_error: List[BaseException] = []

    def feed_stdin() -> None:
        try:
            for oid in unique_oids:
                proc.stdin.write((oid + "\n").encode("ascii"))
            proc.stdin.flush()
        except BaseException as exc:  # pragma: no cover
            write_error.append(exc)
        finally:
            try:
                proc.stdin.close()
            except Exception:
                pass

    feeder = threading.Thread(target=feed_stdin, daemon=True)
    feeder.start()

    result: Dict[str, bytes] = {}
    try:
        for expected_oid in unique_oids:
            header = proc.stdout.readline()
            if not header:
                raise CaptureError(f"Unexpected EOF from git cat-file --batch for {expected_oid}")
            header_text = header.decode("ascii").rstrip("\r\n")
            parts = header_text.split(" ")
            if len(parts) < 3 or parts[1] != "blob":
                raise CaptureError(f"Failed to read git blob {expected_oid}: {header_text}")
            size = int(parts[2])
            data = proc.stdout.read(size)
            if len(data) != size:
                raise CaptureError(
                    f"Short read for git blob {expected_oid}: expected {size}, got {len(data)}"
                )
            nl = proc.stdout.read(1)
            if nl != b"\n":
                raise CaptureError(f"Malformed delimiter after git blob {expected_oid}")
            result[parts[0]] = data
    finally:
        feeder.join()
        stderr_data = proc.stderr.read()
        rc = proc.wait()

    if write_error:
        raise CaptureError(f"Failed writing to git cat-file --batch: {write_error[0]}")
    if rc != 0:
        raise CaptureError(
            f"git cat-file --batch exited {rc}: {stderr_data.decode('utf-8', errors='replace').strip()}"
        )
    return result


def parse_diff_raw_paths(repo_root: Path, git_commit: str) -> Set[str]:
    """Return all paths differing between git_commit and the working tree."""
    out = run_git(repo_root, ["diff", "--raw", "--no-renames", "-z", git_commit], binary=True)
    paths: Set[str] = set()
    tokens = out.split(b"\x00")
    i = 0
    while i < len(tokens):
        tok = tokens[i]
        if not tok:
            i += 1
            continue
        if tok.startswith(b":"):
            # Standard diff --raw -z record: ":<oldmode> <newmode> <oldsha> <newsha> <status>"\0"<path>"\0
            if i + 1 >= len(tokens):
                raise CaptureError("Malformed git diff --raw -z output")
            relpath = normalize_relpath(tokens[i + 1].decode("utf-8"))
            paths.add(relpath)
            i += 2
        else:
            raise CaptureError(f"Unexpected git diff --raw -z token: {tok!r}")
    return paths


def list_untracked_files(repo_root: Path) -> Set[str]:
    out = run_git(
        repo_root,
        ["ls-files", "--others", "--exclude-standard", "-z"],
        binary=True,
    )
    paths: Set[str] = set()
    for entry in out.split(b"\x00"):
        if not entry:
            continue
        paths.add(normalize_relpath(entry.decode("utf-8")))
    return paths


def compute_canonical_digest(effective_files: Dict[str, bytes]) -> str:
    """Compute canonical SHA-256 over sorted path\\0len\\0bytes (matching OrganismSnapshotIdentity.computeCanonicalDigest)."""
    hasher = hashlib.sha256()
    for relpath in sorted(effective_files.keys(), key=lambda p: p.encode("utf-8")):
        data = effective_files[relpath]
        hasher.update(relpath.encode("utf-8"))
        hasher.update(b"\x00")
        hasher.update(str(len(data)).encode("ascii"))
        hasher.update(b"\x00")
        hasher.update(data)
    return hasher.hexdigest()


def parse_args(argv: List[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="capture-recording.sh",
        description="Package an OTLP/JSON trace into a MarkView Code Organism local recording bundle.",
    )
    parser.add_argument("--repo", required=True, help="Path to the Git repository")
    parser.add_argument("--spans", required=True, help="Path to OTLP/JSON spans file")
    parser.add_argument("--out", required=True, help="Output recording bundle directory")
    parser.add_argument("--name", help="Human-readable recording name (defaults to bundle directory name)")
    parser.add_argument("--recording-id", help="Unique recording ID (defaults to generated UUIDv4)")
    parser.add_argument(
        "--start-unix-nano",
        help="Recording start timestamp in Unix nanoseconds (elapsed time 0); defaults to earliest span start",
    )
    parser.add_argument(
        "--extra-file",
        action="append",
        default=[],
        help="Additional repo-relative file to capture (repeatable; forces local-edits mode)",
    )
    parser.add_argument(
        "--force-local-edits",
        action="store_true",
        help="Write sourceMode='local-edits' and sourceSnapshotId even if working tree is clean",
    )
    parser.add_argument(
        "--overwrite",
        action="store_true",
        help="Overwrite an existing recording bundle in --out",
    )
    return parser.parse_args(argv)


def main(argv: List[str]) -> int:
    args = parse_args(argv)

    repo_arg = Path(args.repo)
    if not repo_arg.is_dir():
        raise CaptureError(f"--repo is not an existing directory: {repo_arg}")

    repo_root = Path(
        run_git(repo_arg, ["rev-parse", "--show-toplevel"]).decode("utf-8").strip()
    ).resolve(strict=True)

    git_commit = run_git(repo_root, ["rev-parse", "--verify", "HEAD"]).decode("utf-8").strip()
    if not SHA_RE.fullmatch(git_commit):
        raise CaptureError(f"HEAD did not resolve to a valid full Git commit hash: {git_commit!r}")

    spans_path = Path(args.spans)
    if not spans_path.is_file():
        raise CaptureError(f"--spans file does not exist: {spans_path}")
    spans_real = spans_path.resolve(strict=True)

    earliest_span_ns = inspect_spans_json(spans_real, git_commit)

    if args.start_unix_nano is not None:
        raw_start = args.start_unix_nano.strip()
        if not UINT_RE.fullmatch(raw_start):
            raise CaptureError(
                f"--start-unix-nano must be a non-negative base-10 integer: {args.start_unix_nano!r}"
            )
        recording_start_ns = raw_start
    elif earliest_span_ns is not None:
        recording_start_ns = str(earliest_span_ns)
    else:
        recording_start_ns = str(time.time_ns())

    out_dir = Path(args.out)
    if out_dir.exists() and not out_dir.is_dir():
        raise CaptureError(f"--out exists and is not a directory: {out_dir}")
    out_resolved = out_dir.resolve(strict=False)

    existing_markers = [out_dir / "manifest.json", out_dir / "spans.json", out_dir / "source"]
    if any(p.exists() for p in existing_markers) and not args.overwrite:
        raise CaptureError(
            f"Output directory already contains recording artifacts ({out_dir}); pass --overwrite to replace."
        )

    extra_files_set: Set[str] = set()
    for raw_extra in args.extra_file:
        rel = normalize_relpath(raw_extra, allow_dot_prefix=True)
        resolve_inside_repo(repo_root, rel)
        extra_files_set.add(rel)

    base_blobs = list_base_blobs(repo_root, git_commit)
    diff_paths = parse_diff_raw_paths(repo_root, git_commit)
    untracked_paths = list_untracked_files(repo_root)

    # Filter out output bundle artifacts and untracked input spans.json if placed inside the repo.
    filtered_untracked: Set[str] = set()
    for rel in untracked_paths:
        if rel in extra_files_set:
            filtered_untracked.add(rel)
            continue
        candidate = (repo_root / rel).resolve(strict=False)
        if is_within(candidate, out_resolved):
            continue
        if candidate == spans_real:
            continue
        filtered_untracked.add(rel)

    candidate_paths = diff_paths | filtered_untracked | extra_files_set

    # Inspect candidate paths against disk and base blobs.
    base_oids_to_check = [
        base_blobs[p]
        for p in candidate_paths
        if p in base_blobs and p not in extra_files_set and os.path.lexists(repo_root / p)
    ]
    checked_base_bytes = read_git_blobs(repo_root, base_oids_to_check)

    captured_map: Dict[str, bytes] = {}
    deleted_set: Set[str] = set()

    for rel in sorted(candidate_paths, key=lambda p: p.encode("utf-8")):
        disk_path = repo_root / rel
        if not os.path.lexists(disk_path):
            if rel in base_blobs:
                deleted_set.add(rel)
            continue
        if disk_path.is_dir() and not disk_path.is_symlink():
            if rel in base_blobs:
                deleted_set.add(rel)
            continue
        resolved = resolve_inside_repo(repo_root, rel)
        data = resolved.read_bytes()
        if rel in extra_files_set or rel not in base_blobs:
            captured_map[rel] = data
        else:
            base_bytes = checked_base_bytes[base_blobs[rel]]
            if data != base_bytes:
                captured_map[rel] = data

    has_local_edits = bool(captured_map) or bool(deleted_set) or bool(extra_files_set) or args.force_local_edits

    recording_name = args.name if args.name is not None and args.name.strip() else (out_dir.name or "recording")
    recording_id = args.recording_id.strip() if args.recording_id and args.recording_id.strip() else str(uuid.uuid4())

    out_dir.mkdir(parents=True, exist_ok=True)
    source_dir = out_dir / "source"
    if args.overwrite and source_dir.exists():
        shutil.rmtree(source_dir)

    out_spans_path = out_dir / "spans.json"
    if spans_real != out_spans_path.resolve(strict=False):
        shutil.copyfile(spans_real, out_spans_path)

    manifest: Dict[str, object] = {
        "schemaVersion": 1,
        "gitCommit": git_commit,
        "recordingId": recording_id,
        "name": recording_name,
        "recordingStartUnixNano": recording_start_ns,
    }

    if not has_local_edits:
        manifest["sourceMode"] = "committed"
        manifest["capturedFiles"] = []
        manifest["deletedFiles"] = []
    else:
        captured_files = sorted(captured_map.keys(), key=lambda p: p.encode("utf-8"))
        deleted_files = sorted(deleted_set, key=lambda p: p.encode("utf-8"))

        # Materialize the complete effective file tree for canonical digest computation:
        # base commit blobs minus deletedFiles, overlaid with captured_map.
        remaining_base_paths = [
            p for p in base_blobs.keys() if p not in deleted_set and p not in captured_map
        ]
        remaining_oids = [base_blobs[p] for p in remaining_base_paths]
        remaining_blob_data = read_git_blobs(repo_root, remaining_oids)

        effective_files: Dict[str, bytes] = {
            p: remaining_blob_data[base_blobs[p]] for p in remaining_base_paths
        }
        effective_files.update(captured_map)

        full_digest = compute_canonical_digest(effective_files)
        source_snapshot_id = f"local:{git_commit}:{full_digest[:24]}"

        source_dir.mkdir(parents=True, exist_ok=True)
        for rel in captured_files:
            dest = source_dir / rel
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(captured_map[rel])

        manifest["sourceMode"] = "local-edits"
        manifest["sourceSnapshotId"] = source_snapshot_id
        manifest["capturedFiles"] = captured_files
        manifest["deletedFiles"] = deleted_files

    manifest_path = out_dir / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")

    summary_snapshot = manifest.get("sourceSnapshotId", f"commit:{git_commit}")
    print(
        f"Captured recording bundle: {out_dir}\n"
        f"  sourceMode: {manifest['sourceMode']}\n"
        f"  gitCommit: {git_commit}\n"
        f"  snapshotId: {summary_snapshot}\n"
        f"  capturedFiles: {len(manifest['capturedFiles'])}, deletedFiles: {len(manifest['deletedFiles'])}"
    )
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except CaptureError as exc:
        print(f"error: {exc}", file=sys.stderr)
        sys.exit(1)
PY
