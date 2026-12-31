"""Rules on single Swift lines: web view creation, settings access, unchecked concurrency, studio parts and window tabs."""
import re

from tree import code_lines, text_lines

OPERATION_FROM_TEXT = re.compile(r"(?<![A-Za-z0-9_])AssistantOperation\s*\(\s*rawValue\s*:")
WEBVIEW_CREATION = re.compile(r"(?<![A-Za-z0-9_])(WKWebViewConfiguration|WKWebView)\s*\(")
SETTINGS_HOME = "Packages/MarkViewCore/Sources/MarkViewCore/Settings.swift"
STORAGE_LITERAL = re.compile(r'(?<![A-Za-z0-9_])(?:AppStorage|WindowStorage)\s*\(\s*(?:wrappedValue\s*:[^,"]*,\s*)?"')
DEFAULTS_CALL = re.compile(r"(?<![A-Za-z0-9_])(?:UserDefaults\.standard|UserDefaults\s*\(|(?:defaults|ud|userDefaults)\s*\.\s*(?:set|string|bool|integer|double|float|object|data|array|stringArray|dictionary|url|removeObject|register|setVolatileDomain|removePersistentDomain)\()")
UNCHECKED_ESCAPE = re.compile(r"@unchecked\s+Sendable|nonisolated\s*\(\s*unsafe\s*\)")
UNCHECKED_REASON = re.compile(r"//\s*unchecked Sendable:\s*\S")
PART_SESSION = re.compile(r"\bunowned\s+let\s+session\s*:\s*StudioSession\b")
PART_TASK = re.compile(r"(?<![A-Za-z0-9_.])Task\s*(?:\(\s*priority[^)]*\)\s*)?(?:@\w+\s*)?\{|(?<![A-Za-z0-9_.])Timer\s*(?:\.|\()|\.asyncAfter\s*\(|DispatchQueue\.main\b")
PART_REASON = re.compile(r"//\s*task:\s*\S")
PART_CLASS = re.compile(r"\bclass\s+(\w+)")
TAB_READ = re.compile(r"\b(?:workspaceManager|manager|workspace|wm)\??\.(?:openTabs|activeTab|activeTabIndex|lastSaveError)\b")
FORWARDED = re.compile(r"\b(?:tabs|chrome|requests|project\.fileTree|layout|gitClient)\.objectWillChange\b")


def without_strings_and_comment(line):
    return re.split(r"\s//", re.sub(r'"(?:[^"\\]|\\.)*"', '""', line))[0]


def line_above(source, number):
    return source[number - 2].strip() if number >= 2 else ""


def is_explained(reason, line, before):
    """Whether the line, or a comment line above it, gives the reason."""
    return bool(reason.search(line) or (before.startswith("//") and reason.search(before)))


def check_webview_configuration(tree):
    advice = "use WebHost.makeConfiguration and WebHost.makeWebView"
    for path in tree.swift_files("MarkView"):
        for number, line in code_lines(path):
            found = WEBVIEW_CREATION.search(re.split(r"\s//", line)[0])
            if found:
                tree.fail("webview-configuration", f"{tree.rel(path)}:{number}: creates a `{found.group(1)}` itself; {advice}")


def check_operation_text(tree):
    """operation-text: an assistant call is named by an entry of AssistantOperation, never by a text."""
    advice = "names an operation from a text; pass the case of AssistantOperation (Models/AI/AssistantOperation.swift)"
    for path in tree.app_swift:
        for number, line in code_lines(path):
            if OPERATION_FROM_TEXT.search(re.split(r"\s//", line)[0]):
                tree.fail("operation-text", f"{tree.rel(path)}:{number}: {advice}")


def check_settings(tree):
    """settings-literal and settings-observer (AR-18)."""
    sources = tree.app_swift + [q for q in tree.package_swift if "/Sources/" in tree.rel(q)]
    for path in [p for p in sources if tree.rel(p) != SETTINGS_HOME]:
        for number, line in code_lines(path):
            check_settings_line(tree, f"{tree.rel(path)}:{number}", re.split(r"\s//", line)[0])


def check_settings_line(tree, where, text):
    if STORAGE_LITERAL.search(text):
        advice = "names a setting by a string literal; pass a SettingsKey from `Setting` (SettingsKeys.swift)"
        tree.fail("settings-literal", f"{where}: {advice}")
    elif DEFAULTS_CALL.search(text):
        advice = "reads or writes UserDefaults directly; use `Settings` with a key from `Setting`"
        tree.fail("settings-literal", f"{where}: {advice}")
    if "didChangeNotification" in text:
        advice = "observes every UserDefaults write; use SettingsObserver(keys) or SettingsObserver.changes(of:)"
        tree.fail("settings-observer", f"{where}: {advice}")


def check_unchecked_sendable(tree):
    """unchecked-sendable (AR-43)."""
    for path in tree.app_swift + tree.package_swift:
        check_unchecked_file(tree, path)


def check_unchecked_file(tree, path):
    source = text_lines(path)
    advice = "`@unchecked Sendable` or `nonisolated(unsafe)` without a `// unchecked Sendable: <what guards it>` comment"
    for number, line in code_lines(path):
        if not UNCHECKED_ESCAPE.search(without_strings_and_comment(line)):
            continue
        if not is_explained(UNCHECKED_REASON, line, line_above(source, number)):
            tree.fail("unchecked-sendable", f"{tree.rel(path)}:{number}: {advice} on the same or the previous line")


def part_class_names(part_sources):
    """The classes declared in the files that hold an `unowned let session`."""
    with_session = (source for source in part_sources.values() if any(PART_SESSION.search(line) for line in source))
    return {match.group(1) for source in with_session for match in map(PART_CLASS.search, source) if match}


def is_part_source(source, part_names):
    # A part's extensions in files of their own are the part too.
    extends_part = any(line.startswith("extension ") and line.split()[1].rstrip(":{") in part_names for line in source)
    return extends_part or any(PART_SESSION.search(line) for line in source)


def check_studio_parts(tree):
    """studio-part-tasks (AR-16)."""
    part_sources = {path: text_lines(path) for path in tree.swift_files("MarkView/Models/UIStudio")}
    part_names = part_class_names(part_sources)
    for path, source in part_sources.items():
        if not is_part_source(source, part_names):
            continue
        for number, line in code_lines(path):
            check_part_line(tree, f"{tree.rel(path)}:{number}", line, line_above(source, number))


def check_part_line(tree, where, line, before):
    text = without_strings_and_comment(line)
    if PART_SESSION.search(text):
        if not before.startswith("///") or "Unowned:" not in before:
            advice = "`unowned let session` without a `/// Unowned: <why it is safe>` line above it"
            tree.fail("studio-part-tasks", f"{where}: {advice}")
    elif PART_TASK.search(text) and not is_explained(PART_REASON, line, before):
        advice = "use `session.startPartTask { session in ... }`, or say `// task: <why>`"
        tree.fail("studio-part-tasks", f"{where}: a part starts a task that holds it but not its session; {advice}")


def check_tabs_direct(tree):
    advice = "take TabsController as an @EnvironmentObject so the view redraws with them"
    for path in tree.swift_files("MarkView/Views"):
        for number, line in code_lines(path):
            if TAB_READ.search(line):
                tree.fail("tabs-direct", f"{tree.rel(path)}:{number}: reads the window's tabs through the manager; {advice}")
    check_forwarded_changes(tree)


def check_forwarded_changes(tree):
    manager_file = tree.root / "MarkView" / "Models" / "Workspace" / "WorkspaceManager.swift"
    if not manager_file.is_file():
        return
    advice = "forwards a part's changes into the manager's objectWillChange; the views that show the part observe it"
    for number, line in code_lines(manager_file):
        if FORWARDED.search(line):
            tree.fail("tabs-direct", f"{tree.rel(manager_file)}:{number}: {advice}")
