#!/usr/bin/env python3
"""Preserve mtimes only for tracked build inputs whose content still matches.

Xcode's build database uses source timestamps. A fresh checkout changes those
timestamps even for unchanged files, so restore them from the cached build.
Changed files retain their checkout timestamps and are rebuilt by Xcode.
"""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys


def digest(path):
    hasher = hashlib.sha256()
    with open(path, "rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            hasher.update(block)
    return hasher.hexdigest()


def build_inputs():
    output = subprocess.check_output([
        "git", "ls-files", "-z", "--", "MarkView", "MarkViewHostedTests", "MarkView.xcodeproj", "Packages", "tools/tests/*.swift",
        "tools/ci/hosted-tests.xcconfig"
    ])
    for name in output.split(b"\0"):
        if name:
            path = os.fsdecode(name)
            if os.path.isfile(path) and not os.path.islink(path):
                yield path


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in ("save", "restore"):
        sys.exit("Usage: build-cache-mtimes.py save|restore MANIFEST")
    action, manifest = sys.argv[1], Path(sys.argv[2])
    if action == "save":
        files = {}
        dir_children = {}
        for path in build_inputs():
            files[path] = [digest(path), os.stat(path).st_mtime_ns]
            parent = os.path.dirname(path)
            while parent:
                dir_children.setdefault(parent, []).append(path)
                parent = os.path.dirname(parent)
        dirs = {
            directory: [
                hashlib.sha256("\0".join(sorted(children)).encode("utf-8")).hexdigest(),
                os.stat(directory).st_mtime_ns,
            ]
            for directory, children in dir_children.items()
            if os.path.isdir(directory)
        }
        payload = {"version": 2, "files": files, "dirs": dirs}
        manifest.write_text(json.dumps(payload), encoding="utf-8")
        print(f"Recorded {len(files)} build input timestamps and {len(dirs)} directory timestamps")
    elif manifest.is_file():
        raw = json.loads(manifest.read_text(encoding="utf-8"))
        if isinstance(raw, dict) and raw.get("version") == 2 and isinstance(raw.get("files"), dict):
            entries = raw["files"]
            dir_entries = raw.get("dirs", {})
        else:
            entries = raw
            dir_entries = {}
        count = 0
        unchanged_files = set()
        current_dir_children = {}
        for path in build_inputs():
            parent = os.path.dirname(path)
            while parent:
                current_dir_children.setdefault(parent, []).append(path)
                parent = os.path.dirname(parent)
            entry = entries.get(path)
            if entry and digest(path) == entry[0]:
                stat = os.stat(path)
                os.utime(path, ns=(stat.st_atime_ns, entry[1]))
                unchanged_files.add(path)
                count += 1
        dir_count = 0
        # Restore directory mtimes bottom-up only when every tracked file inside is unchanged
        # and the directory's tracked-file membership matches the cached build.
        for directory in sorted(current_dir_children, key=lambda d: d.count("/"), reverse=True):
            entry = dir_entries.get(directory)
            children = current_dir_children[directory]
            if not entry or not all(child in unchanged_files for child in children):
                continue
            member_digest = hashlib.sha256("\0".join(sorted(children)).encode("utf-8")).hexdigest()
            if member_digest == entry[0] and os.path.isdir(directory):
                stat = os.stat(directory)
                os.utime(directory, ns=(stat.st_atime_ns, entry[1]))
                dir_count += 1
        print(f"Restored timestamps for {count} unchanged build inputs and {dir_count} directories")
    else:
        print("No cached build input timestamps")


if __name__ == "__main__":
    main()
