"""The scenarios about an agent that does not behave: it never starts, stops reporting or ends its command (S19-S24)."""
from scenario_kit import (BIG, done, events_of, kinds_and_texts, only_run, opening, plan, propose_and_approve, quit_app, script, step,
                          step_starts)


# S21, S22 ------------------------------------------------------------------------------------------------------------------------
# The agent never takes its assignment (BUG-150): no call to MarkView. S21: its terminal is silent as well (3 minutes).
# S22: its screen keeps repainting (20 minutes; long by nature, run it by name).

NOT_STARTED = "The agent did not start on its assignment"
S21_PLAN = plan(step("Idle", [{"sleep": 1700}, done("Woke up.")]))
S22_PLAN = plan(step("Repaints", [{"chatter": 1700}, done("Woke up.")]))



def not_started_scenario(name, title, plan_, wait, words):
    def run_script(ctx):
        lines = opening(ctx, "Work the scripted step.") + [BIG, "wait 1"] + propose_and_approve(ctx)
        return script(lines + ["wait %d" % wait, "dump %s/dump-idle.txt" % ctx.out] + quit_app())

    def verify(ctx):
        check_not_started(ctx, words)
    scenario = {"name": name, "title": title, "seconds": wait + 110, "plans": [plan_]}
    return dict(scenario, script=run_script, verify=verify, during=None)


def check_not_started(ctx, words):
    events = kinds_and_texts(only_run(ctx))
    paused = [text for kind, text in events if kind == "paused" and text.startswith(NOT_STARTED)]
    ctx.check("the attempt was ended by Cockpit: " + words, len(paused) >= 1 and words in paused[0],
              [e for e in events if e[0] == "paused"])
    check_retried(ctx, events)


# S23, S24 ------------------------------------------------------------------------------------------------------------------------
# An agent that took its step, reported once and then makes no call while its screen keeps repainting (DEC-041). After 20
# minutes Cockpit asks it in its terminal for a report. S23: the agent goes on when asked and completes the step.
# S24: it does not answer, and is interrupted 20 minutes after the question. Long by nature: run them by name.

STARTED = {"progress": {"passNumber": 1, "activity": "Started", "latestChange": "none", "bugs": [], "fixes": [], "blockers": []}}
REMINDED = "Cockpit asked it in its terminal to report or to complete the step."
S23_PLAN = plan(step("Answers", [STARTED, {"await_input": 2400}, done("Completed after Cockpit asked.")]))
S24_PLAN = plan(step("Deaf", [STARTED, {"chatter": 3000}, done("Woke up.")]))
# S19: the same with a silent terminal (an idle Claude Code prints nothing; BUG-148): asked, then interrupted.
S19_PLAN = plan(step("Silent", [STARTED, {"sleep": 3000}, done("Woke up.")]))


def reminder_scenario(name, title, plan_, wait, verify_more):
    def run_script(ctx):
        lines = opening(ctx, "Work the scripted step.") + [BIG, "wait 1"] + propose_and_approve(ctx)
        return script(lines + ["wait %d" % wait, "dump %s/dump-reminded.txt" % ctx.out] + quit_app())

    def verify(ctx):
        check_reminder(ctx, verify_more)
    scenario = {"name": name, "title": title, "seconds": wait + 110, "plans": [plan_]}
    return dict(scenario, script=run_script, verify=verify, during=None)


def timed_events(run):
    return [(e.get("kind"), e.get("text") or "", e.get("at") or 0) for e in events_of(run)]


def check_reminder(ctx, verify_more):
    """The one question Cockpit puts to a quiet agent; `verify_more` checks what came of it."""
    run = only_run(ctx)
    events = timed_events(run)
    started = next((at for kind, _, at in events if kind == "stepStarted"), 0)
    asked = [(text, at) for kind, text, at in events if kind == "note" and text.endswith(REMINDED)]
    once = len(asked) == 1 and 1200 <= asked[0][1] - started <= 1290
    ctx.check("Cockpit asked the agent once, 20 minutes after its last call", once,
              [(text, round(at - started)) for text, at in asked])
    verify_more(ctx, run, events, asked[0][1] if asked else 0)


def s23_more(ctx, run, events, asked):
    log = ctx.agent_log()
    typed = [e.get("result", {}).get("typed", "") for e in log if "typed" in (e.get("result") or {})]
    ctx.check("the line reached the agent's terminal as its next message",
              len(typed) == 1 and typed[0].startswith("Cockpit: no report from this step"), typed)
    check_went_on(ctx, run, events)


def check_went_on(ctx, run, events):
    statuses = [x.get("status") for x in (run or {}).get("steps") or []]
    kinds = [k for k, _, _ in events]
    ctx.check("the agent went on and the run finished with the step passed",
              (run or {}).get("status") == "finished" and statuses == ["passed"], ((run or {}).get("status"), kinds))
    ctx.check("nothing was interrupted", not any(kind in ("paused", "recovered") for kind, _, _ in events), kinds)


def s24_more(ctx, run, events, asked):
    stopped = "The agent stopped reporting: it made no call to MarkView for 4"
    paused = [(text, at) for kind, text, at in events if kind == "paused" and text.startswith(stopped)]
    interrupted = len(paused) == 1 and 1200 <= paused[0][1] - asked <= 1290
    seen = [(text[:90], round(at - asked)) for text, at in paused] or [e for e in events if e[0] == "paused"]
    ctx.check("the attempt was interrupted 20 minutes after the question", interrupted, seen)
    check_retried(ctx, [e[:2] for e in events])


def check_retried(ctx, events):
    retried = any(kind == "recovered" and "retrying step 1" in text for kind, text in events)
    ctx.check("the interruption left nothing behind and the step was retried", retried, [e for e in events if e[0] == "recovered"])
    starts = step_starts(ctx)
    ctx.check("the agent was given the step again in a new terminal", len(starts) == 2, len(starts))


# S20 -----------------------------------------------------------------------------------------------------------------------------
# The agent's command ends without a report and leaves the terminal at its shell (a CLI that refuses to start, BUG-149).

S20_WORDS = "E2E agent refuses to go on"
S20_REASON = "The agent's command ended and left its terminal at the shell prompt without reporting a result."
S20_PLAN = plan(step("Leaves", [{"quit": S20_WORDS}, done("Never said.")]))


def s20_script(ctx):
    lines = opening(ctx, "Work the scripted step.") + [BIG, "wait 1"] + propose_and_approve(ctx)
    return script(lines + ["wait 150", "dump %s/dump-ended.txt" % ctx.out] + quit_app())


def s20_verify(ctx):
    run = only_run(ctx)
    check_s20_pause(ctx, run)
    check_s20_retry(ctx, run)


def check_s20_pause(ctx, run):
    events = kinds_and_texts(run)
    paused = [text for kind, text in events if kind == "paused" and text.startswith(S20_REASON)]
    ctx.check("both attempts were ended by Cockpit with the reason", len(paused) == 2, [e for e in events if e[0] == "paused"])
    # The run's event list shortens a long text; the pause itself keeps it whole.
    waiting = (run or {}).get("waitingReason") or ""
    quoted = waiting.startswith(S20_REASON + " The terminal's last lines:") and S20_WORDS in waiting
    ctx.check("the pause quotes what the terminal showed", quoted, waiting[-200:])


def check_s20_retry(ctx, run):
    events = kinds_and_texts(run)
    retries = [1 for kind, text in events if kind == "recovered" and "retrying step 1" in text]
    ctx.check("the first interruption was retried once, the second left the run paused for the person",
              len(retries) == 1 and (run or {}).get("status") == "paused",
              ((run or {}).get("status"), [e for e in events if e[0] == "recovered"]))
    starts = step_starts(ctx)
    ctx.check("the agent was started twice", len(starts) == 2, len(starts))


SCENARIOS = {
    "S20": {"name": "S20", "title": "an agent command that ends without a report", "seconds": 260, "plans": [S20_PLAN],
            "script": s20_script, "verify": s20_verify, "during": None},
    "S21": not_started_scenario("S21", "an agent that never takes its step, silent terminal", S21_PLAN, 260,
                                "nothing was printed in its terminal"),
    "S22": not_started_scenario("S22", "an agent that never takes its step, repainting screen", S22_PLAN, 1290,
                                "it made no call to MarkView in the 2"),
    "S23": reminder_scenario("S23", "an agent that stopped reporting is asked in its terminal and goes on", S23_PLAN, 1330, s23_more),
    "S24": reminder_scenario("S24", "an agent that does not answer the question is interrupted and retried", S24_PLAN, 2560, s24_more),
    "S19": reminder_scenario("S19", "a silent agent that does not answer the question is interrupted and retried", S19_PLAN, 2560,
                             s24_more),
}
