"""What the architecture-lint checks share: the clean fixture tree, the runs of the lint and the tally of results."""
import plistlib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

lint = sys.argv[1]
failures = 0

def check(condition, message):
    global failures
    print(("ok   " if condition else "FAIL ") + message)
    if not condition:
        failures += 1

SWIFT = {
    "MarkView/Models/AI/AIOperation.swift": "// the one caller\nlet r = try await CLICompletion.run(request)\n",
    "MarkView/Models/AI/Ask.swift": "// Process() in a comment and CLICompletion.run in this one do not count\nstruct Ask {}\n",
    "MarkView/Models/Workspace/Runner.swift": "let process = Process()\n",
    "MarkView/Views/Workspace/Tab.swift": "struct Tab {\n    @EnvironmentObject var workspace: WorkspaceManager\n    @ObservedObject var other: WorkspaceManager\n    @EnvironmentObject var theme: Theme\n}\n",
    "Packages/MarkViewCore/Sources/MarkViewCore/Subprocess.swift": "let process = Process()\n",
    # The settings store is the one place that touches UserDefaults and the one that listens to its notification.
    "Packages/MarkViewCore/Sources/MarkViewCore/Settings.swift": "public struct Settings {\n    func f(_ defaults: UserDefaults) { defaults.set(1, forKey: \"k\") }\n    let changes = UserDefaults.didChangeNotification\n}\n",
    # The providers are the one place that names an assistant; strings, paths and trailing comments never count.
    "MarkView/Models/AI/Providers/ClaudeProvider.swift": "struct P {\n    func f(_ t: CLITool) -> Int {\n        switch t {\n        case .claude, .codex: return 1\n        default: return 0\n        }\n    }\n}\n",
    "MarkView/Models/AI/Paths.swift": "let a = \"~/.claude/settings.json\"\nlet b = home.appendingPathComponent(\".codex\")\nlet c = other.claude\nlet d = 1 // .copilot in a comment\n",
    "Packages/MarkViewCore/Sources/MarkViewCore/CoreFiles.swift": "// the one writer and the one place that names the folders\nlet n = Darwin.write(fd, base, count)\nlet t = try data.write(to: tmp)\nlet f = \".dde\"\nlet p = \".markview-\" + kind\n",
    "Packages/MarkViewCore/Sources/MarkViewCore/AppLog.swift": "// the one place that makes a Logger\nlet l = Logger(subsystem: \"com.markview.app\", category: \"x\")\n",
    # The app answers a model's question in one place, in the views; a model that names the alert only in prose is not a site.
    "MarkView/Views/Shared/AlertPrompts.swift": "struct AlertPrompts {\n    func ask() { let alert = NSAlert(); alert.runModal() }\n}\n",
    "MarkView/Models/Shared/Asks.swift": "/// Shown by AlertPrompts (an NSAlert) in the app\n// NSAlert in a comment does not count\nlet shown = prompts.ask(question) // an NSAlert in the app\nlet MyNSAlertLike = 1\n",
    "MarkView/Models/Workspace/Export.swift": "// A comment about .write(to: is not a site\nfunc export() throws { try png.write(to: url) }\n",
    # What the window-wiring rule lets through: closures that are given at construction (`let`, a value type's field), a private or static
    # closure, a computed property, a narrow host protocol and a weak reference to it, and a view that only reads the manager.
    "MarkView/Models/Workspace/Wired.swift": (
        "@MainActor\nprotocol WiredHost: AnyObject {\n    var name: String { get }\n    func open(_ url: URL)\n}\n"
        "final class Wired {\n    private weak var host: (any WiredHost)?\n    let onDone: () -> Void\n    private var retry: (() -> Void)?\n"
        "    static var knob: (Int) -> Int = { $0 }\n    var doubled: (Int) -> Int { { $0 * 2 } }\n"
        "    init(host: any WiredHost, onDone: @escaping () -> Void) { self.host = host; self.onDone = onDone }\n}\n"
        "struct Dialogs {\n    var ask: (String) -> Bool\n}\n"
    ),
    "MarkView/Views/Workspace/Reader.swift": "struct Reader {\n    func f(manager: WorkspaceManager) { let n = manager.flow.features; manager.layout.area = .files; _ = n }\n}\n",
}

def write(root, relative, text):
    path = root / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)

class PbxObjects:
    """The object table of a project.pbxproj: each new object gets a key, each folder one group under its parent."""

    def __init__(self):
        self.objects = {}
        self.groups = {}
        self.count = 0
        self.main = self.new({"isa": "PBXGroup", "sourceTree": "<group>", "children": []})

    def new(self, obj):
        self.count += 1
        key = f"K{self.count:04d}"
        self.objects[key] = obj
        return key

    def group_for(self, directory):
        if directory in self.groups:
            return self.groups[directory]
        parent, _, name = directory.rpartition("/")
        key = self.new({"isa": "PBXGroup", "path": name, "sourceTree": "<group>", "children": []})
        self.groups[directory] = key
        self.objects[self.group_for(parent) if parent else self.main]["children"].append(key)
        return key

    def add_file(self, path):
        directory, _, name = path.rpartition("/")
        key = self.new({"isa": "PBXFileReference", "path": name, "sourceTree": "<group>", "lastKnownFileType": "sourcecode.swift"})
        self.objects[self.group_for(directory)]["children"].append(key)
        return key


def project(root, app_files, build_files=None, extra_refs=()):
    """A project.pbxproj (XML property list) with one target whose Sources phase builds `build_files` (default: all `app_files`)."""
    table = PbxObjects()
    refs = {path: table.add_file(path) for path in list(app_files) + list(extra_refs)}
    built = [table.new({"isa": "PBXBuildFile", "fileRef": refs[path]}) for path in (app_files if build_files is None else build_files)]
    phase = table.new({"isa": "PBXSourcesBuildPhase", "files": built})
    target = table.new({"isa": "PBXNativeTarget", "name": "MarkView", "buildPhases": [phase]})
    root_object = table.new({"isa": "PBXProject", "mainGroup": table.main, "targets": [target]})
    folder = root / "MarkView.xcodeproj"
    folder.mkdir(exist_ok=True)
    (folder / "project.pbxproj").write_bytes(plistlib.dumps({"objects": table.objects, "rootObject": root_object}, fmt=plistlib.FMT_XML))

def fixture():
    root = Path(tempfile.mkdtemp(prefix="markview-lint-"))
    app_files = []
    for relative, text in SWIFT.items():
        write(root, relative, text)
        if relative.startswith("MarkView/"):
            app_files.append(relative)
    write(root, "MarkView/Resources/Editor/index.html", "<script src=\"js/mv-kit.js\"></script>\n")
    project(root, app_files)
    write(root, "tools/lint/process-allowlist.txt", "# Process() sites\n1 MarkView/Models/Workspace/Runner.swift\n")
    write(root, "tools/lint/clicompletion-allowlist.txt", "# none outside AIOperation\n")
    write(root, "tools/lint/workspace-manager-views.txt", "1 MarkView/Views/Workspace/Tab.swift\n")
    write(root, "tools/lint/assistant-switch-allowlist.txt", "# no assistant is named outside its provider\n")
    write(root, "tools/lint/atomic-write-allowlist.txt", "1 MarkView/Models/Workspace/Export.swift\n")
    write(root, "tools/lint/file-size-allowlist.txt", "# no file is over the limit\n")
    write(root, "tools/lint/project-paths-allowlist.txt", "# none outside ProjectPaths\n")
    write(root, "tools/lint/app-log-allowlist.txt", "# none outside AppLog\n")
    write(root, "tools/lint/silent-decode-allowlist.txt", "# no stored data is read with try? decode\n")
    write(root, "tools/lint/nsalert-in-models-allowlist.txt", "# no model shows an alert\n")
    write(root, "tools/lint/unowned-task-allowlist.txt", "# no task is without an owner\n")
    write(root, "tools/lint/domain-cycles-allowlist.txt", "# no cycle between domain folders\n")
    write(root, "tools/lint/window-wiring-hooks.txt", "# no model has a hook that another object assigns\n")
    write(root, "tools/lint/window-wiring-backrefs.txt", "# no model holds the window's manager\n")
    write(root, "tools/lint/window-wiring-views.txt", "# no view writes a hook into a model\n")
    return root

def run(root, *args):
    done = subprocess.run([lint, "--root", str(root), *args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return done.returncode, done.stdout

def app_swift(root):
    return sorted(p.relative_to(root).as_posix() for p in (root / "MarkView").rglob("*.swift"))

fixtures = []
def fresh():
    root = fixture()
    fixtures.append(root)
    return root

def remove_fixtures():
    for folder in fixtures:
        shutil.rmtree(folder, ignore_errors=True)


def says(out, *needles):
    """Whether the lint's output holds every one of the texts."""
    return all(needle in out for needle in needles)
