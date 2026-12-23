"""The scenarios about the Cockpit's screens: S5 (happy path), S14 (pictures), S17 (toolbar marks), S18 (the run's name)."""
import os

from scenario_kit import (BIG, ask, check_pictures, done, finish, lines_with, modelled, only_run, opening, plan, propose_and_approve,
                          quit_app, script, step, the_run)


# ---- S5 happy path ------------------------------------------------------------------------------------------------------------

S5_PLAN = plan(
    step("Investigate", [
        {"call": "markview_project", "args": {}},
        {"call": "markview_list_bugs", "args": {}},
        {"call": "markview_create_bug", "args": {"title": "Greeting lacks punctuation", "summary": "greet() returns no exclamation mark."}},
        {"write": "docs/notes.md", "text": "notes\n"},
        {"progress": {"passNumber": 1, "activity": "Investigated", "latestChange": "none", "bugs": [], "fixes": [], "blockers": []}},
        {"complete": {"passed": True, "detail": "Investigation done; one bug filed.", "build": ""}}]),
    step("Verify", [
        {"call": "markview_list_bugs", "args": {}},
        {"progress": {"passNumber": 2, "activity": "Verified", "latestChange": "none", "bugs": [], "fixes": [], "blockers": [],
                      "criteriaResults": [{"criterion": "Every step reported passed.", "met": True, "evidence": "both steps passed"}]}},
        {"complete": {"passed": True, "detail": "Final verification passed.", "build": ""}}]),
    criteria=("Every step reported passed.",))


def s5_script(ctx):
    lines = opening(ctx, "Investigate the fixture and verify it.") + propose_and_approve(ctx)
    return script(lines + finish(ctx, "finished", 150) + quit_app())



def s5_verify(ctx):
    run = only_run(ctx)
    ctx.check("one run record saved", len(ctx.runs()) == 1, "%d records" % len(ctx.runs()))
    if not run:
        return
    check_s5_record(ctx, run)
    check_s5_screen(ctx)
    check_s5_project(ctx)


def check_s5_record(ctx, run):
    statuses = [s["status"] for s in run["steps"]]
    both_passed = run["status"] == "finished" and statuses == ["passed", "passed"]
    seen = (run["status"], statuses)
    ctx.check("run finished with both steps passed", both_passed, "status=%s steps=%s" % seen)
    check_s5_calls(ctx, run)


def check_s5_calls(ctx, run):
    calls = [(e["action"].get("call"), e["result"]["exit"]) for e in ctx.actions() if "call" in e["action"]]
    ctx.check("every allowed MarkView call succeeded (exit 0)", calls and all(c[1] == 0 for c in calls), calls)
    refused = any("refused" in r["detail"] or "violation" in r["detail"] for r in run["results"])
    ctx.check("no refusal and no audit text in the step results", not refused, [r["detail"][:80] for r in run["results"]])
    ctx.check("time was measured (activeSeconds > 5)", (run.get("activeSeconds") or 0) > 5, run.get("activeSeconds"))
    ctx.check("no limit reason, no waiting reason", run["waitingReason"] == "", run["waitingReason"])


def check_s5_screen(ctx):
    end = ctx.dump("dump-end.txt")
    goal = "value=Investigate the fixture and verify it."
    named = any(line.startswith("AXStaticText") and goal in line for line in end.splitlines())
    ctx.check("a plan with no title is named by the first line of the goal", named,
              lines_with(end, "Investigate the fixture")[:3])
    ctx.check("the run screen shows the success outcome", "Success against the stated criteria" in end,
              lines_with(end, "Success", "Finished")[:4])


def check_s5_project(ctx):
    docs = os.path.join(ctx.fx, "docs")
    bugs = os.path.join(ctx.fx, "docs/bugs")
    filed = len(os.listdir(bugs)) == 1 if os.path.isdir(bugs) else False
    ctx.check("the bug the agent filed exists", filed, os.listdir(docs) if os.path.isdir(docs) else "no docs")
    source_changes = ctx.git("status", "--porcelain", "--", "src", "README.md").strip()
    ctx.check("git working tree has no source change", source_changes == "", ctx.git("status", "--porcelain"))


# S14 -----------------------------------------------------------------------------------------------------------------------------

S14_PLAN = plan(
    modelled("Investigate", [
        {"progress": {"passNumber": 1, "activity": "Reading the fixture", "latestChange": "none", "bugs": [], "fixes": [], "blockers": []}},
        ask("Should the greeting use a comma?", options=["comma", "dash"], proposed="comma"),
        {"sleep": 25},
        done("Investigation done.")], "opus"),
    step("Verify", [
        {"progress": {"passNumber": 2, "activity": "Verified", "latestChange": "none", "bugs": [], "fixes": [], "blockers": [],
                      "criteriaResults": [{"criterion": "Every step reported passed.", "met": True, "evidence": "both steps passed"}]}},
        done("Final verification passed.")]))

S14_PICTURES = ["plan-empty", "plan-collapsed", "plan-step-editor", "run-running", "run-finished", "run-steps", "run-questions",
                "run-findings"]


def s14_script(ctx):
    pictures = ["size 1280 900", "wait 1", "snap plan-empty"]
    plan_steps = ["press label:Propose plan", "waitfor 60 label:Review and approve", "wait 1", "snap plan-collapsed"]
    plan_steps += ["press label:Edit step 1", "wait 1", "snap plan-step-editor"]
    approve = ["press label:Review and approve", "waitfor 10 label:Approve and start", "press label:Approve and start"]
    approve += ["wait 12", "snap run-running"]
    tabs = ["snap run-finished"]
    for tab in ("Steps", "Questions", "Findings"):
        tabs += ["press label:%s" % tab, "wait 1", "snap run-%s" % tab.lower()]
    lines = opening(ctx, "Investigate the fixture and verify it.") + pictures + plan_steps + approve
    return script(lines + finish(ctx, "finished", 150) + tabs + quit_app())


def s14_verify(ctx):
    the_run(ctx)
    missing = [n for n in S14_PICTURES if not os.path.exists(os.path.join(ctx.out, n + ".png"))]
    ctx.check("every picture was taken", not missing, missing)


# S18 -----------------------------------------------------------------------------------------------------------------------------

S18_GOAL = "Please check the greeting function in the sample project very carefully and tell me everything that is wrong with it"
S18_TITLE = "Greeting function review"
S18_PLAN = plan(step("Review", [done("Reviewed.")]), title=S18_TITLE)


def s18_script(ctx):
    lines = opening(ctx, S18_GOAL) + [BIG, "wait 1"]
    lines += ["press label:Propose plan", "waitfor 60 label:Review and approve", "wait 2", "snap ti-plan"]
    lines += ["dump %s/dump-plan.txt" % ctx.out]
    lines += ["press label:Review and approve", "waitfor 10 label:Approve and start", "press label:Approve and start"]
    return script(lines + finish(ctx, "finished", 120) + ["snap ti-run"] + quit_app())


def s18_verify(ctx):
    run = only_run(ctx)
    check_s18_record(ctx, run)
    check_s18_screens(ctx)
    check_pictures(ctx, ("ti-plan", "ti-run"))


def check_s18_record(ctx, run):
    plan_saved = (run or {}).get("plan", {})
    kept = plan_saved.get("title") == S18_TITLE and plan_saved.get("goal") == S18_GOAL
    ctx.check("the saved run keeps the assistant's title and the goal as the person typed it", kept,
              {k: plan_saved.get(k) for k in ("title", "goal")})
    ctx.check("the run finished", (run or {}).get("status") == "finished", (run or {}).get("status"))


def check_s18_screens(ctx):
    shown = ctx.dump("dump-plan.txt")
    titled = "value=" + S18_TITLE
    on_plan = any(line.startswith("AXStaticText") and titled in line for line in shown.splitlines())
    ctx.check("the plan screen shows the proposed title", on_plan, lines_with(shown, S18_TITLE)[:3])
    end = ctx.dump("dump-end.txt")
    header = [line for line in end.splitlines() if line.startswith("AXStaticText") and titled in line]
    row = [line for line in end.splitlines() if line.startswith("AXButton") and S18_TITLE in line]
    ctx.check("the run header and the run list row both show the title", bool(header) and bool(row), (header[:1], row[:1]))
    goal_lines = lines_with(end, "Please check the greeting")
    ctx.check("the goal the person typed is not written as the name of the run", not goal_lines, goal_lines[:3])


# S17 -----------------------------------------------------------------------------------------------------------------------------

TOOLBAR = ("Git", "Build & Deployment (⌃⌘D)", "Workflow", "End-to-End QA (⌘8)", "UI Studio (⌘7)", "Copilot Cockpit", "Discussions (⌃⌘I)", "Tasks")


def s17_script(ctx):
    def look(name):
        return ["wait 2", "dump %s/dump-%s.txt" % (ctx.out, name), "snap %s" % name]
    lines = ["wait 2", "key", "openurl " + ctx.fx, "wait 4", "picktitle " + os.path.basename(ctx.fx), "size 1280 900"]
    lines += look("tb-none")
    lines += ["press label:Copilot Cockpit", "waitfor 20 label:Propose plan"] + look("tb-cockpit")
    lines += ["press label:Git"] + look("tb-git-cockpit")
    lines += ["press label:Tasks"] + look("tb-tasks")
    lines += ["press label:Git"] + look("tb-git-again")
    # The first "Close" button of the tab strip belongs to the first tab, the Cockpit.
    lines += ["press label:Close"] + look("tb-cockpit-closed")
    return script(lines + quit_app())


def toolbar_value(ctx, dump, label):
    for line in ctx.dump(dump).splitlines():
        if line.startswith("AXButton | label=%s |" % label):
            return line.rsplit("value=", 1)[1]
    return None



S17_STATES = [
    ("dump-tb-none.txt", "nothing is open", {}),
    ("dump-tb-cockpit.txt", "the Cockpit tab is the current one", {"Copilot Cockpit": "current"}),
    ("dump-tb-git-cockpit.txt", "Git is current, the Cockpit tab stays open", {"Copilot Cockpit": "open", "Git": "current"}),
    ("dump-tb-tasks.txt", "the Tasks area hides both tabs: both are only open", {"Copilot Cockpit": "open", "Git": "open"}),
    ("dump-tb-git-again.txt", "choosing Git again shows its tab", {"Copilot Cockpit": "open", "Git": "current"}),
    ("dump-tb-cockpit-closed.txt", "closing the Cockpit tab clears its mark", {"Git": "current"}),
]


def s17_verify(ctx):
    for dump, title, want in S17_STATES:
        # "Tasks" is an area, not a tab: it has its own selected state and is not part of this mark.
        got = {label: toolbar_value(ctx, dump, label) for label in TOOLBAR if label != "Tasks"}
        ctx.check("%s (%s)" % (title, dump), all((got[label] or "") == want.get(label, "") for label in got), got)
    check_pictures(ctx, ("tb-none", "tb-cockpit", "tb-git-cockpit", "tb-tasks", "tb-git-again", "tb-cockpit-closed"))


SCENARIOS = {
    "S5": {"name": "S5", "title": "happy path, default controls", "seconds": 180, "plans": [S5_PLAN], "script": s5_script,
           "verify": s5_verify},
    "S14": {"name": "S14", "title": "pictures of both screens", "seconds": 220, "plans": [S14_PLAN], "script": s14_script,
            "verify": s14_verify, "during": None},
    "S18": {"name": "S18", "title": "the assistant's title names the run", "seconds": 200, "plans": [S18_PLAN], "script": s18_script,
            "verify": s18_verify, "during": None},
    "S17": {"name": "S17", "title": "toolbar marks of the singleton tabs", "seconds": 120, "plans": [], "script": s17_script,
            "verify": s17_verify, "during": None},
}
