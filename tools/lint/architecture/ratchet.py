"""Ratchets: a count per file that may fall and never rise, kept in an allow-list under tools/lint/."""
import re
from dataclasses import dataclass
from typing import Optional


@dataclass
class Ratchet:
    rule: str
    list_name: str
    noun: str
    header: str
    label: Optional[str] = None
    unit: str = "file(s)"


class Ratchets:
    def __init__(self, tree):
        self.tree = tree
        self.cache = {}     # list name -> {path: allowed count}, or None when the list does not exist
        self.reasons = {}   # (list name, path) -> the `# reason` after an entry, kept when the list is rewritten

    def path(self, name):
        return self.tree.root / "tools" / "lint" / name

    def read(self, name):
        """The allowance per file, or None when the list does not exist. An entry may end in `  # why it stays`."""
        if name not in self.cache:
            path = self.path(name)
            self.cache[name] = self.parse(name, path) if path.is_file() else None
        return self.cache[name]

    def parse(self, name, path):
        allowed = {}
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            text = line.strip()
            if text and not text.startswith("#"):
                self.parse_entry(name, number, text, allowed)
        return allowed

    def parse_entry(self, name, number, text, allowed):
        match = re.fullmatch(r"(\d+)\s+(\S.*?)(?:\s+#\s*(\S.*))?", text)
        if not match or match.group(2) in allowed:
            self.tree.fail(name, f"tools/lint/{name}:{number}: expected `<count> <path>` once per path")
            return
        allowed[match.group(2)] = int(match.group(1))
        if match.group(3):
            self.reasons[(name, match.group(2))] = match.group(3)

    def entry(self, name, path, count):
        reason = f"  # {self.reasons[(name, path)]}" if (name, path) in self.reasons else ""
        return f"{count} {path}{reason}"

    def write(self, spec, counts):
        lines = [spec.header.rstrip("\n")] + [self.entry(spec.list_name, path, count) for path, count in sorted(counts.items())]
        self.path(spec.list_name).write_text("\n".join(lines) + "\n", encoding="utf-8")

    def apply(self, spec, counts):
        allowed = self.read(spec.list_name)
        if allowed is None:
            self.apply_without_list(spec, counts)
            return
        rose = {path: (allowed.get(path, 0), count) for path, count in counts.items() if count > allowed.get(path, 0)}
        if not self.tree.tighten:
            self.report_rose(spec, rose)
            self.report_fell(spec, allowed, counts)
        elif rose:
            self.refuse_tighten(spec, rose)
        else:
            self.write(spec, counts)
            return
        total = sum(counts.values())
        self.tree.notes.append(f"{spec.label or spec.rule}: {total} in {len(counts)} {spec.unit}, {sum(allowed.values())} allowed")

    def apply_without_list(self, spec, counts):
        if not self.tree.tighten:
            self.tree.fail(spec.rule, f"tools/lint/{spec.list_name} is missing (create it with --tighten)")
            return
        self.write(spec, counts)
        created = f"created tools/lint/{spec.list_name} with {sum(counts.values())} in {len(counts)} {spec.unit}"
        self.tree.notes.append(f"{spec.label or spec.rule}: {created}")

    def refuse_tighten(self, spec, rose):
        for path, (was, now) in sorted(rose.items()):
            self.tree.fail(spec.rule, f"{path}: {now} {spec.noun}, {was} allowed; --tighten only lowers the allowance")

    def report_rose(self, spec, rose):
        for path, (was, now) in sorted(rose.items()):
            kind = "new" if was == 0 else "more"
            self.tree.fail(spec.rule, f"{path}: {now} {spec.noun}, {was} allowed ({kind} sites); remove them instead of adding")

    def report_fell(self, spec, allowed, counts):
        fell = {path: (allowed[path], counts.get(path, 0)) for path in allowed if counts.get(path, 0) < allowed[path]}
        advice = f"the count fell, lower the allowance in tools/lint/{spec.list_name} (--tighten) so it cannot rise again"
        for path, (was, now) in sorted(fell.items()):
            self.tree.fail(spec.rule, f"{path}: {now} {spec.noun}, {was} allowed; {advice}")
