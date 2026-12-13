# MarkView Code Organism OpenTelemetry Profile v1 & Local Recording Bundle Contract

This document is the normative specification for local execution trace recordings imported into MarkView's **Code Organism** view (`REQ-004`, `REQ-005`, `REQ-006`, `DEC-006`–`DEC-010`).

It defines:
1. The **Local Recording Bundle Contract v1** (`manifest.json`, `spans.json`, and optional `source/` snapshot overlay for uncommitted local edits).
2. The **Canonical Snapshot Identity** used to bind recordings to exact source states and gate two-trace comparisons.
3. **Validation and fail-closed rules** enforced at import time.
4. The language-independent **OpenTelemetry Instrumentation Profile v1** for playback signals (message sends/receives, explicitly linked retries, waiting intervals, errors) and two-trace comparison (`recordingStartUnixNano`, step keys, attempt numbers).
5. The **Trace-to-Source Mapping Precedence** and project configuration table (`.dde/organism/trace-mappings.json`).

Any service or test suite in any programming language (Go, Python, Swift, TypeScript, Java, Rust, C#, C++, etc.) can produce conforming recordings either directly through OpenTelemetry instrumentation or by converting exported spans at the end of a test run. A language-neutral packaging CLI is provided at [`tools/organism/capture-recording.sh`](../../tools/organism/capture-recording.sh).

---

## 1. Recording Folder Layout

A MarkView recording is a local directory containing:

```text
<recording-folder>/
  manifest.json      # Required: versioned revision, timing origin, and snapshot metadata
  spans.json         # Required: standard OTLP/JSON ExportTraceServiceRequest payload
  source/            # Required when sourceMode == "local-edits": exact captured source files
                     #   stored at their repository-relative POSIX paths
```

### 1.1 `manifest.json` Schema (v1)

`manifest.json` MUST be a UTF-8 JSON object with the following fields:

| Field | Type | Required | Description |
|---|---|---|---|
| `schemaVersion` | integer | **Yes** | Contract version. MUST be `1`. |
| `gitCommit` | string | **Yes** | Full Git commit hash (`HEAD`) at recording time: 40 (SHA-1) or 64 (SHA-256) lowercase hexadecimal characters (`^[0-9a-f]{40}([0-9a-f]{24})?$`). |
| `recordingId` | string | **Yes** | Unique non-empty identifier for this recording (for example, a lowercase UUIDv4). |
| `name` | string | **Yes** | Human-readable label shown in the Organism trace picker (for example, `"payment-retry-recovery"`). |
| `recordingStartUnixNano` | string \| integer | **Yes** | Unix epoch timestamp in nanoseconds defining **elapsed time `0`** for playback and two-trace comparison (`DEC-010`). Producers SHOULD encode this as a base-10 numeric string (matching OTLP/JSON 64-bit integer encoding to avoid IEEE-754 precision loss above `2^53 - 1`); MarkView accepts both a base-10 numeric string and a non-negative JSON integer. |
| `sourceMode` | string | **Yes** | Either `"committed"` (clean checkout of `gitCommit`) or `"local-edits"` (working tree with tracked modifications, deletions, or untracked files). |
| `sourceSnapshotId` | string | **Conditional** | **Required** when `sourceMode == "local-edits"`, formatted as `local:<gitCommit>:<digest24>` (see [§2](#2-canonical-snapshot-identity--local-edits-capture)). **Optional** when `sourceMode == "committed"` (if omitted, MarkView derives `commit:<gitCommit>`; if present, it MUST equal `commit:<gitCommit>`). |
| `capturedFiles` | array of string | **Conditional** | Sorted list of repository-relative POSIX paths stored under `source/`. Required when `sourceMode == "local-edits"` (may be `[]` for delete-only edits or forced local snapshots); omitted or `[]` when `sourceMode == "committed"`. |
| `deletedFiles` | array of string | **Optional** | Sorted list of repository-relative POSIX paths that exist in `gitCommit` but were deleted in the recorded working tree. Defaults to `[]`. MUST be empty when `sourceMode == "committed"`. |

Path rules for `capturedFiles`, `deletedFiles`, and files under `source/`:
- Paths MUST be repository-relative POSIX paths using forward slashes (`/`).
- Paths MUST NOT begin with `/`, contain `..` or `.` segments, contain NUL bytes, or target `.git/`.
- `capturedFiles` and `deletedFiles` MUST NOT overlap (a path cannot be both captured and deleted).

### 1.2 `spans.json` Format

`spans.json` MUST be a valid UTF-8 JSON object conforming to the standard OpenTelemetry Protocol JSON representation of `ExportTraceServiceRequest` (`opentelemetry.proto.collector.trace.v1.ExportTraceServiceRequest`):

```json
{
  "resourceSpans": [
    {
      "resource": { "attributes": [ ... ] },
      "scopeSpans": [
        {
          "scope": { "name": "...", "version": "..." },
          "spans": [ ... ]
        }
      ]
    }
  ]
}
```

Standard OTLP/JSON encoding conventions apply:
- `traceId`: 32-character lowercase hexadecimal string (16 bytes).
- `spanId` and `parentSpanId`: 16-character lowercase hexadecimal string (8 bytes); `parentSpanId` is omitted or empty `""` for root spans.
- `startTimeUnixNano`, `endTimeUnixNano`, and event `timeUnixNano`: unsigned 64-bit Unix epoch nanoseconds, encoded as base-10 strings (RECOMMENDED) or integers.
- Attributes use standard OTLP `KeyValue` objects (`{ "key": "...", "value": { "stringValue" | "intValue" | "boolValue" | "doubleValue" | "arrayValue" | "kvlistValue": ... } }`). Note that OTLP/JSON encodes `intValue` as a base-10 string (e.g., `"1"`); MarkView accepts both string and integer JSON encodings for `intValue`.

MarkView preserves every imported span's `traceId`, `spanId`, `parentSpanId`, `name`, `kind`, `startTimeUnixNano`, `endTimeUnixNano`, `status`, resource attributes (including `service.name`), span attributes (including code and comparison attributes), span events (name, `timeUnixNano`, attributes), and span links (`traceId`, `spanId`, `attributes`).

---

## 2. Canonical Snapshot Identity & Local-Edits Capture

To keep organism geometry stable and guarantee that source navigation always opens the exact source executed by a test (`DEC-007`), every recording binds to an immutable **source snapshot identity**:

| Mode | `sourceSnapshotId` Format | Bound Source |
|---|---|---|
| Committed source | `commit:<gitCommit>` | Exact Git tree at `<gitCommit>`. |
| Locally edited source | `local:<gitCommit>:<digest24>` | Complete effective tree: base commit `<gitCommit>` minus `deletedFiles`, overlaid with `source/` (`capturedFiles`). |

### 2.1 Canonical Tree Digest (`OrganismSnapshotIdentity.computeCanonicalDigest`)

For `sourceMode == "local-edits"`, `<digest24>` is computed deterministically over the **complete effective file tree** so that:
- A local-edits snapshot is always distinct from `commit:<gitCommit>`.
- Any change to a modified tracked file, an untracked file, or a deleted tracked file produces a different `sourceSnapshotId`.
- Two test runs executed against the exact same local edits (for example, happy-path vs. retry scenario before committing) produce the **identical** `sourceSnapshotId`, making them eligible for two-trace comparison (`REQ-006`).

**Normative algorithm:**

1. **Base tree**: enumerate every Git blob entry (`type == "blob"`, excluding submodule gitlinks with mode `160000`) at `<gitCommit>` using repo-relative POSIX paths (`git ls-tree -r -z --full-tree <gitCommit>`), mapping each path to its raw blob bytes.
2. **Deletions**: remove every path listed in `deletedFiles` from the map.
3. **Overlay**: for every path listed in `capturedFiles`, read the raw bytes of `<recording-folder>/source/<path>` and insert or overwrite `map[path] = bytes`.
4. **Sort**: sort all remaining keys in ascending UTF-8 byte order (lexicographical order over Unicode scalar values / raw UTF-8 bytes).
5. **Hash**: initialize a SHA-256 hasher. For each `(path, bytes)` in sorted order, feed the exact byte sequence:
   ```text
   UTF8(path) || 0x00 || ASCII_DECIMAL(len(bytes)) || 0x00 || bytes
   ```
   where `0x00` is a single NUL byte and `ASCII_DECIMAL(len(bytes))` is the base-10 byte length of `bytes` with no leading zeros (e.g., `"0"` for an empty file, `"1428"` for a 1428-byte file).
6. **Format**: take the first 24 lowercase hexadecimal characters of the SHA-256 digest as `<digest24>`, and assemble:
   ```text
   local:<gitCommit>:<digest24>
   ```

Because `source/` captures modified tracked files and untracked files used by the test, MarkView persists the captured snapshot under its `sourceSnapshotId` on import. Navigating from a span or divergence point opens the captured source file at the recorded line even after subsequent working-tree edits or branch switches.

### 2.2 Packaging Recordings with `tools/organism/capture-recording.sh`

Test runners in any language can invoke [`tools/organism/capture-recording.sh`](../../tools/organism/capture-recording.sh) immediately after exporting OTLP/JSON spans:

```bash
# Clean committed checkout -> writes sourceMode: "committed"
tools/organism/capture-recording.sh \
  --repo /path/to/service-repo \
  --spans /tmp/payment-ok.otlp.json \
  --out /tmp/recordings/payment-ok \
  --name "payment-first-attempt-ok" \
  --start-unix-nano 1733800000000000000

# Dirty working tree or untracked source files -> writes sourceMode: "local-edits",
# copies modified/untracked files into source/, records deletedFiles, and computes sourceSnapshotId
tools/organism/capture-recording.sh \
  --repo /path/to/service-repo \
  --spans /tmp/payment-retry.otlp.json \
  --out /tmp/recordings/payment-retry \
  --name "payment-retry-after-transient-error"

# Include a gitignored generated file used by the test (forces local-edits capture)
tools/organism/capture-recording.sh \
  --repo /path/to/service-repo \
  --spans /tmp/payment-gen.otlp.json \
  --out /tmp/recordings/payment-gen \
  --extra-file gen/payment_pb.go
```

If `--start-unix-nano` is omitted, the script defaults `recordingStartUnixNano` to the earliest positive `startTimeUnixNano` in `spans.json` (falling back to current wall-clock nanoseconds if `spans.json` contains no spans).

---

## 3. Validation & Fail-Closed Rules

MarkView validates every recording bundle strictly at import time and **rejects the entire recording** (fail-closed, without partial persistence) if any of the following conditions occur:

| # | Check | Failure Condition |
|---|---|---|
| 1 | **Required files** | `manifest.json` or `spans.json` is missing, unreadable, or invalid JSON. |
| 2 | **Manifest schema version** | `manifest.schemaVersion` is missing, non-integer, or not equal to `1`. |
| 3 | **Git commit hash** | `manifest.gitCommit` is missing or does not match a full 40-char or 64-char lowercase hex SHA (short hashes, uppercase hex, branch/tag refs, or `-dirty` suffixes are rejected). |
| 4 | **Revision consistency** | Any OTLP resource in `spans.json` defines `markview.git.commit` or `vcs.revision.id` whose value does not exactly equal `manifest.gitCommit`, or multiple resources declare conflicting commit hashes. |
| 5 | **Repository resolution** | `manifest.gitCommit` cannot be resolved to a commit object in the active local Git repository. |
| 6 | **Source mode** | `manifest.sourceMode` is missing or is not `"committed"` or `"local-edits"`. |
| 7 | **Committed snapshot consistency** | `sourceMode == "committed"` and either `sourceSnapshotId` is provided with a value other than `commit:<gitCommit>`, or `capturedFiles`/`deletedFiles` is non-empty. |
| 8 | **Local-edits snapshot identity** | `sourceMode == "local-edits"` and `sourceSnapshotId` is missing, malformed, does not start with `local:<gitCommit>:`, or its `<digest24>` does not match the recomputed canonical SHA-256 digest of the effective tree. |
| 9 | **Captured source integrity** | `sourceMode == "local-edits"` and a file listed in `capturedFiles` is missing under `source/`, `capturedFiles` and `deletedFiles` overlap, or any path escapes the repository/bundle root (`..`, absolute path, `.git/`, symlink escape). |
| 10 | **Recording time origin** | `manifest.recordingStartUnixNano` is missing, non-numeric, or negative. |

### Comparison Eligibility Gate (`REQ-006`)

Two imported recordings are eligible for two-trace comparison **if and only if** both recordings reference the **exact same `sourceSnapshotId`** (whether `commit:<sha>` or `local:<sha>:<digest24>`). Recordings with different snapshot identities CANNOT be compared, even if they share the same base `gitCommit`.

---

## 4. Playback Signals — OpenTelemetry Profile v1 (`DEC-009`)

MarkView defines one language-independent OpenTelemetry profile for playback signals. Every signal uses standard OTLP span fields, span events, and span links so standard SDKs in any language can emit them directly without custom wire protocols.

### 4.1 Signal Summary

| Signal | OTLP Representation | Required Fields | Optional Fields |
|---|---|---|---|
| **Message send** | Span event named `markview.message.send` | Event `timeUnixNano`; enclosing span `traceId`, `spanId` | `markview.message.id`, `messaging.destination.name` |
| **Message receive** | Span event named `markview.message.receive` | Event `timeUnixNano`; enclosing span `traceId`, `spanId` | `markview.message.id`, `messaging.destination.name` |
| **Message causality** | Parent-child trace context OR explicit OTLP span link between enclosing spans | Valid `traceId` + `parentSpanId` chain or `links[]` entry connecting send's and receive's enclosing spans | `markview.message.id` (disambiguates multiple messages on the same span pair) |
| **Explicitly linked retry** | Retry-attempt span with OTLP `links[]` entry to preceding attempt | `link.traceId`, `link.spanId`, and link attribute `markview.retry = true` (`boolValue`) | Span attributes `markview.step.key`, `markview.attempt` |
| **Recorded waiting interval** | Span named `markview.wait` | `traceId`, `spanId`, `startTimeUnixNano`, `endTimeUnixNano` (`end >= start`) | `markview.wait.kind` (string), `markview.step.key`, `markview.attempt` |
| **Recorded error** | Span `status.code == ERROR` (`2` or `"STATUS_CODE_ERROR"`) OR span event named `exception` | `status.code` or `exception` event on span | `status.message`, `exception.type`, `exception.message`, `exception.stacktrace` |

### 4.2 Message Send & Message Receive

- Emit a span event with `name: "markview.message.send"` on the sending span at the exact timestamp the message is dispatched.
- Emit a span event with `name: "markview.message.receive"` on the receiving span at the exact timestamp the message is received.
- Both events MUST carry a valid `timeUnixNano` and belong to enclosing spans with valid `traceId` and `spanId`.
- Optional attributes on either event:
  - `markview.message.id` (`stringValue`): logical message identifier (recommended when one span sends or receives multiple messages).
  - `messaging.destination.name` (`stringValue`): topic, queue, channel, or stream name.
- **Causal connection rule**: MarkView always imports and displays send and receive as two independently timestamped events. MarkView draws a causal pulse between a send event and a receive event **only** when their enclosing spans are connected by:
  1. Recorded parent-child trace context (`receiveSpan.traceId == sendSpan.traceId` and `receiveSpan.parentSpanId == sendSpan.spanId`, or an unbroken recorded ancestor chain between them), **or**
  2. An explicit OTLP span link connecting the receiving span to the sending span (`{ "traceId": sendSpan.traceId, "spanId": sendSpan.spanId }`).
- When multiple sends and receives exist across causally linked spans, matching `markview.message.id` pairs each send with its specific receive. Without recorded trace context or a span link, MarkView MUST NOT fabricate a causal edge from timestamps or attributes alone.

Every send and receive keeps its own event identity. A receive with multiple
causally possible sends needs a matching ID that selects exactly one.
Multiple sends or receives on the same span pair also require a unique ID
in each direction. Neither proximity in time nor event order breaks ties.
An independent consumer span may confirm another delivery of the same send.
When both events supply a destination, those destinations must match exactly.
A topic cannot resolve an ambiguous ID or replace causal evidence.

### 4.3 Explicitly Linked Retry Attempts

- Each retry attempt is recorded as its own span carrying an OTLP link in `links[]` pointing to the immediately preceding attempt's span:
  ```json
  {
    "traceId": "<preceding-attempt-trace-id>",
    "spanId": "<preceding-attempt-span-id>",
    "attributes": [
      { "key": "markview.retry", "value": { "boolValue": true } }
    ]
  }
  ```
- Required fields on the link: `traceId`, `spanId`, and attribute `markview.retry` with `boolValue: true`.
- Import preserves both attempts' span identities and the explicit retry link.
- During playback and comparison, each explicitly linked retry attempt with a unique resolved source target emits its own distinct pulse at that target, including when it revisits the same cell.
- For two-trace comparison (`§5`), retry attempts SHOULD also carry the same `markview.step.key` as the first attempt and incrementing `markview.attempt` integers (`1`, `2`, `3`, ...).

### 4.4 Recorded Waiting Intervals

- Explicit waiting (retry backoff, lock contention, queue dwell time, rate-limit sleep, external wait) is recorded as a span with `name: "markview.wait"`.
- Required fields: `traceId`, `spanId`, `startTimeUnixNano`, `endTimeUnixNano` (with `endTimeUnixNano >= startTimeUnixNano`).
- Optional attribute: `markview.wait.kind` (`stringValue`), such as `"retry_backoff"`, `"lock"`, `"queue"`, `"rate_limit"`, or `"io_wait"`.
- Playback displays waiting distinctly from execution activity **only** when explicitly supplied via `markview.wait`, using the exact recorded start and end times. Unobserved gaps between spans are never reinterpreted as waiting.

### 4.5 Recorded Errors

A span is marked as errored when **either** of the following is present:
- `status.code` is ERROR: integer `2` (OTLP protobuf enum value) or string `"STATUS_CODE_ERROR"`.
- `events[]` contains at least one event with `name: "exception"` (standard OpenTelemetry exception event; optional `exception.type`, `exception.message`, `exception.stacktrace`).

Recorded errors leave persistent, inspectable error markers on the organism after playback completes.
Libraries sometimes include request headers or private response bodies in
diagnostics. MarkView masks free-form status messages, exception messages
and stack traces on import and when opening a saved run. The status code,
exception type and timing remain available.

### 4.6 Optional row version evidence for State and data

Use one span per operation. Identify the statement with `code.file.path` and
`code.line.number` (integer) on the recording's bound snapshot. The statement
must resolve to one supported access at that line. Include the following
attributes on both sides of a transfer. Use opaque, non-sensitive identifiers.

| Attribute | Example | Meaning |
| --- | --- | --- |
| `db.namespace` | `shop` | Stable database identity shared by both participants |
| `db.collection.name` | `sales.orders` | Exact table name used by the operation |
| `db.operation.name` | `UPDATE` or `SELECT` | SQL operation at this site |
| `markview.state.key` | `order_id=42` | Identity of the affected row, consistent with any literal key at the site |
| `markview.state.version` | `v2` | Immutable version committed by this write or returned to this read |

On a write, supply `markview.state.committed` (boolean) only when the
commit outcome is known. A value of true confirms the version. On a read,
an optional `markview.state.writer` names the expected `traceId:spanId`.
A conflict blocks the link. A matching writer ID alone cannot replace version
evidence.

The inspector relates a read to one successful, confirmed write of the same
version in that recording. A write still in progress when the read starts,
a failed operation, competing writers of the same version or missing
identifiers leave the continuation unresolved. The inspector names both spans
and the matching version. The static table view remains available without
these attributes. Its timer, transaction statements and possible consumers
are structural evidence.

### 4.7 Optional check evidence for Protection

Emit a span when a predicate executes. Set `markview.guard.rule` to the
predicate name as written at the call site, including any qualifier.
Include `code.file.path` and integer `code.line.number` for the condition
on the bound snapshot. Omit arguments, credentials and private data.

For example, the [pricing fixture](../../Tests/Fixtures/OrganismExecution/services/pricing/quote.ts)
uses `authenticate` on line 13 of `services/pricing/quote.ts`. The resolved
location must match exactly one check at that line and the same function
when the check belongs to a named function. Each matching span is available
from the check. This records that the predicate ran. Its result remains
unknown. A request span, a check name alone or a span at another line leaves
the predicate in source context.

### 4.8 Captured message fields (Atlas DEC-006)

Choose either of the following formats. The field name is a stable,
case-sensitive path in the transmitted message. A producer can annotate
a single send or receive event by adding a string attribute named
`markview.payload.field.<attribute>` whose value is the field path.

```json
{
  "name": "markview.message.send",
  "timeUnixNano": "1733800000020000000",
  "attributes": [
    { "key": "messaging.destination.name", "value": { "stringValue": "orders.created" } },
    { "key": "markview.message.id", "value": { "stringValue": "msg-1" } },
    { "key": "order.key", "value": { "stringValue": "42" } },
    { "key": "markview.payload.field.order.key", "value": { "stringValue": "id" } },
    { "key": "order.cents", "value": { "intValue": "1500" } }
  ]
}
```

Here `order.key` supplies `id`. The amount stays in metadata. The
annotation has no effect on a second event, even in the same span.

For an older recording, add a `payloadMappings` array alongside the
source mappings in `.dde/organism/trace-mappings.json` (§6.1). Reopen
the recording to apply edits to this array. Source resolutions and
recorded organ rules stay fixed.

```json
{
  "schemaVersion": 1,
  "payloadMappings": [
    {
      "snapshotId": "commit:a1b2c3d4e5f60718293a4b5c6d7e8f9012345678",
      "service": "orders",
      "operation": "submit",
      "direction": "send",
      "destination": "orders.created",
      "attribute": "legacy.order_id",
      "field": "id"
    }
  ]
}
```

Match the entire snapshot ID (including the digest for local edits),
resource `service.name`, enclosing span name and event direction
(`send` or `receive`) exactly. Optional `destination` restricts the rule
to a single topic. The attribute comes from that event. For an attribute
on the enclosing span, add `"scope": "span"`. It qualifies only when
there is a single event of that direction on the span. Event and span
attributes are separate inputs. Rules have no wildcard syntax.

The inspector shows both sources of evidence when they agree. Multiple
captured attributes for one field or multiple fields for one attribute produce a
conflict on all disputed bindings. A project rule for an absent legacy
attribute does not compete with a present alias for the same field.
Missing attributes, conflicts and
redacted values cannot establish a difference. Compare a field only if
both runs independently establish its binding and capture its value.
The topic, message ID and unbound attributes remain metadata.

Omit credentials and private document bodies at the producer. Use
`[REDACTED]` in place of a suppressed value. MarkView also masks common
credential, header and document body keys during import and when opening
older recordings. A masked value stays redacted even when bound. Binary
previews show a limited number of bytes. Original OTLP types are unknown
for recordings stored before type information was retained.

Internal recording format 2 preserves collection structure and nested types
in JSON. Array order matters. Key/value pairs are ordered by key. A redacted
member makes its enclosing collection unavailable. Older saved collections
use ambiguous separators and are masked on read. This change leaves the
input manifest at version 1 and does not rewrite existing recordings.

---

## 5. Two-Trace Comparison Fields & Pairing Rules (`DEC-010`, `REQ-006`)

Two recordings bound to the same `sourceSnapshotId` share the source model,
camera and elapsed-time axis. Each track uses the boundary rules frozen at
its own import. When the rules differ, selecting an occurrence also switches
the map to that run's grouping. Recordings that predate project boundaries
use the grouping inferred from their source snapshot.

### 5.1 Elapsed-Time Axis Alignment

- Each recording's `manifest.recordingStartUnixNano` maps to elapsed time **`0`**.
- Every span `s` is positioned on the shared axis using its exact offset from its own recording's start:
  ```text
  elapsedStartNs = s.startTimeUnixNano - manifest.recordingStartUnixNano
  elapsedEndNs   = s.endTimeUnixNano   - manifest.recordingStartUnixNano
  ```
- Event timestamps (`markview.message.send`, `markview.message.receive`, `exception`) use the same origin: `elapsedEventNs = event.timeUnixNano - manifest.recordingStartUnixNano`.
- Producers SHOULD set `manifest.recordingStartUnixNano` to the test run start timestamp (at or before the earliest span start).

### 5.2 Comparison Span Attributes

| Attribute Key | OTLP Value Type | Required Value | Purpose |
|---|---|---|---|
| `markview.step.key` | `stringValue` | Non-empty stable string (e.g., `"payment.gateway.charge"`) | Identifies the logical execution step independently of span name, wall-clock time, or concurrent scheduling order. |
| `markview.attempt` | `intValue` | Positive integer `>= 1` (OTLP/JSON string `"1"` or integer `1`) | Distinguishes retries of the same logical step (`1` for initial attempt, `2` for first retry, etc.). |

### 5.3 Unique Pairing Rule

Given two comparable recordings **Run A** and **Run B** (same `sourceSnapshotId`):

1. A span participates in pairing only if it carries **both** a valid non-empty `markview.step.key` **and** a valid integer `markview.attempt >= 1`, forming the composite key `(stepKey, attemptNumber)`.
2. A span `a` in Run A and a span `b` in Run B are **paired** if and only if:
   - `a` and `b` have the same `(stepKey, attemptNumber)`, **and**
   - `a` is the **unique** span with that `(stepKey, attemptNumber)` in Run A, **and**
   - `b` is the **unique** span with that `(stepKey, attemptNumber)` in Run B.
3. Every other span — including spans missing `markview.step.key` or `markview.attempt`, spans whose `(stepKey, attemptNumber)` occurs only in one run (such as an extra retry `attempt = 2`), or spans whose `(stepKey, attemptNumber)` appears more than once in either run (ambiguous duplicates) — is shown as **unpaired** at its own recorded elapsed time.

Consequences verified by `REQ-006`:
- **Reordered parallel steps**: parallel branches with distinct `markview.step.key` values remain accurately paired even when their start order reverses between Run A and Run B.
- **Extra retry**: an extra retry attempt (`attempt = 2`) present only in Run B never collides with `attempt = 1`; it renders as a separate unpaired occurrence at its exact recorded elapsed interval on the shared axis.

### 5.4 Paired message crossings (Atlas REQ-021)

Within a paired step and attempt, a message crossing pairs when each span
has exactly one event with the same direction and known destination.
Repeated events with the same direction and destination remain individually
inspectable. Event order, elapsed time and message IDs from independent runs
do not establish a pair.

The inspector shows each crossing's event, span status and delivery evidence.
Field bindings are resolved independently under §4.8. The comparison uses
captured representations and any types known on both sides. A missing,
redacted or disputed value leaves the comparison unavailable. Unpaired spans
with missing or ambiguous keys are shown at their recorded times without
claiming a confirmed route difference.

---

## 6. Trace-to-Source Mapping Precedence (`DEC-008`, `REQ-004`)

MarkView resolves each imported span against the program model built from the recording's **bound snapshot** (`sourceSnapshotId`).

### 6.1 Project Configuration Table (`.dde/organism/trace-mappings.json`)

Teams can store reusable explicit mappings per project in `.dde/organism/trace-mappings.json`:

```json
{
  "schemaVersion": 1,
  "mappings": [
    {
      "service": "payment-service",
      "operation": "POST /v1/payments",
      "target": {
        "kind": "function",
        "filePath": "internal/payment/handler.go",
        "functionName": "CreatePayment"
      }
    },
    {
      "service": "payment-service",
      "operation": "gateway.charge",
      "target": {
        "kind": "file",
        "filePath": "internal/adapter/gateway.go"
      }
    },
    {
      "service": "payment-service",
      "target": {
        "kind": "module",
        "modulePath": "internal/payment"
      }
    }
  ]
}
```

Rules for mapping entries:
- A **service-and-operation entry** specifies both `service` (matching OTLP resource `service.name`) and `operation` (matching OTLP span `name`). Its `target.kind` may be `"module"`, `"file"`, or `"function"`.
- A **service-only entry** specifies `service` without `operation` (omitted or `null`). Its `target.kind` MUST be `"module"` and MUST identify a single module.

### 6.2 Resolution Order

For every span in the recording, MarkView evaluates tiers 1 → 4 in strict order against the recording's bound snapshot:

1. **Project service-and-operation mapping** (`.dde/organism/trace-mappings.json`):
   Look up an entry matching `(resource["service.name"], span.name)`. Use it if and only if its target resolves to a **unique** module, file, or function in the bound snapshot.
2. **Standard OpenTelemetry code attributes** (language-independent):
   Inspect the span's standard source attributes, supporting both current semantic conventions and legacy aliases:
   - File path: `code.file.path` (fallback: `code.filepath`)
   - Function name: `code.function.name` (fallback: `code.function`)
   - Line number: `code.line.number` (fallback: `code.lineno`)
   - Optional enclosing type/namespace: `code.namespace`

   Resolve against the bound snapshot to the finest unique target available:
   - **Function cell** if the file + function name (and/or line number) uniquely identifies a recognized function in that snapshot.
   - **File cell** if the file path uniquely identifies a file in that snapshot (even if the function is unparsed or ambiguous).
3. **Project service-only mapping** (`.dde/organism/trace-mappings.json`):
   Look up an entry matching `resource["service.name"]` with no `operation`. Use it if and only if it resolves to a **single module** (organ) in the bound snapshot.
4. **Unmapped (no unique target)**:
   If tiers 1–3 do not yield a unique target in the bound snapshot, the span is stored as **unmapped**. It remains visible on the playback and comparison timeline without highlighting any organ or cell, and is visually distinguished from unobserved time gaps.

### 6.3 Mapping Persistence & Navigation

- **Immutability after import**: MarkView persists the resolved span-to-target mappings with the imported recording. Subsequent edits to `.dde/organism/trace-mappings.json` affect future imports only and leave replay of existing recordings unchanged.
- **Highlight precision**:
  - Function match → highlights the function cell.
  - File match → highlights the file cell.
  - Module/service match → highlights the whole organ.
- **Snapshot source navigation**: Clicking any mapped span, error marker, or divergence point opens the resolved file from the **bound snapshot** at the recorded line/function, even if the working tree has since moved to another commit or edited/deleted the file.

---

## 7. Export-Time Conversion Guidance

Teams that already emit OpenTelemetry spans from tests do not need to rewrite their instrumentation if the required evidence is already present. An export converter can transform raw OTLP JSON before invoking `tools/organism/capture-recording.sh`:

1. **Messages**: convert existing producer/consumer events (or messaging spans) into `markview.message.send` and `markview.message.receive` events with `timeUnixNano`, keeping the parent-child trace context or adding an explicit span link between enclosing spans.
2. **Retries**: for any retry span whose preceding attempt span ID is known, append `{ "traceId": ..., "spanId": ..., "attributes": [{ "key": "markview.retry", "value": { "boolValue": true } }] }` to `links[]`.
3. **Waiting**: rename explicit backoff/wait spans to `markview.wait` and set `markview.wait.kind` (e.g., `"retry_backoff"`).
4. **Comparison keys**: attach deterministic `markview.step.key` (string) and `markview.attempt` (integer `>= 1`) attributes to every span that should participate in two-trace pairing.
5. **Bundle creation**: run `tools/organism/capture-recording.sh` to generate `manifest.json`, validate revision consistency, and capture local edits when the working tree is dirty.

---

## 8. Minimal Conforming Example

The following language-neutral example models a payment execution with:
- Handler (`payment.handle`) → Business operation (`payment.authorize`)
- Async queue handoff (`markview.message.send` → `markview.message.receive` via explicit span link)
- Gateway attempt 1 failing with a transient error (`status.code: 2` + `exception` event)
- Explicit backoff wait (`markview.wait`, `markview.wait.kind: "retry_backoff"`)
- Explicitly linked retry attempt 2 (`links[].attributes["markview.retry"] = true`, `markview.attempt = 2`) succeeding
- Database persistence (`payment.db.persist`)

### 8.1 `manifest.json` (Committed Source)

```json
{
  "schemaVersion": 1,
  "gitCommit": "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678",
  "recordingId": "550e8400-e29b-41d4-a716-446655440001",
  "name": "payment-retry-after-transient-error",
  "recordingStartUnixNano": "1733800000000000000",
  "sourceMode": "committed",
  "capturedFiles": [],
  "deletedFiles": []
}
```

### 8.2 `manifest.json` (Local Edits Including an Untracked File)

```json
{
  "schemaVersion": 1,
  "gitCommit": "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678",
  "recordingId": "550e8400-e29b-41d4-a716-446655440002",
  "name": "payment-retry-local-edits",
  "recordingStartUnixNano": "1733800000000000000",
  "sourceMode": "local-edits",
  "sourceSnapshotId": "local:a1b2c3d4e5f60718293a4b5c6d7e8f9012345678:9f86d081884c7d659a2feaa0",
  "capturedFiles": [
    "internal/adapter/gateway.go",
    "internal/adapter/retry_policy_experiment.go"
  ],
  "deletedFiles": []
}
```

### 8.3 `spans.json` (OTLP/JSON `ExportTraceServiceRequest`)

```json
{
  "resourceSpans": [
    {
      "resource": {
        "attributes": [
          { "key": "service.name", "value": { "stringValue": "payment-service" } },
          { "key": "markview.git.commit", "value": { "stringValue": "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678" } }
        ]
      },
      "scopeSpans": [
        {
          "scope": { "name": "payment-service/instrumentation", "version": "1.0.0" },
          "spans": [
            {
              "traceId": "4bf92f3577b34da6a3ce929d0e0e4736",
              "spanId": "00f067aa0ba902b7",
              "name": "POST /v1/payments",
              "kind": 2,
              "startTimeUnixNano": "1733800000005000000",
              "endTimeUnixNano": "1733800000240000000",
              "attributes": [
                { "key": "code.file.path", "value": { "stringValue": "internal/payment/handler.go" } },
                { "key": "code.function.name", "value": { "stringValue": "CreatePayment" } },
                { "key": "code.line.number", "value": { "intValue": "42" } },
                { "key": "markview.step.key", "value": { "stringValue": "payment.handle" } },
                { "key": "markview.attempt", "value": { "intValue": "1" } }
              ],
              "status": { "code": 1 }
            },
            {
              "traceId": "4bf92f3577b34da6a3ce929d0e0e4736",
              "spanId": "11f067aa0ba902b8",
              "parentSpanId": "00f067aa0ba902b7",
              "name": "payment.authorize",
              "kind": 1,
              "startTimeUnixNano": "1733800000012000000",
              "endTimeUnixNano": "1733800000225000000",
              "attributes": [
                { "key": "code.file.path", "value": { "stringValue": "internal/payment/service.go" } },
                { "key": "code.function.name", "value": { "stringValue": "Authorize" } },
                { "key": "code.line.number", "value": { "intValue": "78" } },
                { "key": "markview.step.key", "value": { "stringValue": "payment.authorize" } },
                { "key": "markview.attempt", "value": { "intValue": "1" } }
              ],
              "events": [
                {
                  "name": "markview.message.send",
                  "timeUnixNano": "1733800000020000000",
                  "attributes": [
                    { "key": "markview.message.id", "value": { "stringValue": "msg-pay-9001" } },
                    { "key": "messaging.destination.name", "value": { "stringValue": "payments.dispatch" } }
                  ]
                }
              ],
              "status": { "code": 1 }
            },
            {
              "traceId": "4bf92f3577b34da6a3ce929d0e0e4736",
              "spanId": "22f067aa0ba902b9",
              "parentSpanId": "11f067aa0ba902b8",
              "name": "gateway.charge",
              "kind": 3,
              "startTimeUnixNano": "1733800000026000000",
              "endTimeUnixNano": "1733800000080000000",
              "attributes": [
                { "key": "code.file.path", "value": { "stringValue": "internal/adapter/gateway.go" } },
                { "key": "code.function.name", "value": { "stringValue": "Charge" } },
                { "key": "code.line.number", "value": { "intValue": "31" } },
                { "key": "markview.step.key", "value": { "stringValue": "payment.gateway.charge" } },
                { "key": "markview.attempt", "value": { "intValue": "1" } }
              ],
              "events": [
                {
                  "name": "markview.message.receive",
                  "timeUnixNano": "1733800000028000000",
                  "attributes": [
                    { "key": "markview.message.id", "value": { "stringValue": "msg-pay-9001" } },
                    { "key": "messaging.destination.name", "value": { "stringValue": "payments.dispatch" } }
                  ]
                },
                {
                  "name": "exception",
                  "timeUnixNano": "1733800000079000000",
                  "attributes": [
                    { "key": "exception.type", "value": { "stringValue": "TransientGatewayTimeout" } },
                    { "key": "exception.message", "value": { "stringValue": "upstream 503 service unavailable" } }
                  ]
                }
              ],
              "links": [
                {
                  "traceId": "4bf92f3577b34da6a3ce929d0e0e4736",
                  "spanId": "11f067aa0ba902b8"
                }
              ],
              "status": { "code": 2, "message": "transient upstream error" }
            },
            {
              "traceId": "4bf92f3577b34da6a3ce929d0e0e4736",
              "spanId": "33f067aa0ba902ba",
              "parentSpanId": "11f067aa0ba902b8",
              "name": "markview.wait",
              "kind": 1,
              "startTimeUnixNano": "1733800000080000000",
              "endTimeUnixNano": "1733800000145000000",
              "attributes": [
                { "key": "markview.wait.kind", "value": { "stringValue": "retry_backoff" } },
                { "key": "markview.step.key", "value": { "stringValue": "payment.gateway.backoff" } },
                { "key": "markview.attempt", "value": { "intValue": "1" } }
              ],
              "status": { "code": 1 }
            },
            {
              "traceId": "4bf92f3577b34da6a3ce929d0e0e4736",
              "spanId": "44f067aa0ba902bb",
              "parentSpanId": "11f067aa0ba902b8",
              "name": "gateway.charge",
              "kind": 3,
              "startTimeUnixNano": "1733800000145000000",
              "endTimeUnixNano": "1733800000190000000",
              "attributes": [
                { "key": "code.file.path", "value": { "stringValue": "internal/adapter/gateway.go" } },
                { "key": "code.function.name", "value": { "stringValue": "Charge" } },
                { "key": "code.line.number", "value": { "intValue": "31" } },
                { "key": "markview.step.key", "value": { "stringValue": "payment.gateway.charge" } },
                { "key": "markview.attempt", "value": { "intValue": "2" } }
              ],
              "links": [
                {
                  "traceId": "4bf92f3577b34da6a3ce929d0e0e4736",
                  "spanId": "22f067aa0ba902b9",
                  "attributes": [
                    { "key": "markview.retry", "value": { "boolValue": true } }
                  ]
                }
              ],
              "status": { "code": 1 }
            },
            {
              "traceId": "4bf92f3577b34da6a3ce929d0e0e4736",
              "spanId": "55f067aa0ba902bc",
              "parentSpanId": "11f067aa0ba902b8",
              "name": "db.save_payment",
              "kind": 3,
              "startTimeUnixNano": "1733800000192000000",
              "endTimeUnixNano": "1733800000220000000",
              "attributes": [
                { "key": "code.file.path", "value": { "stringValue": "internal/storage/payments_repo.go" } },
                { "key": "code.function.name", "value": { "stringValue": "InsertPayment" } },
                { "key": "code.line.number", "value": { "intValue": "54" } },
                { "key": "markview.step.key", "value": { "stringValue": "payment.db.persist" } },
                { "key": "markview.attempt", "value": { "intValue": "1" } }
              ],
              "status": { "code": 1 }
            }
          ]
        }
      ]
    }
  ]
}
```
