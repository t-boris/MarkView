"""Just enough reading of Swift source to follow string literals, brackets and function bodies."""
import re


def starts_literal(text, k):
    return text[k] == '"' or (text[k] == "#" and bool(re.match(r'#+"', text[k:k + 40])))


def skip_literal(text, i):
    """`text[i]` starts a Swift string literal (`"`, `\"\"\"`, or raw `#"`). Returns (index after it, whether it interpolates with `\\(`)."""
    hashes = 0
    k = i
    while text[k] == "#":
        hashes += 1
        k += 1
    multi = text.startswith('"' * 3, k)
    k += 3 if multi else 1
    close = ('"' * 3 if multi else '"') + "#" * hashes
    marker = "\\" + "#" * hashes
    interpolates = False
    while k < len(text):
        if text.startswith(close, k):
            return k + len(close), interpolates
        if not text.startswith(marker, k):
            k += 1
            continue
        k, opens = skip_escape(text, k + len(marker))
        if opens and hashes == 0:
            interpolates = True
    return k, interpolates


def skip_escape(text, k):
    """`text[k]` follows an escape marker: (the index after the escape, whether it is an interpolation)."""
    if k < len(text) and text[k] == "(":
        return skip_group(text, k), True
    return k + 1, False


def skip_group(text, i):
    """`text[i]` is `(`: the index after its matching `)`, with string literals skipped whole."""
    depth = 0
    k = i
    while k < len(text):
        c = text[k]
        if starts_literal(text, k):
            k, _ = skip_literal(text, k)
            continue
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return k + 1
        k += 1
    return k


def ends_at_top_level(text, k, stop_at_comma):
    """Whether `text[k]`, outside all brackets, ends the expression: a `,` of an argument, or a line break nothing continues."""
    if stop_at_comma:
        return text[k] == ","
    if text[k] != "\n":
        return False
    return not text[k:].lstrip().startswith(("+", ".", "?", ":", "&&", "||"))


def expression(text, i, stop_at_comma):
    """The Swift expression that starts at `text[i]`: (its text, whether a string literal in it interpolates). It ends at a
    top-level `)` or `,` (an argument) or, for an initializer, at the first line break that does not continue it."""
    k = i
    depth = 0
    interpolates = False
    while k < len(text):
        c = text[k]
        if starts_literal(text, k):
            k, hit = skip_literal(text, k)
            interpolates = interpolates or hit
            continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            if depth == 0:
                break
            depth -= 1
        elif depth == 0 and ends_at_top_level(text, k, stop_at_comma):
            break
        k += 1
    return text[i:k], interpolates


def closing_brace(text, brace):
    """The index of the `}` that closes the `{` at `text[brace]`, or the end of the text."""
    depth, k = 0, brace
    while k < len(text):
        c = text[k]
        if starts_literal(text, k):
            k, _ = skip_literal(text, k)
            continue
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                break
        k += 1
    return k


def function_bodies(files):
    """name -> [(file, line, body text)] of every `func name(` in the given files."""
    found = {}
    for path in files:
        text = path.read_text(encoding="utf-8", errors="replace")
        for match in re.finditer(r"\bfunc\s+([A-Za-z_]\w*)\s*[<(]", text):
            brace = text.find("{", match.end())
            if brace < 0:
                continue
            line = text.count("\n", 0, match.start()) + 1
            found.setdefault(match.group(1), []).append((path, line, text[brace:closing_brace(text, brace)]))
    return found


def literal_interpolates(text):
    """Whether any string literal in `text` interpolates with `\\(`."""
    k = 0
    while k < len(text):
        if not starts_literal(text, k):
            k += 1
            continue
        k, hit = skip_literal(text, k)
        if hit:
            return True
    return False
