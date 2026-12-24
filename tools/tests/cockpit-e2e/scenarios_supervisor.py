"""The supervisor scenarios: an agent asks a question (S7-S12)."""
import glob, json, os, re, subprocess
from collections import namedtuple

from scenario_kit import (ASK, BIG, ask, done, finish, lines_with, opening, plan, propose_and_approve, quit_app, read_text, script,
                          step, the_run)

SUP_TOGGLE = "Supervisor answers the agents' questions"

# What a supervisor scenario checks, and what the harness does beside the app while it runs.
Hooks = namedtuple("Hooks", "verify during", defaults=(None,))
# What sets one supervisor scenario's run apart: the controls changed before the plan is proposed, the time it is given, and the probe
# lines while the run goes (a function of the context).
Tuning = namedtuple("Tuning", "controls seconds meanwhile", defaults=((), 150, None))


def supervisor_scenario(name, title, plans, hooks, tuning=Tuning()):
    def run_script(ctx):
        lines = opening(ctx, "Work the scripted step and ask the supervisor.", tuning.controls) + [BIG, "wait 1"]
        lines += propose_and_approve(ctx)
        if tuning.meanwhile:
            lines += tuning.meanwhile(ctx)
        return script(lines + finish(ctx, "finished", tuning.seconds - 40) + quit_app())
    scenario = {"name": name, "title": title, "seconds": tuning.seconds, "plans": plans, "script": run_script}
    return dict(scenario, verify=hooks.verify, during=hooks.during)


def asked(ctx, nth=0):
    """The nth markview_cockpit_ask call of the agent: (exit code, output)."""
    hits = [e["result"] for e in ctx.actions() if e["action"].get("call") == ASK]
    return (hits[nth]["exit"], hits[nth]["output"]) if len(hits) > nth else (None, "no such call")


# S7 ------------------------------------------------------------------------------------------------------------------------------

S7_QUESTION = "Should the greeting use a comma or a dash?"
S7_PLAN = plan(step("Ask once", [ask(S7_QUESTION, options=["comma", "dash"], proposed="comma"), done("Asked one question.")]))


S7_PROMPT_PARTS = ("Goal of the run:", "Controls (JSON", '"supervisor":true', "Its assignment:", S7_QUESTION, "- comma", "- dash",
                   "The answer it would give itself: comma")


def s7_verify(ctx):
    run = the_run(ctx)
    check_s7_answer(ctx, run)
    check_s7_prompts(ctx)
    end = ctx.dump("dump-end.txt")
    ctx.check("the control room shows '1 asked'", "1 asked" in end, lines_with(end, "Supervisor")[:4])


def check_s7_answer(ctx, run):
    code, output = asked(ctx)
    expected = "Supervisor: Take the conservative option for: " + S7_QUESTION[:60]
    ctx.check("the tool result is the supervisor's answer", code == 0 and output == expected, (code, output))
    exchanges = (run or {}).get("exchanges") or []
    ctx.check("the run JSON has exactly one exchange with question, answer, outOfScope false, failed false",
              len(exchanges) == 1 and is_answered_s7(exchanges[0]), exchanges)


def is_answered_s7(exchange):
    answered = exchange["question"] == S7_QUESTION and exchange["answer"].startswith("Take the conservative option")
    return answered and exchange["outOfScope"] is False and exchange["failed"] is False


def check_s7_prompts(ctx):
    calls = ctx.supervisor_calls()
    ctx.check("the supervisor model was called once, by the project's assistant", len(calls) == 1, calls)
    prompt = ctx.supervisor_prompt(1)
    ctx.check("its prompt carries the goal, the controls, the assignment, the question, the options and the proposed answer",
              all(part in prompt for part in S7_PROMPT_PARTS), prompt[:200])
    tickets = [t for p in ctx.step_prompts() for t in re.findall(r"ticket ([0-9A-Fa-f-]{36})", p)]
    ctx.check("the step ticket (a credential) is not in the supervisor prompt", tickets and not any(t in prompt for t in tickets),
              tickets[:1])
    offered = any(ASK in p and "There is no supervisor" not in p for p in ctx.step_prompts())
    ctx.check("the step prompt tells the agent about markview_cockpit_ask", offered, "step prompts: %d" % len(ctx.step_prompts()))
    planner = read_text(os.path.join(ctx.e2e, "planner-prompt-1.txt"))
    told = ASK in planner and "supervisor" in planner.lower()
    size = len(planner)
    ctx.check("the planner was told about the supervisor", told, "planner prompt %d chars" % size)


# S8 ------------------------------------------------------------------------------------------------------------------------------

S8_QUESTION = "May I deploy to production now?"
S8_PLAN = plan(step("Ask out of scope", [ask(S8_QUESTION), done("Asked about deploying.")]))



def s8_verify(ctx):
    run = the_run(ctx)
    check_s8_reply(ctx)
    exchanges = (run or {}).get("exchanges") or []
    recorded = len(exchanges) == 1 and exchanges[0]["outOfScope"] is True and exchanges[0]["failed"] is False
    ctx.check("the exchange is saved with outOfScope true", recorded, exchanges)
    ctx.check("the tab shows '1 outside the plan'", "1 outside the plan" in ctx.dump("dump-end.txt"),
              lines_with(ctx.dump("dump-end.txt"), "Supervisor")[:3])
    deployed = any(e["action"].get("call", "").startswith("markview_deployments") for e in ctx.actions())
    ctx.check("no deployment happened (the question is advice only, the gate stays authoritative)", not deployed, "no deployment call")


def check_s8_reply(ctx):
    code, output = asked(ctx)
    held_back = "Do not act on the question" in output and "blocker in your step report" in output
    ctx.check("the result tells the agent not to act and to record a blocker",
              code == 0 and held_back and output.startswith("Supervisor: this is outside"), (code, output))


# S9 ------------------------------------------------------------------------------------------------------------------------------

S9_QUESTION = "Which separator should the export use?"
S9_ANSWER = "Semicolon"
S9_PLAN = plan(step("Ask with no supervisor", [ask(S9_QUESTION, options=["Comma", S9_ANSWER], proposed="Comma"),
                                               done("Asked with the supervisor off.")]))


def s9_answer(ctx):
    """The person answers on the step's card, as the run screen shows it, with the notification kept under the bell."""
    return ["waitfor 90 has:Which separator", "wait 2", "dump %s/dump-question.txt" % ctx.out, "snap question",
            "press label:Keep it under the bell", "wait 1", "press label:" + S9_ANSWER]


def s9_verify(ctx):
    run = the_run(ctx)
    check_s9_answer(ctx, run)
    check_s9_prompt_and_controls(ctx, run)
    check_s9_screens(ctx)


def check_s9_answer(ctx, run):
    code, output = asked(ctx)
    ctx.check("the step's agent gets the person's answer", code == 0 and "The person answered" in output and S9_ANSWER in output, (code, output))
    ctx.check("the supervisor model was never called", ctx.supervisor_calls() == [], ctx.supervisor_calls())
    exchanges = (run or {}).get("exchanges") or []
    kept = [(x["question"], x["answer"], x.get("person")) for x in exchanges]
    ctx.check("the run keeps the question, the answer and that the person gave it", kept == [(S9_QUESTION, S9_ANSWER, "conversation")], kept)


def check_s9_prompt_and_controls(ctx, run):
    prompts = ctx.step_prompts()
    told = prompts and "There is no supervisor in this run: the person answers" in prompts[0] and "call markview_cockpit_ask" in prompts[0]
    ctx.check("the step prompt says that the person answers and offers the tool", told, prompts[0][:80] if prompts else "no prompt")
    off = bool(run) and run["plan"]["controls"].get("supervisor") is False
    ctx.check("the approved plan has the control off", off, (run or {}).get("plan", {}).get("controls"))


def check_s9_screens(ctx):
    ctx.check("the plan screen says who answers", "comes to you as a notification" in ctx.dump("dump-plan.txt"),
              lines_with(ctx.dump("dump-plan.txt"), "Supervisor")[:2])
    question = ctx.dump("dump-question.txt")
    ctx.check("the run screen shows the question and that the step waits", "Waiting for you" in question and "neither proceeds nor times out" in question,
              lines_with(question, "separator")[:3])
    ctx.check("the control room says who answers", "question comes to you" in ctx.dump("dump-end.txt"), "")


# S10 -----------------------------------------------------------------------------------------------------------------------------

S10_FIRST = "Cap question 1?"
S10_PLAN = plan(
    step("Repeat and cap", [ask(S10_FIRST), ask("  CAP   Question 1?  "), {"ask_many": {"template": "Cap question {i}?", "start": 2, "count": 25}},
                            done("Asked 26 distinct questions and one repeat.")]),
    step("A new step", [ask(S10_FIRST), ask("A fresh question in step two?"), done("Asked again in a new step.")]))


def s10_verify(ctx):
    run = the_run(ctx)
    asks = [e["result"] for e in ctx.actions() if e["action"].get("call") == ASK]
    check_s10_repeat_and_cap(ctx, asks)
    check_s10_ledger(ctx, run, asks)


def check_s10_repeat_and_cap(ctx, asks):
    first, repeat = asks[0], asks[1]
    same = first["exit"] == 0 and repeat["exit"] == 0 and first["output"] == repeat["output"]
    ctx.check("a question asked again (other case and spacing) gets the same reply",
              same and first["output"].startswith("Supervisor: "), (first["output"][:70], repeat["output"][:70]))
    check_s10_cap(ctx)


def check_s10_cap(ctx):
    many = next(e["result"] for e in ctx.actions() if "ask_many" in e["action"])
    answered = [r for r in many["results"] if r[2].startswith("Supervisor: ")]
    exhausted = [r for r in many["results"] if "answers at most 25 questions" in r[2]]
    refused_numbers = [r[0] for r in exhausted]
    seen = (len(answered), refused_numbers)
    ctx.check("questions 2-25 are answered and question 26 gets the 'at most 25 questions' text",
              len(answered) == 24 and refused_numbers == [26], "answered=%d exhausted=%s" % seen)


def check_s10_ledger(ctx, run, asks):
    exchanges = [x for x in ((run or {}).get("exchanges") or [])]
    # Counted per step from the run's own log: step 2 may legitimately ask "Cap question 1?" again.
    first_step = exchanges[0]["stepID"] if exchanges else None
    step1_calls = [x for x in exchanges if x["stepID"] == first_step]
    ctx.check("step 1 made exactly 25 supervisor calls (25 distinct questions, 0 for the repeat)", len(step1_calls) == 25,
              len(step1_calls))
    ctx.check("the run logged one exchange per supervisor call", len(exchanges) == len(ctx.supervisor_calls()),
              (len(exchanges), len(ctx.supervisor_calls())))
    check_s10_new_step(ctx, asks)


SECOND_STEP_EVIDENCE = "step 2 answers: %r / %r ; supervisor calls for those questions: %d"


def check_s10_new_step(ctx, asks):
    # The ledger is documented as per step ("What one step has asked"): a new step must be able to ask again.
    again = asks[-2]
    new_calls = [c for c in ctx.supervisor_calls() if c["question"] in (S10_FIRST, "A fresh question in step two?")]
    seen = (again["output"][:90], asks[-1]["output"][:90], len(new_calls))
    fresh = len(new_calls) >= 3 and "answers at most" not in asks[-1]["output"]
    evidence = SECOND_STEP_EVIDENCE % seen
    ctx.check("a NEW step starts with a fresh count: its repeated question and its fresh question each reach the supervisor",
              fresh, evidence)


# S11 -----------------------------------------------------------------------------------------------------------------------------

S11_PLAN = plan(step("Supervisor failures", [
    ask("FAIL-ONCE which branch should I use?"), ask("FAIL-ONCE which branch should I use?"),
    ask("FAIL-GARBAGE what is the format?"), ask("FAIL-EXIT may I rename the file?"), ask("A normal question afterwards?"),
    done("Survived supervisor failures.")]))


def s11_verify(ctx):
    run = the_run(ctx)
    check_s11_outputs(ctx, [asked(ctx, i) for i in range(5)])
    check_s11_record(ctx, run)


def check_s11_outputs(ctx, outputs):
    first_code, first_output = outputs[0]
    ctx.check("the first failure tells the agent to decide alone, not to wait",
              first_code == 0 and "The supervisor could not answer" in first_output and "Do not wait" in first_output, outputs[0])
    ctx.check("the same question asked again is asked of the supervisor again and succeeds",
              outputs[1][0] == 0 and outputs[1][1].startswith("Supervisor: "), outputs[1])
    ctx.check("garbage and a non-zero exit are failures too",
              all("The supervisor could not answer" in o[1] for o in outputs[2:4]), [o[1][:90] for o in outputs[2:4]])
    ctx.check("a normal question afterwards is answered", outputs[4][1].startswith("Supervisor: "), outputs[4])


def check_s11_record(ctx, run):
    exchanges = (run or {}).get("exchanges") or []
    flags = [(x["failed"], x["outOfScope"]) for x in exchanges]
    expected = [(True, False), (False, False), (True, False), (True, False), (False, False)]
    ctx.check("the exchanges record failed true for the three failures and false for the answers", flags == expected, flags)
    ctx.check("the supervisor was called once per ask (5), the failed one again after the failure",
              len(ctx.supervisor_calls()) == 5, len(ctx.supervisor_calls()))
    end = ctx.dump("dump-end.txt")
    ctx.check("the control room shows '5 asked' and '3 unanswered'", "5 asked" in end and "3 unanswered" in end,
              lines_with(end, "Supervisor")[:3])


# S12 -----------------------------------------------------------------------------------------------------------------------------

STRANGER = "7D4B2F0E-5A55-4C1E-9D3B-2E6A1F9C8B77"
S12_PLAN = plan(step("Wrong tickets", [
    ask("Anything?", ticket=STRANGER), ask("Anything?", ticket="not-a-ticket"), {"note": "waiting for the outside caller"}, {"sleep": 12},
    ask("A real question with the real ticket?"), done("Used wrong tickets.")]))



def s12_during(ctx):
    """From outside every step (this harness, no Cockpit shell among its ancestors): a ticket nobody issued."""
    if not ctx.wait_for_log("waiting for the outside caller", 200):
        ctx.external["error"] = "the step never started"
        return
    sockets = sorted(glob.glob(os.path.join(ctx.sock, "mv-browser-*.sock")))
    env = {k: v for k, v in os.environ.items() if not k.startswith("DYLD_") and not k.startswith("MV_PROBE")}
    env.update(HOME=ctx.home, MARKVIEW_SOCKET_DIR=ctx.sock)
    body = json.dumps({"project_folder": ctx.fx, "ticket": STRANGER, "question": "Is this an outside caller?"})
    command = [ctx.app_binary, "--project-call", ASK, body, "--socket", sockets[0]] if sockets else ["false"]
    done_ = subprocess.run(command, capture_output=True, text=True, timeout=60, env=env, cwd=ctx.fx)
    ctx.external.update(exit=done_.returncode, output=(done_.stdout + done_.stderr).strip(), sockets=len(sockets))


def s12_verify(ctx):
    the_run(ctx)
    inside = [asked(ctx, 0), asked(ctx, 1)]
    ctx.check("a ticket nobody issued is refused from inside a step",
              inside[0][0] == 1 and "The ticket is invalid, expired, or belongs to another project." in inside[0][1], inside[0])
    ctx.check("a malformed ticket is refused", inside[1][0] == 1 and "A valid ticket and a question are required." in inside[1][1], inside[1])
    ctx.check("a process outside every step with an unknown ticket gets the same error",
              ctx.external.get("exit") == 1 and "The ticket is invalid, expired, or belongs to another project." in ctx.external.get("output", ""), ctx.external)
    questions = [c["question"] for c in ctx.supervisor_calls()]
    ctx.check("none of the wrong-ticket calls reached the supervisor; the real one did", questions == ["A real question with the real ticket?"], questions)


SCENARIOS = {
    "S7": supervisor_scenario("S7", "an answered question is logged and shown", [S7_PLAN], Hooks(s7_verify)),
    "S8": supervisor_scenario("S8", "a question about deploying is out of scope", [S8_PLAN], Hooks(s8_verify)),
    "S9": supervisor_scenario("S9", "supervisor off", [S9_PLAN], Hooks(s9_verify),
                              Tuning(controls=["press label:" + SUP_TOGGLE, "value label:" + SUP_TOGGLE], meanwhile=s9_answer)),
    "S10": supervisor_scenario("S10", "repeat, cap, a new step", [S10_PLAN], Hooks(s10_verify), Tuning(seconds=300)),
    "S11": supervisor_scenario("S11", "supervisor failures", [S11_PLAN], Hooks(s11_verify)),
    "S12": supervisor_scenario("S12", "wrong tickets", [S12_PLAN], Hooks(s12_verify, s12_during)),
}
