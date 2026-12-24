"""Reads an OTLP/JSON trace: checks it against the captured revision and finds the earliest span start."""
import json
import re
from pathlib import Path
from typing import Iterator, Optional

from recording_git import CaptureError

UINT_RE = re.compile(r"^[0-9]+$")
REVISION_KEYS = ("markview.git.commit", "vcs.revision.id")


def parse_otlp_int(val: object) -> Optional[int]:
    if isinstance(val, bool):
        return None
    if isinstance(val, int):
        return val
    if isinstance(val, str) and UINT_RE.fullmatch(val.strip()):
        return int(val.strip())
    return None


def dict_items(value: object) -> Iterator[dict]:
    """The objects of a JSON array; anything else in it, or a value that is no array, is skipped."""
    if isinstance(value, list):
        yield from (item for item in value if isinstance(item, dict))


def load_resource_spans(spans_path: Path) -> list:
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
    return resource_spans


def check_revision_attribute(attr: dict, git_commit: str) -> None:
    key = attr.get("key")
    val = attr.get("value")
    if key not in REVISION_KEYS or not isinstance(val, dict):
        return
    sval = val.get("stringValue")
    if not isinstance(sval, str) or not sval.strip():
        return
    if sval.strip() != git_commit:
        raise CaptureError(
            f"Revision conflict: spans.json resource attribute "
            f"{key}={sval.strip()!r} does not match HEAD {git_commit!r}"
        )


def check_resource_revision(resource_span: dict, git_commit: str) -> None:
    resource = resource_span.get("resource")
    if not isinstance(resource, dict):
        return
    for attr in dict_items(resource.get("attributes") or []):
        check_revision_attribute(attr, git_commit)


def span_starts(resource_span: dict) -> Iterator[int]:
    """The positive start times of every span under one resource."""
    for scope in dict_items(resource_span.get("scopeSpans") or []):
        for span in dict_items(scope.get("spans") or []):
            ts = parse_otlp_int(span.get("startTimeUnixNano"))
            if ts is not None and ts > 0:
                yield ts


def inspect_spans_json(spans_path: Path, git_commit: str) -> Optional[int]:
    earliest_ns: Optional[int] = None
    for rs in dict_items(load_resource_spans(spans_path)):
        check_resource_revision(rs, git_commit)
        for ts in span_starts(rs):
            if earliest_ns is None or ts < earliest_ns:
                earliest_ns = ts
    return earliest_ns
