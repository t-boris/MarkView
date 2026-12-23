"""Who owns what: unowned tasks, window wiring and the tasks of the UI Studio parts."""
import subprocess
from pathlib import Path

from harness import app_swift, check, fresh, lint, project, run, says, write


OWNED = (
    "final class Owner {\n"
    "    private let tasks = TaskBag()\n"
    "    private var refresh: Task<Void, Never>?\n"
    "    func stored() {\n"
    "        tasks.store(Task { await work() }, for: \"a\")\n"                       # an argument of store(
    "        tasks.store(\n"
    "            Task { [weak self] in await self?.work() }, for: \"b\")\n"          # the argument on the next line
    "        refresh = Task { await work() }\n"                                       # a property
    "        pending[id] = Task { await work() }\n"                                   # a collection element
    "        let run = Task { await work() }\n"
    "        running.append(run)\n"                                                   # a local that is read again
    "        let timeout = cond ? Task { await work() } : nil\n"
    "        timeout?.cancel()\n"                                                     # a conditional initializer, read again
    "    }\n"
    "    func awaited() async -> Int {\n"
    "        let value = await Task.detached(priority: .utility) { heavy() }.value\n"
    "        _ = await Task.detached {\n"
    "            heavy()\n"
    "        }\n"
    "        .value\n"                                                                # awaited, the chain on the next line
    "        return value\n"
    "    }\n"
    "    func justified() {\n"
    "        Task { @MainActor in lastError = message } // task: one hop to the main actor, touches a process-wide store only\n"
    "        // task: a Finder hand-off that finishes in one call and touches nothing of this window\n"
    "        Task { await Shared.open(url) }\n"
    "        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Shared.tick() } // task: process-wide, no window state\n"
    "    }\n"
    "    func started() -> Task<Void, Never> {\n"                              # a return type is not a start; the returned task is owned
    "        return Task { await work() }\n"
    "    }\n"
    "    func hops() {\n"
    "        Task { @MainActor in self.apply(data) }\n"                              # no await: it finishes in one turn
    "        Task { [weak self] in self?.apply() }\n"
    "    }\n"
    "    // Task { await work() } in a comment, and \"Task { await work() }\" and \"Timer.scheduledTimer(\" in a string, are not code\n"
    "    let text = \"Task { await work() } Task.detached { } .asyncAfter(\"\n"
    "    struct Task { }\n"
    "}\n")

UNOWNED = (
    "final class Loose {\n"
    "    func fireAndForget() {\n"
    "        Task { await work() }\n"                                                  # a statement: nobody can cancel it
    "        Task.detached(priority: .utility) { heavy() }\n"
    "        _ = Task { await work() }\n"                                              # thrown away
    "        let never = Task { await work() }\n"                                      # a local that is never read again
    "        Button { Task { await work() } }\n"
    "        // task:\n"
    "        Task { await work() }\n"                                                  # a marker without a reason is none
    "        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in tick() }\n"
    "        refresh = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in tick() }\n"   # a timer is never stored
    "        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { tick() }\n"
    "        let before = 1\n"
    "        Task { await work() }\n"                                                  # not stored: the line above is another statement
    "        Task { @MainActor in await self.apply() }\n"                            # it suspends, so it is not a hop
    "    }\n"
    "}\n")

# Line and kind of every site in UNOWNED.
UNOWNED_SITES = ((3, "task"), (4, "detached"), (5, "task"), (6, "task"), (7, "task"), (9, "task"), (10, "timer"), (11, "timer"), (12, "after"), (14, "task"), (15, "task"))

def unowned_task_owned():
    """unowned-task ratchet (AR-19): what is owned"""
    root = fresh()
    write(root, "MarkView/Models/Workspace/Owner.swift", OWNED)
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 0 and "unowned-task: 0 in 0 file(s), 0 allowed" in out,
          "a task that is stored, awaited in place, never suspends or is justified by `// task: why`, and one in a comment or a string, is not a site"
    )

def unowned_task_sites():
    """unowned-task ratchet (AR-19): what counts"""
    root = fresh()
    write(root, "MarkView/Models/Workspace/Loose.swift", UNOWNED)
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and "[unowned-task] MarkView/Models/Workspace/Loose.swift: 11 unowned task site(s), 0 allowed (new sites)" in out,
          "unowned Task, Task.detached, discarded and unread tasks, a Task that suspends, a marker without a reason, Timer and asyncAfter fail and are counted"
    )
    done = subprocess.run([str(Path(lint).parent / "task-ownership.sh"), "--root", str(root), "--sites"], stdout=subprocess.PIPE, text=True)
    check(done.stdout.splitlines() == [f"MarkView/Models/Workspace/Loose.swift:{n}: {kind}" for n, kind in UNOWNED_SITES],
          "--sites names every unowned site with its line and kind"
    )

def unowned_task_ratchet():
    """unowned-task ratchet (AR-19): the allowance"""
    root = fresh()
    write(root, "MarkView/Models/Workspace/Loose.swift", "func f() { Task { await work() } }\n")
    write(root, "tools/lint/unowned-task-allowlist.txt", "1 MarkView/Models/Workspace/Loose.swift\n")
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 0 and "unowned-task: 1 in 1 file(s), 1 allowed" in out, "a listed unowned site is allowed")
    write(root, "MarkView/Models/Workspace/Loose.swift", "func f() { Task { await work() }; Task { await other() } }\n")
    code, out = run(root)
    check(code == 1 and "[unowned-task] MarkView/Models/Workspace/Loose.swift: 2 unowned task site(s), 1 allowed (more sites)" in out, "a second unowned site in a listed file fails")
    write(root, "MarkView/Models/Workspace/Loose.swift", "func f() { tasks.store(Task { await work() }, for: \"a\") }\n")
    code, out = run(root)
    check(code == 1 and "[unowned-task] MarkView/Models/Workspace/Loose.swift: 0 unowned task site(s), 1 allowed; the count fell" in out,
          "an owned site lowers the count and fails until the allowance is lowered (no slack)"
    )
    code, out = run(root, "--tighten")
    code2, out2 = run(root)
    check(code == 0 and code2 == 0 and "Loose.swift" not in (root / "tools/lint/unowned-task-allowlist.txt").read_text(), "--tighten drops the converted file from the list")

def window_wiring_hooks():
    """window-wiring (AR-17): hooks"""
    root = fresh()
    write(root, "MarkView/Models/Workspace/Hooked.swift", (
        "final class Hooked {\n    var onTimer: () -> Void = {}\n    var onBranch: ((String) -> Void)?\n    var openFile: (@MainActor (URL, Int?) -> Void)?\n}\n"
        "protocol Link: AnyObject {\n    var onOutput: ((Data) -> Void)? { get set }\n}\n"
    ))
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and says(out, "[window-wiring] MarkView/Models/Workspace/Hooked.swift: 4 closure wiring propert(ies)", "0 allowed (new sites)"),
          "a `var` of function type in a class, and a settable one in a protocol, fail and are counted per declaration"
    )
    write(root, "tools/lint/window-wiring-hooks.txt", "4 MarkView/Models/Workspace/Hooked.swift\n")
    code, out = run(root)
    check(code == 0 and "window-wiring (hooks): 4 in 1 file(s), 4 allowed" in out, "a listed hook passes while the count does not rise")
    write(root, "MarkView/Models/Workspace/Hooked.swift", "final class Hooked {\n    let onTimer: () -> Void\n    init(onTimer: @escaping () -> Void) { self.onTimer = onTimer }\n}\n")
    code, out = run(root)
    check(code == 1 and says(out, "[window-wiring] MarkView/Models/Workspace/Hooked.swift: 0 closure wiring propert(ies)", "the count fell"),
          "a hook turned into an initializer parameter fails until the allowance is lowered"
    )
    code, out = run(root, "--tighten")
    check(code == 0 and "Hooked.swift" not in (root / "tools/lint/window-wiring-hooks.txt").read_text(), "--tighten drops the converted hook from the list")

def window_wiring_references():
    """window-wiring (AR-17): back-references and views"""
    root = fresh()
    write(root, "MarkView/Models/Workspace/Holder.swift", (
        "final class Holder {\n    weak var workspace: WorkspaceManager?\n    let tabs: TabsController\n"
        "    init(tabs: TabsController) { self.tabs = tabs }\n}\n"
        "@MainActor\nprotocol NeedsWindow: AnyObject {\n    var controlWorkspace: WorkspaceManager { get }\n}\n"
        "final class Maker {\n    func make(session: Session, task: Task?) {\n        session.host = self\n        task?.presenter = self\n    }\n}\n"
    ))
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and says(out, "[window-wiring] MarkView/Models/Workspace/Holder.swift: 4 reference(s) to the window's WorkspaceManager", "0 allowed (new sites)"),
          "a property of type WorkspaceManager, a protocol that returns it and `x.host = self` after construction fail and are counted"
    )
    root = fresh()
    write(root, "MarkView/Views/Workspace/Writer.swift", (
        "struct Writer {\n    func f(workspaceManager: WorkspaceManager, window: NSWindow) {\n"
        "        workspaceManager.research.pdfExporter = { [weak self] text, name in self?.export(text, name) ?? false }\n"
        "        workspaceManager.insight.page = self\n        workspaceManager.hostWindow = window\n        let n = workspaceManager.flow.features\n    }\n}\n"
    ))
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 1 and says(out, "[window-wiring] MarkView/Views/Workspace/Writer.swift: 2 hook(s) a view writes into the window's models", "0 allowed (new sites)"),
          "a view that assigns a closure or itself to a part of the manager fails; storing a window or reading the manager does not count"
    )
    root = fresh()
    (root / "tools/lint/window-wiring-hooks.txt").unlink()
    code, out = run(root)
    check(code == 1 and "[window-wiring] tools/lint/window-wiring-hooks.txt is missing" in out, "a missing window-wiring allow-list fails")

def studio_good_part(root):
    """studio-part-tasks (AR-16): what passes"""
    write(root, "MarkView/Models/UIStudio/UIStudioGoodPart.swift", (
        "@MainActor\n"
        "final class StudioGoodPart {\n"
        "    /// Unowned: the session owns this part. A task of this part starts through `session.startPartTask`.\n"
        "    unowned let session: StudioSession\n"
        "    private(set) var pickTask: Task<Void, Never>?\n"                                      # a property type is not a start
        "    func start() {\n"
        "        pickTask = session.startPartTask { session in await session.awaitWork() }\n"
        "        let hashes = await Task.detached { heavy() }.value\n"                              # detached work holds values only
        "        Task { @MainActor in lastError = message } // task: one hop that never suspends and holds nothing of the session\n"
        "        // task: a callback's hop onto the main actor; it finishes in one turn\n"
        "        Task { @MainActor in session.progress(activity) }\n"
        "        // Task { await self.work() } in a comment, and \"Task { }\" in a string, are not code\n"
        "        let text = \"Task { await work() } DispatchQueue.main.asyncAfter(\"\n"
        "    }\n"
        "}\n"
    ))
    write(root, "MarkView/Models/UIStudio/UIStudioNotAPart.swift", (
        "final class StudioNotAPart {\n"
        "    private var run: Task<Void, Never>?\n"
        "    func start() { run = Task { await work() } }\n"                                        # no `unowned let session`: not a part
        "}\n"
    ))
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 0 and "studio-part-tasks" in out,
          "a part that starts its tasks with session.startPartTask, a justified hop, a detached task and a property type, and a file that is not a part, pass studio-part-tasks"
    )

def studio_bad_part(root):
    """studio-part-tasks (AR-16): what fails, in the tree that passed"""
    write(root, "MarkView/Models/UIStudio/UIStudioBadPart.swift", (
        "@MainActor\n"
        "final class StudioBadPart {\n"
        "    unowned let session: StudioSession\n"                                                  # 3: no `/// Unowned:` line above
        "    func start() {\n"
        "        Task { [weak self] in await self?.run() }\n"                                       # 5: holds the part, not the session
        "        Task(priority: .utility) { await self.run() }\n"                                   # 6
        "        Task @MainActor { self.apply() }\n"                                                # 7
        "        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.tick() }\n"             # 8
        "        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in self.tick() }\n"   # 9
        "        // task:\n"
        "        Task { await self.run() }\n"                                                       # 11: a reason is required
        "    }\n"
        "}\n"
    ))
    project(root, app_swift(root))
    code, out = run(root)
    reported = {line.split(" ")[3] for line in out.splitlines() if line.startswith("  [studio-part-tasks]")}
    check(code == 1 and reported == {f"MarkView/Models/UIStudio/UIStudioBadPart.swift:{n}:" for n in (3, 5, 6, 7, 8, 9, 11)},
          "a part with a bare Task, Timer, asyncAfter or DispatchQueue.main start, an empty `// task:` and an `unowned let session` without its `/// Unowned:` line fails studio-part-tasks with file and line"
    )
    check("GoodPart.swift" not in out and "NotAPart.swift" not in out, "the good part and the file that is not a part are not reported")

def studio_part_tasks():
    """studio-part-tasks (AR-16)"""
    root = fresh()
    studio_good_part(root)
    studio_bad_part(root)
