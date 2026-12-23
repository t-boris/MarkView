"""The counting rules whose allow-lists may only shrink."""

from harness import app_swift, check, fresh, lint, project, run, write


def process_ratchet():
    """process ratchet"""
    root = fresh()
    write(root, "MarkView/Models/Git/Shell.swift", "func f() { let p = Process() }\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and "[process] MarkView/Models/Git/Shell.swift: 1 Process() site(s), 0 allowed (new sites)" in out, "a new Process() site fails and is named")
    root = fresh()
    write(root, "MarkView/Models/Workspace/Runner.swift", "let a = Process()\nlet b = Process()\n")
    code, out = run(root)
    check(code == 1 and "[process] MarkView/Models/Workspace/Runner.swift: 2 Process() site(s), 1 allowed (more sites)" in out, "a higher Process() count in a listed file fails")
    root = fresh()
    write(root, "MarkView/Models/Workspace/Runner.swift", "struct Runner {}\n")
    code, out = run(root)
    check(code == 1 and "[process] MarkView/Models/Workspace/Runner.swift: 0 Process() site(s), 1 allowed; the count fell" in out,
          "a lower Process() count fails until the allowance is lowered (no slack)"
    )
    before = (root / "tools/lint/process-allowlist.txt").read_text()
    code, out = run(root, "--tighten")
    after = (root / "tools/lint/process-allowlist.txt").read_text()
    check(code == 0 and "1 MarkView/Models/Workspace/Runner.swift" in before and "Runner.swift" not in after and after.startswith("#"),
          "--tighten lowers the allowance to today's count and keeps the header"
    )
    code, out = run(root)
    check(code == 0, "after --tighten the tree passes")
    root = fresh()
    write(root, "MarkView/Models/Git/Shell.swift", "let p = Process()\n")
    project(root, app_swift(root))
    before = (root / "tools/lint/process-allowlist.txt").read_text()
    code, out = run(root, "--tighten")
    check(code == 1 and "--tighten only lowers the allowance" in out and (root / "tools/lint/process-allowlist.txt").read_text() == before,
          "--tighten refuses to raise an allowance and leaves the list alone"
    )

def clicompletion_ratchet():
    """clicompletion ratchet"""
    root = fresh()
    write(root, "MarkView/Models/AI/Ask.swift", "func ask() async { _ = try? await CLICompletion.run(request) }\n")
    code, out = run(root)
    check(code == 1 and "[clicompletion] MarkView/Models/AI/Ask.swift: 1 CLICompletion.run call(s), 0 allowed (new sites)" in out, "a new CLICompletion.run call outside AIOperation fails")
    root = fresh()
    write(root, "tools/lint/clicompletion-allowlist.txt", "1 MarkView/Models/AI/Ask.swift\n")
    code, out = run(root)
    check(code == 1 and "[clicompletion] MarkView/Models/AI/Ask.swift: 0 CLICompletion.run call(s), 1 allowed; the count fell" in out, "a lower CLICompletion.run count fails until the allowance is lowered")

def assistant_switch_ratchet():
    """assistant-switch ratchet"""
    root = fresh()
    write(root, "MarkView/Models/Workspace/Pick.swift", "func pick(_ tool: CLITool) -> Int {\n    switch tool {\n    case .claude: return 1\n    case .codex, .cline: return 2\n    default: return 0\n    }\n}\nlet same = tool == .antigravity\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and "[assistant-switch] MarkView/Models/Workspace/Pick.swift: 3 assistant literal(s), 0 allowed (new sites)" in out,
          "a switch case or a comparison that names an assistant outside the providers fails and is counted per line"
    )
    root = fresh()
    write(root, "tools/lint/assistant-switch-allowlist.txt", "1 MarkView/Models/Workspace/Pick.swift\n")
    code, out = run(root)
    check(code == 1 and "[assistant-switch] MarkView/Models/Workspace/Pick.swift: 0 assistant literal(s), 1 allowed; the count fell" in out,
          "a lower assistant count fails until the allowance is lowered"
    )
    root = fresh()
    (root / "tools/lint/assistant-switch-allowlist.txt").unlink()
    code, out = run(root)
    check(code == 1 and "[assistant-switch] tools/lint/assistant-switch-allowlist.txt is missing" in out, "a missing assistant allow-list fails")

def workspace_manager_ratchet():
    """workspace-manager ratchet"""
    root = fresh()
    write(root, "MarkView/Views/Workspace/Panel.swift", "struct Panel {\n    @EnvironmentObject private var manager: WorkspaceManager\n}\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and "[workspace-manager] MarkView/Views/Workspace/Panel.swift: 1 @EnvironmentObject WorkspaceManager declaration(s), 0 allowed (new sites)" in out,
          "a new view that takes the whole WorkspaceManager fails"
    )
    check("Tab.swift" not in out, "@ObservedObject and other environment objects are not counted")

def file_size_ratchet():
    """file-size ratchet"""
    root = fresh()
    write(root, "MarkView/Models/Workspace/Big.swift", "let x = 1\n" * 2003)
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and "[file-size] MarkView/Models/Workspace/Big.swift: 3 line(s) beyond 2000, 0 allowed (new sites)" in out,
          "a Swift file longer than the limit fails"
    )
    write(root, "tools/lint/file-size-allowlist.txt", "3 MarkView/Models/Workspace/Big.swift\n")
    code, out = run(root)
    check(code == 0 and "file-size: 3 in 1 file(s), 3 allowed" in out, "a listed oversized file passes while it does not grow")
    write(root, "MarkView/Models/Workspace/Big.swift", "let x = 1\n" * 2010)
    code, out = run(root)
    check(code == 1 and "10 line(s) beyond 2000, 3 allowed (more sites)" in out, "an oversized file that grows fails")

def atomic_write_ratchet():
    """atomic-write ratchet"""
    root = fresh()
    write(root, "MarkView/Models/Workspace/Store.swift", "func save() throws { try text.write(to: url, atomically: true, encoding: .utf8) }\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and "[atomic-write] MarkView/Models/Workspace/Store.swift: 1 direct file write(s), 0 allowed (new sites)" in out, "a new direct file write fails and is named")
    check("CoreFiles.swift" not in out and "Export.swift" not in out, "AtomicFile's own file and a listed export are not reported")
    root = fresh()
    write(root, "MarkView/Models/Workspace/Store.swift", "func save() throws { try data.write(toFile: path, atomically: true) }\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and "[atomic-write] MarkView/Models/Workspace/Store.swift: 1 direct file write(s), 0 allowed (new sites)" in out, "write(toFile:) counts too")
    root = fresh()
    write(root, "MarkView/Models/Workspace/Export.swift", "struct Export {}\n")
    code, out = run(root)
    check(code == 1 and "[atomic-write] MarkView/Models/Workspace/Export.swift: 0 direct file write(s), 1 allowed; the count fell" in out,
          "a converted write fails until the allowance is lowered"
    )
    root = fresh()
    write(root, "MarkView/Models/Workspace/Export.swift", "func a() throws { try x.write(to: u); try y.write(to: v) }\nfunc b() throws { try z.write(to: w) }\n")
    code, out = run(root)
    check(code == 1 and "[atomic-write] MarkView/Models/Workspace/Export.swift: 2 direct file write(s), 1 allowed (more sites)" in out, "a second write line in a listed file fails")

def project_paths_ratchet():
    """project-paths ratchet"""
    root = fresh()
    write(root, "MarkView/Models/Workspace/Store.swift", "func f(root: URL) -> URL { root.appendingPathComponent(\".dde/cache\") }\n// \".dde in a comment does not count\nlet tab = \".markview-terminal-\" + id\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and "[project-paths] MarkView/Models/Workspace/Store.swift: 2 path literal(s), 0 allowed (new sites)" in out,
          "a literal that starts with .dde or .markview- fails and is named, comments are not counted"
    )
    check("CoreFiles.swift" not in out, "ProjectPaths' own file is the allowed home, not counted")
    root = fresh()
    write(root, "MarkView/Models/Workspace/Store.swift", "let help = \"Kept in .dde/workflow/workflow.json\"\nlet name = \"dde\"\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 0, "prose that mentions .dde/ inside a longer sentence is not a path literal")

def app_log_ratchet():
    """app-log ratchet"""
    root = fresh()
    write(root, "MarkView/Models/Workspace/Noisy.swift", "func f() { NSLog(\"Could not save: %@\", name) }\nlet l = Logger(subsystem: \"com.markview.app\", category: \"y\")\n// NSLog( in a comment does not count\nlet ok = AppLog.workspace\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and "[app-log] MarkView/Models/Workspace/Noisy.swift: 2 NSLog or Logger site(s), 0 allowed (new sites)" in out,
          "a new NSLog or Logger(subsystem:) fails and is named, comments are not counted"
    )
    check("AppLog.swift" not in out, "AppLog's own file is the allowed home, not counted")

def silent_decode_sites():
    """silent-decode ratchet (AR-36): what counts"""
    root = fresh()
    write(root, "MarkView/Models/Workspace/Store.swift",
          "func load(_ data: Data) -> Item? { try? JSONDecoder().decode(Item.self, from: data) }\n"
          "// try? decoder.decode(Item.self, from: data) in a comment does not count\n"
          "func ok(_ data: Data) throws -> Item { try JSONDecoder().decode(Item.self, from: data) }\n"
          "func other(_ c: Container) -> Int? { try? c.decodeIfPresent(Int.self, forKey: .n) }\n"
          "func write(_ item: Item) -> Data? { try? JSONEncoder().encode(item) }\n"
          "func cached(_ url: URL) -> Item? { (try? Data(contentsOf: url)).flatMap { StoredJSON.decode(Item.self, from: $0, owner: \"cache\") } }\n"
          "func pref(_ url: URL) -> Item? { guard let d = try? Data(contentsOf: url), let i = PreferenceRecord.decode(Item.self, from: d, name: \"x\") else { return nil }; return i }\n"
    )
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and "[silent-decode] MarkView/Models/Workspace/Store.swift: 1 silent decode site(s), 0 allowed (new sites)" in out,
          "a new try? decode fails and is named; a throwing decode, a comment, decodeIfPresent, try? encode and a try? read followed by StoredJSON.decode or PreferenceRecord.decode are not counted"
    )
    root = fresh()
    write(root, "MarkView/Models/Workspace/Tolerant.swift", "func f(_ c: SingleValueDecodingContainer) -> Bool? { try? c.decode(Bool.self) }\n")
    write(root, "tools/lint/silent-decode-allowlist.txt", "1 MarkView/Models/Workspace/Tolerant.swift  # union decoder: tries each case in turn\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 0 and "silent-decode: 1 in 1 file(s), 1 allowed" in out, "a listed tolerant parse passes while it does not grow")
    write(root, "MarkView/Models/Workspace/Tolerant.swift", "struct Tolerant {}\n")
    code, out = run(root)
    check(code == 1 and "[silent-decode] MarkView/Models/Workspace/Tolerant.swift: 0 silent decode site(s), 1 allowed; the count fell" in out,
          "a converted site fails until the allowance is lowered"
    )
    code, out = run(root, "--tighten")
    check(code == 0, "--tighten lowers the allowance")
    allowed = (root / "tools/lint/silent-decode-allowlist.txt").read_text()
    check("Tolerant.swift" not in allowed, "the lowered list no longer names the file")

def silent_decode_limits():
    """silent-decode ratchet (AR-36): the allowance"""
    root = fresh()
    write(root, "MarkView/Models/Workspace/Tolerant.swift", "func f(_ c: C) -> Bool? { try? c.decode(Bool.self) }\nfunc g(_ c: C) -> Int? { try? c.decode(Int.self) }\n")
    write(root, "tools/lint/silent-decode-allowlist.txt", "1 MarkView/Models/Workspace/Tolerant.swift  # union decoder\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and "[silent-decode] MarkView/Models/Workspace/Tolerant.swift: 2 silent decode site(s), 1 allowed (more sites)" in out,
          "a second try? decode in a listed file fails"
    )
    root = fresh()
    write(root, "Packages/MarkViewCore/Tests/MarkViewCoreTests/SomeTests.swift", "func t() { _ = try? JSONDecoder().decode(Item.self, from: data) }\n")
    code, out = run(root)
    check(code == 0, "a test file is not counted")

def nsalert_in_models_ratchet():
    """nsalert-in-models ratchet (AR-22)"""
    root = fresh()
    write(root, "MarkView/Models/Workspace/Asker.swift", "func f() {\n    let alert = NSAlert()\n    alert.runModal()\n}\nlet style: NSAlert.Style = .warning\n// NSAlert in a comment does not count\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and "[nsalert-in-models] MarkView/Models/Workspace/Asker.swift: 2 NSAlert reference(s), 0 allowed (new sites)" in out,
          "a model that names NSAlert fails and is named, comments are not counted"
    )
    check("AlertPrompts.swift" not in out and "Asks.swift" not in out,
          "the app's one alert, in the views, and a model that mentions NSAlert only in prose are not counted"
    )
    root = fresh()
    write(root, "tools/lint/nsalert-in-models-allowlist.txt", "1 MarkView/Models/Workspace/Gone.swift\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and "[nsalert-in-models] MarkView/Models/Workspace/Gone.swift: 0 NSAlert reference(s), 1 allowed; the count fell" in out,
          "an allowance for an NSAlert that is gone fails until the list is lowered"
    )
