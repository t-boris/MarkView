"""Finds what the working tree changes relative to the captured commit."""
import hashlib
import os
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, List, Optional, Set

from recording_git import (is_within, list_base_blobs, list_untracked_files, parse_diff_raw_paths, read_git_blobs,
                           resolve_inside_repo)


@dataclass
class Checkout:
    """The repository being captured and the commit its HEAD resolved to."""
    root: Path
    commit: str


@dataclass
class CaptureInputs:
    """The files named on the command line that decide what is captured: --out, --spans and the --extra-file set."""
    out: Path
    spans: Path
    extra_files: Set[str]


@dataclass
class LocalEdits:
    base_blobs: Dict[str, str]
    captured: Dict[str, bytes]
    deleted: Set[str]


def path_order(paths) -> List[str]:
    return sorted(paths, key=lambda p: p.encode("utf-8"))


def is_bundle_artifact(candidate: Path, inputs: CaptureInputs) -> bool:
    """Whether an untracked file is the output bundle or the input spans.json placed inside the repo."""
    return is_within(candidate, inputs.out) or candidate == inputs.spans


def candidate_paths(checkout: Checkout, inputs: CaptureInputs) -> Set[str]:
    diff_paths = parse_diff_raw_paths(checkout.root, checkout.commit)
    untracked = {
        rel for rel in list_untracked_files(checkout.root)
        if rel in inputs.extra_files or not is_bundle_artifact((checkout.root / rel).resolve(strict=False), inputs)
    }
    return diff_paths | untracked | inputs.extra_files


def is_gone(disk_path: Path) -> bool:
    """Whether no file is at the path any more: nothing at all, or a real directory in its place."""
    return not os.path.lexists(disk_path) or (disk_path.is_dir() and not disk_path.is_symlink())


def changed_bytes(checkout: Checkout, rel: str, base_bytes: Optional[bytes]) -> Optional[bytes]:
    """The file's bytes when they must be captured: no base to compare with, or different from it."""
    data = resolve_inside_repo(checkout.root, rel).read_bytes()
    if base_bytes is None or data != base_bytes:
        return data
    return None


def collect_local_edits(checkout: Checkout, inputs: CaptureInputs) -> LocalEdits:
    """Compare every candidate path on disk with its base blob; an --extra-file is captured without comparison."""
    base_blobs = list_base_blobs(checkout.root, checkout.commit)
    candidates = candidate_paths(checkout, inputs)
    compared = {p for p in candidates if p in base_blobs and p not in inputs.extra_files}
    checked = read_git_blobs(checkout.root, [base_blobs[p] for p in compared if os.path.lexists(checkout.root / p)])

    edits = LocalEdits(base_blobs=base_blobs, captured={}, deleted=set())
    for rel in path_order(candidates):
        # A deleted file's blob was not requested; record_change does not compare it.
        record_change(checkout, edits, rel, checked.get(base_blobs[rel]) if rel in compared else None)
    return edits


def record_change(checkout: Checkout, edits: LocalEdits, rel: str, base_bytes: Optional[bytes]) -> None:
    """Add one candidate path to the deleted or captured files, or to neither when nothing changed."""
    if is_gone(checkout.root / rel):
        if rel in edits.base_blobs:
            edits.deleted.add(rel)
        return
    data = changed_bytes(checkout, rel, base_bytes)
    if data is not None:
        edits.captured[rel] = data


def compute_canonical_digest(effective_files: Dict[str, bytes]) -> str:
    """Compute canonical SHA-256 over sorted path\\0len\\0bytes (matching OrganismSnapshotIdentity.computeCanonicalDigest)."""
    hasher = hashlib.sha256()
    for relpath in path_order(effective_files.keys()):
        data = effective_files[relpath]
        hasher.update(relpath.encode("utf-8"))
        hasher.update(b"\x00")
        hasher.update(str(len(data)).encode("ascii"))
        hasher.update(b"\x00")
        hasher.update(data)
    return hasher.hexdigest()


def snapshot_id(checkout: Checkout, edits: LocalEdits) -> str:
    """Digest the complete effective file tree: base commit blobs minus the deleted files, overlaid with the captured ones."""
    remaining = [p for p in edits.base_blobs.keys() if p not in edits.deleted and p not in edits.captured]
    blob_data = read_git_blobs(checkout.root, [edits.base_blobs[p] for p in remaining])
    effective_files: Dict[str, bytes] = {p: blob_data[edits.base_blobs[p]] for p in remaining}
    effective_files.update(edits.captured)
    return f"local:{checkout.commit}:{compute_canonical_digest(effective_files)[:24]}"
