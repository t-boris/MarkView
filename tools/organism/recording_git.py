"""Reads what a recording bundle needs from a Git repository: safe relative paths, blobs, changed and untracked files."""
import contextlib
import os
import subprocess
import threading
from pathlib import Path
from typing import BinaryIO, Dict, Iterable, List, Set


class CaptureError(RuntimeError):
    pass


def run_git(repo: Path, args: List[str]) -> bytes:
    proc = subprocess.run(
        ["git", "-C", str(repo), *args],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        raise CaptureError(f"git {' '.join(args)} failed: {err}")
    return proc.stdout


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
    check_segments(parts, raw)
    return "/".join(parts)


def check_segments(parts: List[str], raw: str) -> None:
    if any(seg in ("", ".", "..") for seg in parts):
        raise CaptureError(f"Path contains disallowed segment: {raw!r}")
    if parts[0] == ".git":
        raise CaptureError(f"Path must not target .git metadata: {raw!r}")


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


def list_base_blobs(repo_root: Path, git_commit: str) -> Dict[str, str]:
    """Return {relpath: oid} for every blob entry in git_commit."""
    out = run_git(repo_root, ["ls-tree", "-r", "-z", "--full-tree", git_commit])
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


def feed_object_ids(stdin: BinaryIO, oids: List[str], errors: List[BaseException]) -> None:
    """Write the requested ids to `git cat-file --batch`, then close its input; a failed write is left in `errors`."""
    try:
        for oid in oids:
            stdin.write((oid + "\n").encode("ascii"))
        stdin.flush()
    except BaseException as exc:  # pragma: no cover
        errors.append(exc)
    finally:
        # A close that fails means git has gone away; the reader reports that as a short read or a non-zero exit.
        with contextlib.suppress(Exception):
            stdin.close()


def read_one_blob(stdout: BinaryIO, expected_oid: str, result: Dict[str, bytes]) -> None:
    """Read the next `<oid> blob <size>` record of `git cat-file --batch` into `result`."""
    header = stdout.readline()
    if not header:
        raise CaptureError(f"Unexpected EOF from git cat-file --batch for {expected_oid}")
    header_text = header.decode("ascii").rstrip("\r\n")
    parts = header_text.split(" ")
    if len(parts) < 3 or parts[1] != "blob":
        raise CaptureError(f"Failed to read git blob {expected_oid}: {header_text}")
    size = int(parts[2])
    data = stdout.read(size)
    if len(data) != size:
        raise CaptureError(f"Short read for git blob {expected_oid}: expected {size}, got {len(data)}")
    nl = stdout.read(1)
    if nl != b"\n":
        raise CaptureError(f"Malformed delimiter after git blob {expected_oid}")
    result[parts[0]] = data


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
    feeder = threading.Thread(target=feed_object_ids, args=(proc.stdin, unique_oids, write_error), daemon=True)
    feeder.start()

    result: Dict[str, bytes] = {}
    try:
        for expected_oid in unique_oids:
            read_one_blob(proc.stdout, expected_oid, result)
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
    out = run_git(repo_root, ["diff", "--raw", "--no-renames", "-z", git_commit])
    paths: Set[str] = set()
    tokens = out.split(b"\x00")
    i = 0
    while i < len(tokens):
        tok = tokens[i]
        if not tok:
            i += 1
            continue
        if not tok.startswith(b":"):
            raise CaptureError(f"Unexpected git diff --raw -z token: {tok!r}")
        # Standard diff --raw -z record: ":<oldmode> <newmode> <oldsha> <newsha> <status>"\0"<path>"\0
        if i + 1 >= len(tokens):
            raise CaptureError("Malformed git diff --raw -z output")
        paths.add(normalize_relpath(tokens[i + 1].decode("utf-8")))
        i += 2
    return paths


def list_untracked_files(repo_root: Path) -> Set[str]:
    out = run_git(
        repo_root,
        ["ls-files", "--others", "--exclude-standard", "-z"],
    )
    paths: Set[str] = set()
    for entry in out.split(b"\x00"):
        if not entry:
            continue
        paths.add(normalize_relpath(entry.decode("utf-8")))
    return paths
