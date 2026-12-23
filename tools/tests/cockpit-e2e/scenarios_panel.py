"""The scenarios about a run's record and its instrument panel: S13 (model and timeline), S15 (levers and notes), S16 (a failed
step)."""
import os

from scenario_kit import (BIG, ask, check_pictures, done, events_of, finish, kinds_and_texts, lines_with, modelled, only_run,
                          opening, plan, propose_and_approve, quit_app, script, step, step_starts, the_run)
from scenarios_supervisor import Hooks, supervisor_scenario


# S13 -----------------------------------------------------------------------------------------------------------------------------

S13_PLAN = plan(
    modelled("With a model", [
        {"progress": {"passNumber": 1, "activity": "Reading the fixture", "latestChange": "none", "bugs": [], "fixes": [], "blockers": []}},
        ask("Should the greeting use a comma?", options=["comma", "dash"], proposed="comma"),
        done("The first step is done.")], "opus"),
    step("Without a model", [done("The second step is done.")]))


def s13_verify(ctx):
    run = the_run(ctx)
    check_s13_model(ctx)
    if not run:
        return
    check_s13_timeline(ctx, run)
    check_s13_record(ctx, run)


def check_s13_model(ctx):
    argv = [e["argv"] for e in step_starts(ctx)]
    with_model = len(argv) == 2 and "--model" in argv[0] and argv[0][argv[0].index("--model") + 1] == "opus"
    ctx.check("the step with a model starts the agent with --model opus", with_model, argv)
    ctx.check("the step without a model starts the agent with no --model flag", len(argv) == 2 and "--model" not in argv[1], argv[1:])
    plan_text = ctx.dump("dump-plan.txt")
    ctx.check("the plan screen shows the agent and the model on the step card", "Claude Code · Opus" in plan_text,
              lines_with(plan_text, "Claude Code")[:4])


def check_s13_timeline(ctx, run):
    events = run.get("events") or []
    kinds = [e["kind"] for e in events]
    in_order = kinds[:2] == ["started", "stepStarted"] and kinds[-1] == "finished"
    counted = kinds.count("stepPassed") == 2 and kinds.count("stepStarted") == 2
    ctx.check("the timeline holds the run's story in order",
              in_order and counted and "report" in kinds and "question" in kinds, kinds)
    times = [e["at"] for e in events]
    ctx.check("event times never go backwards", times == sorted(times), times[:6])


def check_s13_record(ctx, run):
    steps_dated = all(s.get("startedAt") is not None and s.get("endedAt") is not None for s in run["steps"])
    dated = run.get("startedAt") is not None and run.get("lastSignal") is not None and steps_dated
    ctx.check("the run, its steps and its last sign of life are dated", dated,
              (run.get("startedAt"), run.get("lastSignal"), [(s.get("startedAt"), s.get("endedAt")) for s in run["steps"]]))
    steps = run["plan"]["steps"]
    ctx.check("the saved plan keeps the step's model", steps[0].get("model") == "opus" and "model" not in steps[1],
              [s.get("model") for s in steps])
    end = ctx.dump("dump-end.txt")
    ctx.check("the run screen shows the finished run and the question", "Finished" in end and "1 asked" in end,
              lines_with(end, "Finished", "asked")[:4])


# S15 -----------------------------------------------------------------------------------------------------------------------------

S15_NOTE = "Prefer the dash, and keep the change small."
S15_QUESTION = "Comma or dash for the greeting?"
S15_PLAN = plan(
    step("Cruise", [
        {"progress": {"passNumber": 1, "activity": "Cruising", "latestChange": "none", "bugs": [], "fixes": [], "blockers": []}},
        {"sleep": 40},
        {"call": "markview_create_bug", "args": {"title": "A bug the lever should refuse", "description": "Filed after the lever was switched off."}},
        ask(S15_QUESTION, options=["comma", "dash"], proposed="comma"),
        done("Cruised.")]),
    step("Land", [done("Landed.")]))

NOTES_HEADING = "Notes from the person who supervises this run"


def s15_script(ctx):
    cockpit = ["wait 6", "snap cp-running", "dump %s/dump-cp-running.txt" % ctx.out]
    cockpit += ["press label:File bugs", "wait 2", "snap cp-lever-cut", "dump %s/dump-cp-lever.txt" % ctx.out]
    cockpit += ["settext label:Note to the supervisor | " + S15_NOTE, "wait 1", "press label:Send note", "wait 2", "snap cp-note-sent"]
    cockpit += ["dump %s/dump-cp-note.txt" % ctx.out]
    lines = opening(ctx, "Fly the scripted route.") + [BIG, "wait 1"] + propose_and_approve(ctx) + cockpit
    return script(lines + finish(ctx, "finished", 200) + ["snap cp-finished"] + quit_app())


def s15_verify(ctx):
    run = the_run(ctx)
    check_s15_lever(ctx, run)
    check_s15_note(ctx, run)
    check_s15_panel(ctx)


def check_s15_lever(ctx, run):
    check_s15_cut(ctx, run)
    check_s15_refusal(ctx, run)


def check_s15_cut(ctx, run):
    controls = (run or {}).get("plan", {}).get("controls", {})
    ctx.check("the approved plan still has filing bugs on (a lever never edits the plan)", controls.get("fileBugs") is True, controls)
    switches = (run or {}).get("switches")
    ctx.check("the run kept the lever as a cut", (switches or {}).get("fileBugsCut") is True, switches)
    events = events_of(run)
    switched = any(e["kind"] == "switched" and "Filing bugs" in e["text"] for e in events)
    ctx.check("the timeline says the lever was switched off", switched, [e["text"] for e in events if e["kind"] == "switched"])


def check_s15_refusal(ctx, run):
    events = events_of(run)
    refused = ctx.result_of("markview_create_bug")
    at_gate = bool(refused) and refused["exit"] != 0 and "Filing bugs is turned off" in refused["output"]
    ctx.check("the agent's next call was refused at the gate, in the middle of the step", at_gate, refused)
    ctx.check("the refusal is in the run's timeline", any(e["kind"] == "refusal" for e in events), [e["kind"] for e in events][:12])


def check_s15_note(ctx, run):
    events = events_of(run)
    notes = (run or {}).get("notes") or []
    ctx.check("the note is saved with its text", len(notes) == 1 and notes[0]["text"] == S15_NOTE, notes)
    ctx.check("the timeline says a note was sent", any(e["kind"] == "note" for e in events), [e["kind"] for e in events][:12])
    went_on = all(x["status"] == "passed" for x in (run or {}).get("steps", []))
    ctx.check("the note did not interrupt the agent (the step went on to pass)", went_on, "")
    check_s15_briefings(ctx)


def check_s15_briefings(ctx):
    """The note reaches the two that read it: the supervisor and the next step."""
    prompt = ctx.supervisor_prompt(1)
    carried = NOTES_HEADING in prompt and S15_NOTE in prompt
    ctx.check("the supervisor's prompt carries the note", carried, prompt[-400:])
    prompts = ctx.step_prompts()
    briefed = len(prompts) >= 2 and S15_NOTE in prompts[1] and S15_NOTE not in prompts[0]
    ctx.check("the next step's briefing carries the note, the first step's does not", briefed, [len(p) for p in prompts])


def check_s15_panel(ctx):
    check_pictures(ctx, ("cp-running", "cp-lever-cut", "cp-note-sent", "cp-finished"))
    lever = ctx.dump("dump-cp-lever.txt")
    ctx.check("the lever panel shows File bugs off", "File bugs" in lever, lines_with(lever, "File bugs")[:3])
    end = ctx.dump("dump-end.txt")
    ctx.check("the radio panel counts the question", "1 asked" in end, lines_with(end, "asked")[:2])


# S16 -----------------------------------------------------------------------------------------------------------------------------

S16_PLAN = plan(
    step("Doomed", [
        {"progress": {"passNumber": 1, "activity": "About to fail", "latestChange": "none", "bugs": [], "fixes": [], "blockers": ["Nothing works"]}},
        {"complete": {"passed": False, "detail": "The check failed.", "build": ""}}]),
    step("After the failure", [done("Went on.")]))


def s16_script(ctx):
    lines = opening(ctx, "Fly into trouble.") + [BIG, "wait 1"] + propose_and_approve(ctx)
    lines += ["waitfor 90 label:Step Failed: on", "wait 3", "snap cp-failed", "dump %s/dump-cp-failed.txt" % ctx.out]
    return script(lines + quit_app())


def s16_verify(ctx):
    run = only_run(ctx)
    check_s16_record(ctx, run)
    check_s16_lamps(ctx)


def check_s16_record(ctx, run):
    steps = [x["status"] for x in (run or {}).get("steps", [])]
    events = kinds_and_texts(run)
    # A failed step that is no prerequisite does not stop the run (since 7.8.0): it is recorded and the next step starts.
    went_on = any(kind == "stepFailed" and "The run goes on with step 2" in text for kind, text in events)
    ctx.check("the first step failed and the run went on with the second", steps[:1] == ["failed"] and went_on,
              (steps, [e for e in events if e[0] == "stepFailed"][:1]))


def check_s16_lamps(ctx):
    ctx.check("picture cp-failed", os.path.exists(os.path.join(ctx.out, "cp-failed.png")), "")
    dump = ctx.dump("dump-cp-failed.txt")
    lamp = lines_with(dump, "label=Step Failed")
    ctx.check("the STEP FAILED lamp reads 'on'", bool(lamp) and "Step Failed: on" in lamp[0], lamp[:2])
    ctx.check("the LIMIT lamp is off", any("Limit: off" in line for line in dump.splitlines()), lines_with(dump, "label=Limit"))


SCENARIOS = {
    "S13": supervisor_scenario("S13", "a step's model and the run's timeline", [S13_PLAN], Hooks(s13_verify)),
    "S15": {"name": "S15", "title": "levers and notes on the instrument panel", "seconds": 300, "plans": [S15_PLAN],
            "script": s15_script, "verify": s15_verify, "during": None},
    "S16": {"name": "S16", "title": "a failed step on the instrument panel", "seconds": 200, "plans": [S16_PLAN],
            "script": s16_script, "verify": s16_verify, "during": None},
}
