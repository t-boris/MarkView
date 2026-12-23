"""What every Cockpit end-to-end scenario is written with: plan and probe-script builders, and readers of what a run left behind."""
import json, os

AGENT = "Claude Code"
ASK = "markview_cockpit_ask"


# ---- plan and script builders ---------------------------------------------------------------------------------------------

def step(title, actions, condition="The step reports passed with its evidence."):
    assignment = "Work as scripted.\nE2E: " + json.dumps(actions)
    fields = {"title": title, "agent": AGENT, "assignment": assignment, "completionCondition": condition}
    return dict(fields, isPrerequisite=False, qaScenarioID="")


def with_criteria_evidence(last, criteria):
    """The plan's last step is its final verification, which passes only with evidence for every success criterion: the scripted
    agent reports it before it completes, unless the scenario already scripts its own."""
    head, scripted = last["assignment"].split("E2E: ", 1)
    actions = json.loads(scripted)
    if any("criteriaResults" in action.get("progress", {}) for action in actions):
        return last
    completes = [index for index, action in enumerate(actions) if "complete" in action]
    if not completes:
        return last
    results = [{"criterion": c, "met": True, "evidence": "scripted run"} for c in criteria]
    report = {"passNumber": 1, "activity": "Verified", "latestChange": "none", "bugs": [], "fixes": [], "blockers": []}
    evidence = {"progress": dict(report, criteriaResults=results)}
    actions.insert(completes[0], evidence)
    return dict(last, assignment=head + "E2E: " + json.dumps(actions))


def plan(*steps, criteria=("Every step reported passed.",), title=None):
    """A plan as the fake planner answers it. `title` is the assistant's name for the flow; left out, the answer has none."""
    steps = list(steps[:-1]) + [with_criteria_evidence(steps[-1], criteria)]
    answer = {"scenarios": [], "steps": list(steps), "successCriteria": list(criteria), "unavailableOutcomes": [], "alternatives": []}
    if title is not None:
        answer["title"] = title
    return answer


def opening(ctx, goal, controls=()):
    """Open the fixture, the Cockpit tab, write the goal and set controls. `controls`: probe lines."""
    lines = ["wait 2", "key", "openurl " + ctx.fx, "wait 4", "picktitle " + os.path.basename(ctx.fx)]
    lines += ["press label:Copilot Cockpit", "waitfor 20 label:Propose plan"]
    lines += ["settext role:AXTextArea#0 | " + goal, "value role:AXTextArea#0"]
    lines += list(controls)
    lines += ["dump %s/dump-controls.txt" % ctx.out]
    return lines


def propose_and_approve(ctx, tag=""):
    lines = ["press label:Propose plan", "waitfor 60 label:Review and approve"]
    lines += ["dump %s/dump-plan%s.txt" % (ctx.out, tag)]
    lines += ["press label:Review and approve", "waitfor 10 label:Approve and start", "press label:Approve and start"]
    return lines


# A window tall enough for the whole run screen: the radio and switch panels sit below the fold of a 900 px window, and a lazy grid
# keeps what is not on the screen out of the accessibility tree, so the checks that read their text need the full height.
BIG = "size 2200 2400"

PHASES = {"finished": "Finished", "stopped": "Stopped", "paused": "Paused", "interrupted": "Interrupted", "needs": "Needs you"}


def finish(ctx, status_label, seconds, tag=""):
    """Wait for the run screen's status chip, then take the picture of the tab and quit."""
    return ["waitfor %d has:%s" % (seconds, PHASES[status_label]), "wait 3", "dump %s/dump-end%s.txt" % (ctx.out, tag)]


def quit_app():
    return ["terminate"]


def script(lines):
    return "\n".join(lines) + "\n"


def only_run(ctx):
    runs = ctx.runs()
    return runs[-1] if runs else None


def step_detail(run, index):
    return run["steps"][index].get("detail", "") if run else ""


def modelled(title, actions, model):
    return dict(step(title, actions), model=model)


def done(detail="Done."):
    return {"complete": {"passed": True, "detail": detail, "build": ""}}


def ask(question, **extra):
    return {"call": ASK, "args": dict({"question": question}, **extra)}


def the_run(ctx):
    run = only_run(ctx)
    finished = bool(run) and run["status"] == "finished" and all(x["status"] == "passed" for x in run["steps"])
    ctx.check("the run finished, every step passed", finished,
              (run["status"], [x["status"] for x in run["steps"]]) if run else "no run record")
    return run


# ---- evidence readers ------------------------------------------------------------------------------------------------------

def events_of(run):
    return (run or {}).get("events") or []


def kinds_and_texts(run):
    return [(e.get("kind"), e.get("text") or "") for e in events_of(run)]


def statuses_of(run):
    return [x["status"] for x in (run or {}).get("steps", [])]


def conversation_of(run):
    return (run or {}).get("conversation") or {}


def lines_with(text, *needles):
    return [line for line in text.splitlines() if any(needle in line for needle in needles)]


def step_starts(ctx):
    return [e for e in ctx.agent_log() if e.get("event") == "step start"]


def read_text(path):
    with open(path) as f:
        return f.read()


def json_lines(path):
    if not os.path.exists(path):
        return []
    with open(path) as f:
        return [json.loads(line) for line in f]


def check_pictures(ctx, names):
    for name in names:
        ctx.check("picture " + name, os.path.exists(os.path.join(ctx.out, name + ".png")), "")
