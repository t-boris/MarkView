"""Ratchets over sites counted in the Swift sources."""
import re

from ratchet import Ratchet
from tree import code_lines

MAX_SWIFT_LINES = 2000
CORE_FILES = "Packages/MarkViewCore/Sources/MarkViewCore/CoreFiles.swift"
APP_LOG = "Packages/MarkViewCore/Sources/MarkViewCore/AppLog.swift"
PROCESS = re.compile(r"(?<![A-Za-z0-9_])Process\(\)")
CLICOMPLETION = re.compile(r"CLICompletion\.run")
WORKSPACE_MANAGER = re.compile(r"@EnvironmentObject\b.*:\s*WorkspaceManager\b")
ASSISTANT_LITERAL = re.compile(r"(?<![\w\"/~.\-])\.(?:claude|codex|cline|copilot|antigravity)\b")
DIRECT_WRITE = re.compile(r"\.write\((?:to|toFile):")
PROJECT_PATH = re.compile(r'"\.(?:dde|markview-)')
APP_LOG_SITE = re.compile(r"(?<![A-Za-z0-9_.])NSLog\(|(?<![A-Za-z0-9_])Logger\(subsystem:")
SILENT_DECODE = re.compile(r"try\? .*(?<!StoredJSON\.)(?<!JSONLinesFile\.)(?<!PreferenceRecord\.)decode\(")
NSALERT = re.compile(r"(?<![A-Za-z0-9_])NSAlert\b")

PROCESS_HEADER = (
    "# Process() sites outside Packages/MarkViewCore Subprocess.swift (AR-25). `<count> <path>`; a ratchet that only falls.\n"
    "# Run tools/lint/architecture-lint.sh --tighten after removing a site; the goal is an empty list."
)

CLICOMPLETION_HEADER = (
    "# CLICompletion.run calls outside Models/AI/AIOperation.swift (AR-26). `<count> <path>`; a ratchet that only falls.\n"
    "# Run tools/lint/architecture-lint.sh --tighten after removing a call; the goal is an empty list."
)

WORKSPACE_MANAGER_HEADER = (
    "# `@EnvironmentObject ... WorkspaceManager` declarations: views that take the whole manager (AR-14). `<count> <path>`; a ratchet\n"
    "# that only falls. Run tools/lint/architecture-lint.sh --tighten after narrowing a view's dependency."
)

FILE_SIZE_HEADER = (
    f"# Swift files longer than {MAX_SWIFT_LINES} lines (AR-16): `<lines beyond the limit> <path>`; a ratchet that only falls. Split a file along\n"
    "# its responsibilities (a type with its own state, not an extension that only moves lines) and run --tighten; the goal is an empty list."
)

ASSISTANT_HEADER = (
    "# Lines outside Models/AI/Providers that name an assistant (`.claude`, `.codex`, ...): a switch case, a comparison or a\n"
    "# default (AR-35). `<count> <path>`; a ratchet that only falls. Run tools/lint/architecture-lint.sh --tighten after removing\n"
    "# a site; the goal is an empty list: an assistant is described by its provider and nowhere else."
)

ATOMIC_WRITE_HEADER = (
    "# `.write(to:` / `.write(toFile:` outside AtomicFile (AR-24). `<count> <path>`; a ratchet that only falls. What may stay, with its\n"
    "# reason on the line (`  # why`): a user's own export to a place chosen in a save panel (the volume is the person's, and the\n"
    "# write is already atomic: `Data.write(.atomic)`). Everything else (app or project state, documents, caches, scripts, scratch and\n"
    "# staging files, logs) goes through AtomicFile: `write`, `create` (never replaces) or `append`. Run tools/lint/architecture-lint.sh\n"
    "# --tighten after converting a site."
)

PROJECT_PATHS_HEADER = (
    "# String literals that start with `.dde` or `.markview-` outside ProjectPaths (AR-24). `<count> <path>`; a ratchet that only falls.\n"
    "# The folders and files MarkView keeps in a project are named once, by ProjectPaths in Packages/MarkViewCore (CoreFiles.swift), with a\n"
    "# test per path. Add a location there instead of writing the literal. Prose that merely mentions `.dde/` in a longer sentence is not a\n"
    "# path and is not counted."
)

APP_LOG_HEADER = (
    "# `NSLog(` and `Logger(subsystem:` outside AppLog (AR-24). `<count> <path>`; a ratchet that only falls. Every message goes through a\n"
    "# category of AppLog (Packages/MarkViewCore, AppLog.swift), which keeps interpolated strings private. Add a category there instead of a\n"
    "# new Logger, and never log file contents, tokens, prompts or request headers."
)

SILENT_DECODE_HEADER = (
    "# `try? ... decode(` (AR-36): a decode whose failure reads as \"nothing\". `<count> <path>  # why it stays`; a ratchet that only falls.\n"
    "# Data the app stored itself is never read this way: a document is a SchemaVersionedStore or a PlainJSONFile, a record in the\n"
    "# preferences is a PreferenceRecord, a cache or a column is read through StoredJSON.decode (a failure is logged) and a log is read\n"
    "# through JSONLinesFile. What may stay is a tolerant parse of data that other programs produce, with a fallback that the caller\n"
    "# chose: an assistant's answer, a process's output, a socket or a page's message, a union decoder that tries one case after the\n"
    "# other, and a probe whose failure the decode that follows reports. Each entry says which, after `#`."
)

NSALERT_HEADER = (
    "# `NSAlert` in MarkView/Models (AR-22). `<count> <path>`; a ratchet that only falls. A model never shows a dialog: it asks through the\n"
    "# UserPrompts it is given (Models/Shared/UserPrompts.swift) and the app answers once, with AlertPrompts (Views/Shared). The list is empty;\n"
    "# a new site is fixed (inject UserPrompts), not added."
)

UNOWNED_TASK_HEADER = (
    "# `Task { }`, `Task.detached`, `Timer` and `.asyncAfter` sites that no owner can cancel (AR-19): not stored in a TaskBag or a task\n"
    "# property, not awaited in place, and without a `// task: <why it needs no owner>` comment. `<count> <path>`; a ratchet that only\n"
    "# falls. Convert a site (the object that starts it owns a TaskBag, keys the task, cancels it on close and checks cancellation before\n"
    "# it touches state), or justify it, then run tools/lint/architecture-lint.sh --tighten; tools/lint/task-ownership.sh --sites lists them."
)

DOMAIN_CYCLES_HEADER = (
    "# Back-edges between domain folders (AR-20, AR-21): `<types> <layer>/<from> -> <layer>/<to>  # why it stays`. The layering, lowest\n"
    "# first, is Appearance, Shared, AI, the feature domains, Workspace (tools/lint/domain-dependencies.py): a domain may name its own\n"
    "# rank and the ranks below, so an edge up the layering is a back-edge, and so is one side of two feature domains that name each\n"
    "# other (the lighter one, or the one named here). The types are the ones <from> names that <to> declares\n"
    "# (tools/lint/domain-dependencies.py --layer <layer> --why <from> <to> lists them). A ratchet that only falls: remove the dependency\n"
    "# (a protocol in the lower domain, or move the type) and run --tighten; the goal is an empty list. A new back-edge is written here\n"
    "# by a person, with the reason it stays."
)


def count_sites(tree, files, matches, exclude=lambda path: False):
    """{path: matching code lines} for the files that have any."""
    counts = {}
    for path in files:
        if exclude(tree.rel(path)):
            continue
        hits = sum(1 for _, line in code_lines(path) if matches(line))
        if hits:
            counts[tree.rel(path)] = hits
    return counts


def before_trailing_comment(pattern):
    """A matcher that ignores a trailing `// ...` comment."""
    return lambda line: pattern.search(re.split(r"\s//", line)[0])


def is_test_or_build(relative):
    return "/Tests/" in relative or "/.build/" in relative


def oversize_lines(tree, files):
    """Lines beyond MAX_SWIFT_LINES per Swift file; a file that fits does not appear."""
    counts = {}
    for path in files:
        total = len(path.read_text(encoding="utf-8", errors="replace").splitlines())
        if total > MAX_SWIFT_LINES:
            counts[tree.rel(path)] = total - MAX_SWIFT_LINES
    return counts


def check_site_ratchets(tree, ratchets):
    """process, clicompletion, workspace-manager and file-size."""
    everything = tree.app_swift + tree.package_swift

    def is_subprocess(relative):
        return relative.startswith("Packages/MarkViewCore/") and relative.rsplit("/", 1)[-1] == "Subprocess.swift"

    spec = Ratchet("process", "process-allowlist.txt", "Process() site(s)", PROCESS_HEADER)
    ratchets.apply(spec, count_sites(tree, everything, PROCESS.search, is_subprocess))
    spec = Ratchet("clicompletion", "clicompletion-allowlist.txt", "CLICompletion.run call(s)", CLICOMPLETION_HEADER)
    counts = count_sites(tree, tree.app_swift, CLICOMPLETION.search, lambda p: p == "MarkView/Models/AI/AIOperation.swift")
    ratchets.apply(spec, counts)
    noun = "@EnvironmentObject WorkspaceManager declaration(s)"
    spec = Ratchet("workspace-manager", "workspace-manager-views.txt", noun, WORKSPACE_MANAGER_HEADER)
    ratchets.apply(spec, count_sites(tree, tree.app_swift, WORKSPACE_MANAGER.search))
    spec = Ratchet("file-size", "file-size-allowlist.txt", f"line(s) beyond {MAX_SWIFT_LINES}", FILE_SIZE_HEADER)
    ratchets.apply(spec, oversize_lines(tree, everything))


def check_literal_ratchets(tree, ratchets):
    """assistant-switch, atomic-write and project-paths."""
    everything = tree.app_swift + tree.package_swift

    def is_provider(relative):
        return relative.startswith("MarkView/Models/AI/Providers/")

    def is_core_files(relative):
        return is_test_or_build(relative) or relative == CORE_FILES

    spec = Ratchet("assistant-switch", "assistant-switch-allowlist.txt", "assistant literal(s)", ASSISTANT_HEADER)
    ratchets.apply(spec, count_sites(tree, tree.app_swift, before_trailing_comment(ASSISTANT_LITERAL), is_provider))
    spec = Ratchet("atomic-write", "atomic-write-allowlist.txt", "direct file write(s)", ATOMIC_WRITE_HEADER)
    ratchets.apply(spec, count_sites(tree, everything, DIRECT_WRITE.search, is_core_files))
    spec = Ratchet("project-paths", "project-paths-allowlist.txt", "path literal(s)", PROJECT_PATHS_HEADER)
    ratchets.apply(spec, count_sites(tree, everything, PROJECT_PATH.search, is_core_files))


def check_reporting_ratchets(tree, ratchets):
    """app-log, silent-decode and nsalert-in-models."""
    everything = tree.app_swift + tree.package_swift
    spec = Ratchet("app-log", "app-log-allowlist.txt", "NSLog or Logger site(s)", APP_LOG_HEADER)
    exclude = lambda relative: is_test_or_build(relative) or relative == APP_LOG
    ratchets.apply(spec, count_sites(tree, everything, APP_LOG_SITE.search, exclude))
    spec = Ratchet("silent-decode", "silent-decode-allowlist.txt", "silent decode site(s)", SILENT_DECODE_HEADER)
    ratchets.apply(spec, count_sites(tree, everything, SILENT_DECODE.search, is_test_or_build))
    spec = Ratchet("nsalert-in-models", "nsalert-in-models-allowlist.txt", "NSAlert reference(s)", NSALERT_HEADER)
    models = tree.swift_files("MarkView/Models")
    ratchets.apply(spec, count_sites(tree, models, before_trailing_comment(NSALERT)))
