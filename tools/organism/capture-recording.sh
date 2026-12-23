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

# The work is done by capture_recording.py beside this script (-B: leave no __pycache__ in the repository).
exec python3 -B "$(dirname "$0")/capture_recording.py" "$@"
