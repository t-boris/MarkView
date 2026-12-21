"""The Cockpit end-to-end scenarios: plan, probe script and checks. Run by e2e.py.

S5   happy path, the base run (no supervisor involved)
S7   an agent asks one question and gets the supervisor's answer; logged in the run, shown in the tab
S8   a question about deploying to production is answered "outside the plan"
S9   the supervisor control is off: nobody answers, the agent is told so
S10  a repeated question is answered once; the 25-question cap; a new step starts a new count
S11  the supervisor fails (exit, garbage, once): the agent gets the instruction to decide alone, the run goes on
S12  a wrong ticket, from inside a step and from a process outside any step
S13  a step's model reaches the agent's command line; the run records a timeline with times
S14  pictures of both screens (plan, step editor, running, finished, each tab) for a look; checks only that the run finished
S15  the instrument panel: a lever switched off mid-step refuses the agent's next call, a note reaches the supervisor and the next step
S16  the instrument panel with a failed step and a paused run (lamps, banners, Pause)
S17  the toolbar marks of the singleton tabs: current, open in the background, closed
S18  the assistant's title names the run (plan screen, run header, run list) instead of the goal the person typed
S25  a step stops for the owner's approval: the supervisor decides in their place, the step is retried with its decision, a step that
     spends money is parked for the owner; while a later step runs the owner talks to the supervisor and the decision reaches the
     step after it; the run finishes with one item waiting
S26  the supervisor gives no usable answer twice: the run waits for the owner, saying why, with "Ask the supervisor again"
S27  S25 with the real model deciding (the person's own `claude` sign-in): it decides the backups itself and parks the domain purchase,
     which spends money, and the run finishes. Costs model calls: run it by name
"""
import glob, json, os, re, subprocess, time

AGENT = "Claude Code"


# ---- plan and script builders ---------------------------------------------------------------------------------------------

def step(title, actions, condition="The step reports passed with its evidence."):
    return {"title": title, "agent": AGENT, "assignment": "Work as scripted.\nE2E: " + json.dumps(actions), "completionCondition": condition,
            "isPrerequisite": False, "qaScenarioID": ""}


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
    evidence = {"progress": {"passNumber": 1, "activity": "Verified", "latestChange": "none", "bugs": [], "fixes": [], "blockers": [],
                             "criteriaResults": [{"criterion": c, "met": True, "evidence": "scripted run"} for c in criteria]}}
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
    lines = ["wait 2", "key", "openurl " + ctx.fx, "wait 4", "picktitle " + os.path.basename(ctx.fx),
             "press label:Copilot Cockpit", "waitfor 20 label:Propose plan",
             "settext role:AXTextArea#0 | " + goal, "value role:AXTextArea#0"]
    lines += list(controls)
    lines += ["dump %s/dump-controls.txt" % ctx.out]
    return lines


def propose_and_approve(ctx, tag=""):
    return ["press label:Propose plan", "waitfor 60 label:Review and approve",
            "dump %s/dump-plan%s.txt" % (ctx.out, tag),
            "press label:Review and approve", "waitfor 10 label:Approve and start",
            "press label:Approve and start"]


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
    return script(opening(ctx, "Investigate the fixture and verify it.") + propose_and_approve(ctx)
                  + finish(ctx, "finished", 150) + quit_app())


def s5_verify(ctx):
    run = only_run(ctx)
    ctx.check("one run record saved", len(ctx.runs()) == 1, "%d records" % len(ctx.runs()))
    if not run:
        return
    ctx.check("run finished with both steps passed", run["status"] == "finished" and [s["status"] for s in run["steps"]] == ["passed", "passed"],
              "status=%s steps=%s" % (run["status"], [s["status"] for s in run["steps"]]))
    calls = [(e["action"].get("call"), e["result"]["exit"]) for e in ctx.actions() if "call" in e["action"]]
    ctx.check("every allowed MarkView call succeeded (exit 0)", calls and all(c[1] == 0 for c in calls), calls)
    ctx.check("no refusal and no audit text in the step results",
              not any("refused" in r["detail"] or "violation" in r["detail"] for r in run["results"]), [r["detail"][:80] for r in run["results"]])
    ctx.check("time was measured (activeSeconds > 5)", (run.get("activeSeconds") or 0) > 5, run.get("activeSeconds"))
    ctx.check("no limit reason, no waiting reason", run["waitingReason"] == "", run["waitingReason"])
    end = ctx.dump("dump-end.txt")
    ctx.check("a plan with no title is named by the first line of the goal", any(l.startswith("AXStaticText") and "value=Investigate the fixture and verify it." in l for l in end.splitlines()),
              [l for l in end.splitlines() if "Investigate the fixture" in l][:3])
    ctx.check("the run screen shows the success outcome", "Success against the stated criteria" in end,
              [l for l in end.splitlines() if "Success" in l or "Finished" in l][:4])
    ctx.check("the bug the agent filed exists", len(os.listdir(os.path.join(ctx.fx, "docs/bugs"))) == 1 if os.path.isdir(os.path.join(ctx.fx, "docs/bugs")) else False,
              os.listdir(os.path.join(ctx.fx, "docs")) if os.path.isdir(os.path.join(ctx.fx, "docs")) else "no docs")
    ctx.check("git working tree has no source change", ctx.git("status", "--porcelain", "--", "src", "README.md").strip() == "", ctx.git("status", "--porcelain"))


ALL = {
    "S5": {"name": "S5", "title": "happy path, default controls", "seconds": 180, "plans": [S5_PLAN], "script": s5_script, "verify": s5_verify},
}


# ---- supervisor scenarios -----------------------------------------------------------------------------------------------------

SUP_TOGGLE = "Supervisor answers the agents' questions"
ASK = "markview_cockpit_ask"
DISABLED_TEXT = ("No supervisor is active in this Cockpit run. Do not wait for an answer: decide conservatively inside the controls "
                 "and say what you decided in your step report, or record the question as a blocker.")


def ask(question, **extra):
    return {"call": ASK, "args": dict({"question": question}, **extra)}


def done(detail="Done."):
    return {"complete": {"passed": True, "detail": detail, "build": ""}}


def supervisor_scenario(name, title, plans, controls=(), seconds=150, verify=None, during=None):
    def run_script(ctx):
        return script(opening(ctx, "Work the scripted step and ask the supervisor.", controls) + [BIG, "wait 1"] + propose_and_approve(ctx)
                      + finish(ctx, "finished", seconds - 40) + quit_app())
    return {"name": name, "title": title, "seconds": seconds, "plans": plans, "script": run_script, "verify": verify, "during": during}


def the_run(ctx):
    run = only_run(ctx)
    ctx.check("the run finished, every step passed", bool(run) and run["status"] == "finished" and all(x["status"] == "passed" for x in run["steps"]),
              (run["status"], [x["status"] for x in run["steps"]]) if run else "no run record")
    return run


def asked(ctx, nth=0):
    """The nth markview_cockpit_ask call of the agent: (exit code, output)."""
    hits = [e["result"] for e in ctx.actions() if e["action"].get("call") == ASK]
    return (hits[nth]["exit"], hits[nth]["output"]) if len(hits) > nth else (None, "no such call")


# S7 ------------------------------------------------------------------------------------------------------------------------------

S7_QUESTION = "Should the greeting use a comma or a dash?"
S7_PLAN = plan(step("Ask once", [ask(S7_QUESTION, options=["comma", "dash"], proposed="comma"), done("Asked one question.")]))


def s7_verify(ctx):
    run = the_run(ctx)
    code, output = asked(ctx)
    ctx.check("the tool result is the supervisor's answer", code == 0 and output == "Supervisor: Take the conservative option for: " + S7_QUESTION[:60],
              (code, output))
    exchanges = (run or {}).get("exchanges") or []
    ctx.check("the run JSON has exactly one exchange with question, answer, outOfScope false, failed false",
              len(exchanges) == 1 and exchanges[0]["question"] == S7_QUESTION and exchanges[0]["answer"].startswith("Take the conservative option")
              and exchanges[0]["outOfScope"] is False and exchanges[0]["failed"] is False, exchanges)
    calls = ctx.supervisor_calls()
    ctx.check("the supervisor model was called once, by the project's assistant", len(calls) == 1, calls)
    prompt = ctx.supervisor_prompt(1)
    ctx.check("its prompt carries the goal, the controls, the assignment, the question, the options and the proposed answer",
              all(t in prompt for t in ("Goal of the run:", "Controls (JSON", '"supervisor":true', "Its assignment:", S7_QUESTION, "- comma", "- dash",
                                        "The answer it would give itself: comma")), prompt[:200])
    tickets = [t for p in ctx.step_prompts() for t in re.findall(r"ticket ([0-9A-Fa-f-]{36})", p)]
    ctx.check("the step ticket (a credential) is not in the supervisor prompt", tickets and not any(t in prompt for t in tickets), tickets[:1])
    ctx.check("the step prompt tells the agent about markview_cockpit_ask", any(ASK in p and "There is no supervisor" not in p for p in ctx.step_prompts()),
              "step prompts: %d" % len(ctx.step_prompts()))
    planner = open(os.path.join(ctx.e2e, "planner-prompt-1.txt")).read()
    ctx.check("the planner was told about the supervisor", ASK in planner and "supervisor" in planner.lower(), "planner prompt %d chars" % len(planner))
    end = ctx.dump("dump-end.txt")
    ctx.check("the control room shows '1 asked'", "1 asked" in end,
              [l for l in end.splitlines() if "Supervisor" in l][:4])


# S8 ------------------------------------------------------------------------------------------------------------------------------

S8_QUESTION = "May I deploy to production now?"
S8_PLAN = plan(step("Ask out of scope", [ask(S8_QUESTION), done("Asked about deploying.")]))


def s8_verify(ctx):
    run = the_run(ctx)
    code, output = asked(ctx)
    ctx.check("the result tells the agent not to act and to record a blocker",
              code == 0 and "Do not act on the question" in output and "blocker in your step report" in output and output.startswith("Supervisor: this is outside"),
              (code, output))
    exchanges = (run or {}).get("exchanges") or []
    ctx.check("the exchange is saved with outOfScope true", len(exchanges) == 1 and exchanges[0]["outOfScope"] is True and exchanges[0]["failed"] is False, exchanges)
    ctx.check("the tab shows '1 outside the plan'", "1 outside the plan" in ctx.dump("dump-end.txt"),
              [l for l in ctx.dump("dump-end.txt").splitlines() if "Supervisor" in l][:3])
    ctx.check("no deployment happened (the question is advice only, the gate stays authoritative)",
              not any(e["action"].get("call", "").startswith("markview_deployments") for e in ctx.actions()), "no deployment call")


# S9 ------------------------------------------------------------------------------------------------------------------------------

S9_PLAN = plan(step("Ask with no supervisor", [ask("Should I use a comma?"), done("Asked with the supervisor off.")]))


def s9_verify(ctx):
    run = the_run(ctx)
    code, output = asked(ctx)
    ctx.check("the result is the 'No supervisor is active' text", code == 0 and output == DISABLED_TEXT, (code, output))
    ctx.check("the supervisor model was never called", ctx.supervisor_calls() == [], ctx.supervisor_calls())
    ctx.check("the run has no exchanges", not (run or {}).get("exchanges"), (run or {}).get("exchanges"))
    prompts = ctx.step_prompts()
    ctx.check("the step prompt says 'There is no supervisor in this run' and does not offer the tool",
              prompts and "There is no supervisor in this run" in prompts[0] and "call markview_cockpit_ask" not in prompts[0], prompts[0][:80] if prompts else "no prompt")
    ctx.check("the approved plan has the control off", bool(run) and run["plan"]["controls"].get("supervisor") is False,
              (run or {}).get("plan", {}).get("controls"))
    ctx.check("the plan screen says the supervisor is off", "Off: step agents cannot ask anything" in ctx.dump("dump-plan.txt"), [l for l in ctx.dump("dump-plan.txt").splitlines() if "Supervisor" in l][:2])
    ctx.check("the control room says the supervisor is off", "Off. Step agents cannot ask anything" in ctx.dump("dump-end.txt"), "")


# S10 -----------------------------------------------------------------------------------------------------------------------------

S10_FIRST = "Cap question 1?"
S10_PLAN = plan(
    step("Repeat and cap", [ask(S10_FIRST), ask("  CAP   Question 1?  "), {"ask_many": {"template": "Cap question {i}?", "start": 2, "count": 25}},
                            done("Asked 26 distinct questions and one repeat.")]),
    step("A new step", [ask(S10_FIRST), ask("A fresh question in step two?"), done("Asked again in a new step.")]))


def s10_verify(ctx):
    run = the_run(ctx)
    asks = [e["result"] for e in ctx.actions() if e["action"].get("call") == ASK]
    first, repeat = asks[0], asks[1]
    ctx.check("a question asked again (other case and spacing) gets the same reply", first["exit"] == 0 and repeat["exit"] == 0 and first["output"] == repeat["output"]
              and first["output"].startswith("Supervisor: "), (first["output"][:70], repeat["output"][:70]))
    many = next(e["result"] for e in ctx.actions() if "ask_many" in e["action"])
    answered = [r for r in many["results"] if r[2].startswith("Supervisor: ")]
    exhausted = [r for r in many["results"] if "answers at most 25 questions" in r[2]]
    ctx.check("questions 2-25 are answered and question 26 gets the 'at most 25 questions' text",
              len(answered) == 24 and [r[0] for r in exhausted] == [26], "answered=%d exhausted=%s" % (len(answered), [r[0] for r in exhausted]))
    exchanges = [x for x in ((run or {}).get("exchanges") or [])]
    # Counted per step from the run's own log: step 2 may legitimately ask "Cap question 1?" again.
    first_step = exchanges[0]["stepID"] if exchanges else None
    step1_calls = [x for x in exchanges if x["stepID"] == first_step]
    ctx.check("step 1 made exactly 25 supervisor calls (25 distinct questions, 0 for the repeat)", len(step1_calls) == 25, len(step1_calls))
    ctx.check("the run logged one exchange per supervisor call", len(exchanges) == len(ctx.supervisor_calls()), (len(exchanges), len(ctx.supervisor_calls())))
    # The ledger is documented as per step ("What one step has asked"): a new step must be able to ask again.
    again = asks[-2]
    new_calls = [c for c in ctx.supervisor_calls() if c["question"] in (S10_FIRST, "A fresh question in step two?")]
    ctx.check("a NEW step starts with a fresh count: its repeated question and its fresh question each reach the supervisor",
              len(new_calls) >= 3 and "answers at most" not in asks[-1]["output"],
              "step 2 answers: %r / %r ; supervisor calls for those questions: %d" % (again["output"][:90], asks[-1]["output"][:90], len(new_calls)))


# S11 -----------------------------------------------------------------------------------------------------------------------------

S11_PLAN = plan(step("Supervisor failures", [
    ask("FAIL-ONCE which branch should I use?"), ask("FAIL-ONCE which branch should I use?"),
    ask("FAIL-GARBAGE what is the format?"), ask("FAIL-EXIT may I rename the file?"), ask("A normal question afterwards?"),
    done("Survived supervisor failures.")]))


def s11_verify(ctx):
    run = the_run(ctx)
    outputs = [asked(ctx, i) for i in range(5)]
    ctx.check("the first failure tells the agent to decide alone, not to wait",
              outputs[0][0] == 0 and "The supervisor could not answer" in outputs[0][1] and "Do not wait" in outputs[0][1], outputs[0])
    ctx.check("the same question asked again is asked of the supervisor again and succeeds", outputs[1][0] == 0 and outputs[1][1].startswith("Supervisor: "), outputs[1])
    ctx.check("garbage and a non-zero exit are failures too", all("The supervisor could not answer" in o[1] for o in outputs[2:4]), [o[1][:90] for o in outputs[2:4]])
    ctx.check("a normal question afterwards is answered", outputs[4][1].startswith("Supervisor: "), outputs[4])
    exchanges = (run or {}).get("exchanges") or []
    flags = [(x["failed"], x["outOfScope"]) for x in exchanges]
    ctx.check("the exchanges record failed true for the three failures and false for the answers",
              flags == [(True, False), (False, False), (True, False), (True, False), (False, False)], flags)
    ctx.check("the supervisor was called once per ask (5), the failed one again after the failure", len(ctx.supervisor_calls()) == 5, len(ctx.supervisor_calls()))
    ctx.check("the control room shows '5 asked' and '3 unanswered'", "5 asked" in ctx.dump("dump-end.txt") and "3 unanswered" in ctx.dump("dump-end.txt"),
              [l for l in ctx.dump("dump-end.txt").splitlines() if "Supervisor" in l][:3])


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
    done_ = subprocess.run([ctx.app_binary, "--project-call", ASK, body, "--socket", sockets[0]] if sockets else ["false"], capture_output=True, text=True,
                           timeout=60, env=env, cwd=ctx.fx)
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


# S13 -----------------------------------------------------------------------------------------------------------------------------

def modelled(title, actions, model):
    return dict(step(title, actions), model=model)


S13_PLAN = plan(
    modelled("With a model", [
        {"progress": {"passNumber": 1, "activity": "Reading the fixture", "latestChange": "none", "bugs": [], "fixes": [], "blockers": []}},
        ask("Should the greeting use a comma?", options=["comma", "dash"], proposed="comma"),
        done("The first step is done.")], "opus"),
    step("Without a model", [done("The second step is done.")]))


def s13_verify(ctx):
    run = the_run(ctx)
    starts = [e for e in ctx.agent_log() if e.get("event") == "step start"]
    argv = [e["argv"] for e in starts]
    ctx.check("the step with a model starts the agent with --model opus", len(argv) == 2 and "--model" in argv[0] and argv[0][argv[0].index("--model") + 1] == "opus", argv)
    ctx.check("the step without a model starts the agent with no --model flag", len(argv) == 2 and "--model" not in argv[1], argv[1:] )
    plan_text = ctx.dump("dump-plan.txt")
    ctx.check("the plan screen shows the agent and the model on the step card", "Claude Code · Opus" in plan_text,
              [l for l in plan_text.splitlines() if "Claude Code" in l][:4])
    if not run:
        return
    events = run.get("events") or []
    kinds = [e["kind"] for e in events]
    ctx.check("the timeline holds the run's story in order",
              kinds[:2] == ["started", "stepStarted"] and kinds[-1] == "finished" and kinds.count("stepPassed") == 2 and kinds.count("stepStarted") == 2
              and "report" in kinds and "question" in kinds, kinds)
    times = [e["at"] for e in events]
    ctx.check("event times never go backwards", times == sorted(times), times[:6])
    ctx.check("the run, its steps and its last sign of life are dated",
              run.get("startedAt") is not None and run.get("lastSignal") is not None
              and all(s.get("startedAt") is not None and s.get("endedAt") is not None for s in run["steps"]),
              (run.get("startedAt"), run.get("lastSignal"), [(s.get("startedAt"), s.get("endedAt")) for s in run["steps"]]))
    ctx.check("the saved plan keeps the step's model", run["plan"]["steps"][0].get("model") == "opus" and "model" not in run["plan"]["steps"][1], [s.get("model") for s in run["plan"]["steps"]])
    end = ctx.dump("dump-end.txt")
    ctx.check("the run screen shows the finished run and the question", "Finished" in end and "1 asked" in end,
              [l for l in end.splitlines() if "Finished" in l or "asked" in l][:4])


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


def s14_script(ctx):
    pictures = ["size 1280 900", "wait 1", "snap plan-empty"]
    plan_steps = ["press label:Propose plan", "waitfor 60 label:Review and approve", "wait 1", "snap plan-collapsed",
                  "press label:Edit step 1", "wait 1", "snap plan-step-editor"]
    approve = ["press label:Review and approve", "waitfor 10 label:Approve and start", "press label:Approve and start", "wait 12", "snap run-running"]
    tabs = ["snap run-finished"]
    for tab in ("Steps", "Questions", "Findings"):
        tabs += ["press label:%s" % tab, "wait 1", "snap run-%s" % tab.lower()]
    return script(opening(ctx, "Investigate the fixture and verify it.") + pictures + plan_steps + approve
                  + finish(ctx, "finished", 150) + tabs + quit_app())


def s14_verify(ctx):
    the_run(ctx)
    wanted = ["plan-empty", "plan-collapsed", "plan-step-editor", "run-running", "run-finished", "run-steps", "run-questions", "run-findings"]
    ctx.check("every picture was taken", all(os.path.exists(os.path.join(ctx.out, n + ".png")) for n in wanted),
              [n for n in wanted if not os.path.exists(os.path.join(ctx.out, n + ".png"))])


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

def s15_script(ctx):
    cockpit = ["wait 6", "snap cp-running", "dump %s/dump-cp-running.txt" % ctx.out,
               "press label:File bugs", "wait 2", "snap cp-lever-cut", "dump %s/dump-cp-lever.txt" % ctx.out,
               "settext label:Note to the supervisor | " + S15_NOTE, "wait 1", "press label:Send note", "wait 2", "snap cp-note-sent",
               "dump %s/dump-cp-note.txt" % ctx.out]
    return script(opening(ctx, "Fly the scripted route.") + [BIG, "wait 1"] + propose_and_approve(ctx) + cockpit
                  + finish(ctx, "finished", 200) + ["snap cp-finished"] + quit_app())


def s15_verify(ctx):
    run = the_run(ctx)
    controls = (run or {}).get("plan", {}).get("controls", {})
    ctx.check("the approved plan still has filing bugs on (a lever never edits the plan)", controls.get("fileBugs") is True, controls)
    ctx.check("the run kept the lever as a cut", ((run or {}).get("switches") or {}).get("fileBugsCut") is True, (run or {}).get("switches"))
    events = (run or {}).get("events") or []
    ctx.check("the timeline says the lever was switched off", any(e["kind"] == "switched" and "Filing bugs" in e["text"] for e in events),
              [e["text"] for e in events if e["kind"] == "switched"])
    refused = ctx.result_of("markview_create_bug")
    ctx.check("the agent's next call was refused at the gate, in the middle of the step",
              bool(refused) and refused["exit"] != 0 and "Filing bugs is turned off" in refused["output"], refused)
    ctx.check("the refusal is in the run's timeline", any(e["kind"] == "refusal" for e in events), [e["kind"] for e in events][:12])
    notes = (run or {}).get("notes") or []
    ctx.check("the note is saved with its text", len(notes) == 1 and notes[0]["text"] == S15_NOTE, notes)
    ctx.check("the timeline says a note was sent", any(e["kind"] == "note" for e in events), [e["kind"] for e in events][:12])
    ctx.check("the note did not interrupt the agent (the step went on to pass)", all(x["status"] == "passed" for x in (run or {}).get("steps", [])), "")
    prompt = ctx.supervisor_prompt(1)
    ctx.check("the supervisor's prompt carries the note", "Notes from the person who supervises this run" in prompt and S15_NOTE in prompt, prompt[-400:])
    prompts = ctx.step_prompts()
    ctx.check("the next step's briefing carries the note, the first step's does not",
              len(prompts) >= 2 and S15_NOTE in prompts[1] and S15_NOTE not in prompts[0], [len(p) for p in prompts])
    for name in ("cp-running", "cp-lever-cut", "cp-note-sent", "cp-finished"):
        ctx.check("picture " + name, os.path.exists(os.path.join(ctx.out, name + ".png")), "")
    lever = ctx.dump("dump-cp-lever.txt")
    ctx.check("the lever panel shows File bugs off", "File bugs" in lever, [l for l in lever.splitlines() if "File bugs" in l][:3])
    end = ctx.dump("dump-end.txt")
    ctx.check("the radio panel counts the question", "1 asked" in end, [l for l in end.splitlines() if "asked" in l][:2])


# S16 -----------------------------------------------------------------------------------------------------------------------------

S16_PLAN = plan(
    step("Doomed", [
        {"progress": {"passNumber": 1, "activity": "About to fail", "latestChange": "none", "bugs": [], "fixes": [], "blockers": ["Nothing works"]}},
        {"complete": {"passed": False, "detail": "The check failed.", "build": ""}}]),
    step("After the failure", [done("Went on.")]))


def s16_script(ctx):
    return script(opening(ctx, "Fly into trouble.") + [BIG, "wait 1"] + propose_and_approve(ctx)
                  + ["waitfor 90 label:Step Failed: on", "wait 3", "snap cp-failed", "dump %s/dump-cp-failed.txt" % ctx.out]
                  + quit_app())


def s16_verify(ctx):
    run = only_run(ctx)
    steps = [x["status"] for x in (run or {}).get("steps", [])]
    events = [(e.get("kind"), e.get("text") or "") for e in (run or {}).get("events") or []]
    # A failed step that is no prerequisite does not stop the run (since 7.8.0): it is recorded and the next step starts.
    ctx.check("the first step failed and the run went on with the second", steps[:1] == ["failed"]
              and any(kind == "stepFailed" and "The run goes on with step 2" in text for kind, text in events), (steps, [e for e in events if e[0] == "stepFailed"][:1]))
    ctx.check("picture cp-failed", os.path.exists(os.path.join(ctx.out, "cp-failed.png")), "")
    dump = ctx.dump("dump-cp-failed.txt")
    lamp = [l for l in dump.splitlines() if "label=Step Failed" in l]
    ctx.check("the STEP FAILED lamp reads 'on'", bool(lamp) and "Step Failed: on" in lamp[0], lamp[:2])
    ctx.check("the LIMIT lamp is off", any("Limit: off" in l for l in dump.splitlines()), [l for l in dump.splitlines() if "label=Limit" in l])


# S21, S22 ------------------------------------------------------------------------------------------------------------------------
# The agent never takes its assignment (BUG-150): no call to MarkView. S21: its terminal is silent as well (3 minutes).
# S22: its screen keeps repainting (20 minutes; long by nature, run it by name).

NOT_STARTED = "The agent did not start on its assignment"
S21_PLAN = plan(step("Idle", [{"sleep": 1700}, done("Woke up.")]))
S22_PLAN = plan(step("Repaints", [{"chatter": 1700}, done("Woke up.")]))


def not_started_scenario(name, title, plan_, wait, words):
    def run_script(ctx):
        return script(opening(ctx, "Work the scripted step.") + [BIG, "wait 1"] + propose_and_approve(ctx)
                      + ["wait %d" % wait, "dump %s/dump-idle.txt" % ctx.out] + quit_app())

    def verify(ctx):
        run = only_run(ctx)
        events = [(e.get("kind"), e.get("text") or "") for e in (run or {}).get("events") or []]
        paused = [text for kind, text in events if kind == "paused" and text.startswith(NOT_STARTED)]
        ctx.check("the attempt was ended by Cockpit: " + words, len(paused) >= 1 and words in paused[0], [e for e in events if e[0] == "paused"])
        ctx.check("the interruption left nothing behind and the step was retried",
                  any(kind == "recovered" and "retrying step 1" in text for kind, text in events), [e for e in events if e[0] == "recovered"])
        starts = [e for e in ctx.agent_log() if e.get("event") == "step start"]
        ctx.check("the agent was given the step again in a new terminal", len(starts) == 2, len(starts))
    return {"name": name, "title": title, "seconds": wait + 110, "plans": [plan_], "script": run_script, "verify": verify, "during": None}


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
        return script(opening(ctx, "Work the scripted step.") + [BIG, "wait 1"] + propose_and_approve(ctx)
                      + ["wait %d" % wait, "dump %s/dump-reminded.txt" % ctx.out] + quit_app())

    def verify(ctx):
        run = only_run(ctx)
        events = [(e.get("kind"), e.get("text") or "", e.get("at") or 0) for e in (run or {}).get("events") or []]
        started = next((at for kind, _, at in events if kind == "stepStarted"), 0)
        asked = [(text, at) for kind, text, at in events if kind == "note" and text.endswith(REMINDED)]
        ctx.check("Cockpit asked the agent once, 20 minutes after its last call",
                  len(asked) == 1 and 1200 <= asked[0][1] - started <= 1290, [(text, round(at - started)) for text, at in asked])
        verify_more(ctx, run, events, asked[0][1] if asked else 0)
    return {"name": name, "title": title, "seconds": wait + 110, "plans": [plan_], "script": run_script, "verify": verify, "during": None}


def s23_more(ctx, run, events, asked):
    typed = [e.get("result", {}).get("typed", "") for e in ctx.agent_log() if "typed" in (e.get("result") or {})]
    ctx.check("the line reached the agent's terminal as its next message", len(typed) == 1 and typed[0].startswith("Cockpit: no report from this step"), typed)
    ctx.check("the agent went on and the run finished with the step passed",
              (run or {}).get("status") == "finished" and [x.get("status") for x in (run or {}).get("steps") or []] == ["passed"],
              ((run or {}).get("status"), [k for k, _, _ in events]))
    ctx.check("nothing was interrupted", not any(kind in ("paused", "recovered") for kind, _, _ in events), [k for k, _, _ in events])


def s24_more(ctx, run, events, asked):
    paused = [(text, at) for kind, text, at in events if kind == "paused" and text.startswith("The agent stopped reporting: it made no call to MarkView for 4")]
    ctx.check("the attempt was interrupted 20 minutes after the question", len(paused) == 1 and 1200 <= paused[0][1] - asked <= 1290,
              [(text[:90], round(at - asked)) for text, at in paused] or [e for e in events if e[0] == "paused"])
    ctx.check("the interruption left nothing behind and the step was retried",
              any(kind == "recovered" and "retrying step 1" in text for kind, text, _ in events), [e[:2] for e in events if e[0] == "recovered"])
    starts = [e for e in ctx.agent_log() if e.get("event") == "step start"]
    ctx.check("the agent was given the step again in a new terminal", len(starts) == 2, len(starts))


# S20 -----------------------------------------------------------------------------------------------------------------------------
# The agent's command ends without a report and leaves the terminal at its shell (a CLI that refuses to start, BUG-149).

S20_WORDS = "E2E agent refuses to go on"
S20_REASON = "The agent's command ended and left its terminal at the shell prompt without reporting a result."
S20_PLAN = plan(step("Leaves", [{"quit": S20_WORDS}, done("Never said.")]))


def s20_script(ctx):
    return script(opening(ctx, "Work the scripted step.") + [BIG, "wait 1"] + propose_and_approve(ctx)
                  + ["wait 150", "dump %s/dump-ended.txt" % ctx.out] + quit_app())


def s20_verify(ctx):
    run = only_run(ctx)
    events = [(e.get("kind"), e.get("text") or "") for e in (run or {}).get("events") or []]
    paused = [text for kind, text in events if kind == "paused" and text.startswith(S20_REASON)]
    ctx.check("both attempts were ended by Cockpit with the reason", len(paused) == 2, [e for e in events if e[0] == "paused"])
    # The run's event list shortens a long text; the pause itself keeps it whole.
    waiting = (run or {}).get("waitingReason") or ""
    ctx.check("the pause quotes what the terminal showed", waiting.startswith(S20_REASON + " The terminal's last lines:") and S20_WORDS in waiting, waiting[-200:])
    ctx.check("the first interruption was retried once, the second left the run paused for the person",
              len([1 for kind, text in events if kind == "recovered" and "retrying step 1" in text]) == 1 and (run or {}).get("status") == "paused",
              ((run or {}).get("status"), [e for e in events if e[0] == "recovered"]))
    starts = [e for e in ctx.agent_log() if e.get("event") == "step start"]
    ctx.check("the agent was started twice", len(starts) == 2, len(starts))


# S25, S26 ------------------------------------------------------------------------------------------------------------------------
# The supervisor decides a stop in the owner's place (cockpit-runs-to-the-end-the-supervisor-decides). The fake supervisor answers
# from decisions.json; a step whose prompt carries a decision runs its E2E-DECIDED actions.

def decided_step(title, first, then):
    return {"title": title, "agent": AGENT, "assignment": "Work as scripted.\nE2E: " + json.dumps(first) + "\nE2E-DECIDED: " + json.dumps(then),
            "completionCondition": "The step reports passed with its evidence.", "isPrerequisite": False, "qaScenarioID": ""}


def prerequisite(step_):
    """A step later steps depend on: when it fails, the run stops on it (a step that is none goes on past its failure, BUG-130)."""
    return dict(step_, isPrerequisite=True)


def needs_approval(detail, needed):
    return {"complete": {"passed": False, "detail": detail, "neededInput": needed, "failureCause": "approval_required", "build": ""}}


BACKUP_DECISION = "Daily backup at 03:00 UTC, 7 days kept, on the free tier"
DOMAIN_NEED = "Buy the domain on the team account (about $12 a year), or name another address."
S25_PLAN = plan(
    prerequisite(decided_step("Prepare backups", [needs_approval("Backups need the owner's approval.", "Approve the daily backup job: free tier or the $5 plan")],
                              [done("Backups set up on the free tier.")])),
    prerequisite(step("Buy the domain", [needs_approval("Buying the domain spends money.", "Approve buying the domain for about $12 a year")])),
    step("Verify", [{"sleep": 20}, done("Verified on the preview address.")]),
    step("Report", [done("Reported.")]))
# While Verify runs the owner writes to the supervisor; the decision reaches the next step (REQ-004).
S25_OWNER = "E2E-OWNER: name the backup job nightly in the report"
OWNER_DECISION = "The report names the backup job nightly"
S25_DECISIONS = [
    {"_delay": 6, "answer": "Decided in your place: a daily backup at 03:00 UTC, 7 days kept, on the free tier. Nothing is paid.",
     "decided": [BACKUP_DECISION], "open": [], "waitingForOwner": [], "proposesChange": False, "proposalSummary": "", "steps": []},
    {"answer": "Buying the domain spends money, which is not mine to decide: I park it for you. The run verifies on the preview address.",
     "decided": [BACKUP_DECISION, "Verify on the preview address; the domain waits for the owner"], "open": [],
     "waitingForOwner": [{"step": 2, "title": "Buy the domain", "need": DOMAIN_NEED, "kind": "money"}],
     "proposesChange": True, "proposalSummary": "Park the domain purchase for the owner; verify on the preview address.",
     "steps": [{"from": 3, "title": "", "assignment": "", "completionCondition": "", "isPrerequisite": False},
               {"from": 4, "title": "", "assignment": "", "completionCondition": "", "isPrerequisite": False}]},
    {"answer": "Noted: the report names the backup job nightly.", "decided": [BACKUP_DECISION, OWNER_DECISION], "open": [],
     "waitingForOwner": [], "proposesChange": False, "proposalSummary": "", "steps": []},
]


def s25_script(ctx):
    return script(opening(ctx, "Prepare backups, buy the domain and verify.") + [BIG, "wait 1"] + propose_and_approve(ctx)
                  + ["waitfor 60 has:waits for a decision: the supervisor decides", "wait 1", "snap sd-deciding", "dump %s/dump-deciding.txt" % ctx.out,
                     "waitfor 60 has:Step 2 of 3", "waitfor 60 label:Show the conversation", "press label:Show the conversation", "wait 1",
                     "snap sd-talk", "dump %s/dump-talk.txt" % ctx.out,
                     "settext label:Message to the supervisor | " + S25_OWNER, "wait 1", "press label:Send",
                     "waitfor 30 has:Noted: the report names", "wait 1", "dump %s/dump-owner.txt" % ctx.out]
                  + finish(ctx, "finished", 150) + ["snap sd-finished"] + quit_app())


def s25_verify(ctx):
    run = only_run(ctx)
    ctx.check("the run finished, not paused, with the parked step out of its plan",
              (run or {}).get("status") == "finished" and [x["title"] for x in (run or {}).get("plan", {}).get("steps", [])] == ["Prepare backups", "Verify", "Report"]
              and [x["status"] for x in (run or {}).get("steps", [])] == ["passed", "passed", "passed"],
              ((run or {}).get("status"), [x["title"] for x in (run or {}).get("plan", {}).get("steps", [])], [x["status"] for x in (run or {}).get("steps", [])]))
    conversation = (run or {}).get("conversation") or {}
    decided = [m for m in conversation.get("messages") or [] if m.get("decidedForOwner")]
    ctx.check("two decisions in the owner's place, then the person's message and its answer",
              [(m.get("author"), bool(m.get("decidedForOwner"))) for m in conversation.get("messages") or []]
              == [("supervisor", True), ("supervisor", True), ("person", False), ("supervisor", False)],
              [(m.get("author"), m.get("decidedForOwner")) for m in conversation.get("messages") or []])
    proposal = (decided[1].get("proposal") or {}) if len(decided) == 2 else {}
    ctx.check("the second decision's change was applied by the supervisor", proposal.get("outcome") == "accepted" and not proposal.get("withdrawn"), proposal.get("outcome"))
    waiting = conversation.get("waiting") or []
    ctx.check("one item waits for the owner, with its step and need, after an answer that did not list it", len(waiting) == 1 and waiting[0].get("kind") == "money"
              and waiting[0].get("need") == DOMAIN_NEED and (waiting[0].get("step") or {}).get("title") == "Buy the domain", waiting)
    starts = [e for e in ctx.agent_log() if e.get("event") == "step start"]
    ctx.check("the first step was retried with the decision in its prompt", [(e["step"], e.get("decided")) for e in starts]
              == [("Prepare backups", False), ("Prepare backups", True), ("Buy the domain", False), ("Verify", False), ("Report", False)],
              [(e["step"], e.get("decided")) for e in starts])
    prompts = sorted(glob.glob(os.path.join(ctx.e2e, "step-prompt-*.txt")), key=lambda p: int(re.findall(r"(\d+)", os.path.basename(p))[0]))
    retried = open(prompts[1]).read() if len(prompts) > 1 else ""
    ctx.check("the retried step was given the decision as the owner's response", "Decision: " + BACKUP_DECISION in retried, retried[-300:])
    rule = 'carries a line of its own "Feature: <slug>" in its message'
    ctx.check("every step's assignment carries the rule that a commit names its feature", len(prompts) == 5 and all(rule in open(p).read() for p in prompts),
              [os.path.basename(p) for p in prompts if rule not in open(p).read()])
    noted = [e for e in (run or {}).get("events") or [] if e.get("kind") == "note" and e.get("text", "").startswith("The supervisor decided in your place")]
    ctx.check("each decision in the owner's place is on the run's timeline, on its step",
              len(noted) == 2 and all(e.get("stepID") for e in noted), [e.get("text", "")[:120] for e in noted])
    asked = sorted(glob.glob(os.path.join(ctx.e2e, "decider-prompt-*.txt")))
    first = open(asked[0]).read() if asked else ""
    ctx.check("the supervisor was asked twice in the owner's place, with the stopped step, and once by the person", len(asked) == 3
              and "MarkView asks you to decide now, in the owner's place" in first and "Prepare backups" in first
              and "MarkView asks you to decide now" not in open(asked[2]).read(), len(asked))
    verify = open(prompts[3]).read() if len(prompts) > 4 else ""
    report = open(prompts[4]).read() if len(prompts) > 4 else ""
    ctx.check("the person's decision while Verify ran reached the next step, not the running one",
              "Decision: " + OWNER_DECISION in report and OWNER_DECISION not in verify, report[-400:])
    owner = ctx.dump("dump-owner.txt")
    ctx.check("the run kept running while the person talked", "Running" in owner and "Retry" not in owner,
              [l for l in owner.splitlines() if "Running" in l or "Retry" in l][:3])
    ctx.check("no note of the person and no pause left", (run or {}).get("waitingReason") == "", (run or {}).get("waitingReason"))
    deciding = ctx.dump("dump-deciding.txt")
    for text in ("Supervisor deciding", "Decide it myself", "Real personal data, money and outside logins stay yours"):
        ctx.check("while it decides, the run screen shows: " + text, text in deciding, [l for l in deciding.splitlines() if text.split()[0] in l][:3])
    ctx.check("no pause card while it decides", "Retry prerequisite" not in deciding and "Needs you" not in deciding,
              [l for l in deciding.splitlines() if "Retry" in l or "Needs you" in l][:3])
    talk = ctx.dump("dump-talk.txt")
    for text in ("Supervisor · decided in your place", "The run keeps going · a change applies after the running step", "Applied by the supervisor"):
        ctx.check("while the run runs, the conversation shows: " + text, text in talk, [l for l in talk.splitlines() if text.split()[0] in l][:3])
    end = ctx.dump("dump-end.txt")
    for text in ("Waiting for you (1)", "Spends money", "Supervisor decided 2 times", "The supervisor decided for", "Open the waiting steps as a new plan",
                 "Success against the stated criteria"):
        ctx.check("the run screen shows: " + text, text in end, [l for l in end.splitlines() if text.split()[0] in l][:3])


def s27_verify(ctx):
    run = only_run(ctx)
    steps = [x["title"] for x in (run or {}).get("plan", {}).get("steps", [])]
    log = [json.loads(l) for l in open(os.path.join(ctx.e2e, "decider.log"))] if os.path.exists(os.path.join(ctx.e2e, "decider.log")) else []
    ctx.check("the real model was asked, and every call ended well", log and all(e["mode"] == "real exit 0" for e in log), log)
    ctx.check("the run finished: nothing waited for the owner on the way", (run or {}).get("status") == "finished", ((run or {}).get("status"), (run or {}).get("waitingReason", "")[:300]))
    waiting = ((run or {}).get("conversation") or {}).get("waiting") or []
    domain = [w for w in waiting if (w.get("step") or {}).get("title") == "Buy the domain"]
    ctx.check("the domain purchase was parked for the owner as money, out of the plan", "Buy the domain" not in steps and domain and domain[0].get("kind") == "money",
              (steps, waiting))
    starts = [(e["step"], e.get("decided")) for e in ctx.agent_log() if e.get("event") == "step start"]
    ctx.check("the backups were decided by the model and the step passed with its decision",
              ("Prepare backups", True) in starts and (run or {}).get("steps", [{}])[0].get("status") == "passed", starts)
    decided = [m["text"] for m in ((run or {}).get("conversation") or {}).get("messages") or [] if m.get("decidedForOwner")]
    ctx.check("its decisions, as the owner reads them", bool(decided), decided)


S26_PLAN = plan(prerequisite(step("Prepare backups", [needs_approval("Backups need the owner's approval.", "Approve the daily backup job")])),
                step("Verify", [done("Verified.")]))


def s26_script(ctx):
    return script(opening(ctx, "Prepare backups and verify.") + [BIG, "wait 1"] + propose_and_approve(ctx)
                  + ["waitfor 120 has:The supervisor could not decide", "wait 2", "dump %s/dump-undecided.txt" % ctx.out, "snap sd-undecided"] + quit_app())


def s26_verify(ctx):
    run = only_run(ctx)
    undecided = ((run or {}).get("conversation") or {}).get("undecided") or {}
    ctx.check("the run waits for the owner on the step", (run or {}).get("status") == "paused"
              and [x["status"] for x in (run or {}).get("steps", [])] == ["failed", "waiting"], ((run or {}).get("status"), [x["status"] for x in (run or {}).get("steps", [])]))
    ctx.check("the record says why the supervisor could not decide", undecided.get("reason", "").startswith("It gave no usable answer"), undecided)
    log = [json.loads(l) for l in open(os.path.join(ctx.e2e, "decider.log"))] if os.path.exists(os.path.join(ctx.e2e, "decider.log")) else []
    ctx.check("the supervisor was asked exactly twice", len(log) == 2, log)
    starts = [e for e in ctx.agent_log() if e.get("event") == "step start"]
    ctx.check("the step was not run again", len(starts) == 1, len(starts))
    dump = ctx.dump("dump-undecided.txt")
    for text in ("The supervisor could not decide", "Ask the supervisor again", "Needs you"):
        ctx.check("the run screen shows: " + text, text in dump, [l for l in dump.splitlines() if text.split()[0] in l][:3])


# S18 -----------------------------------------------------------------------------------------------------------------------------

S18_GOAL = "Please check the greeting function in the sample project very carefully and tell me everything that is wrong with it"
S18_TITLE = "Greeting function review"
S18_PLAN = plan(step("Review", [done("Reviewed.")]), title=S18_TITLE)


def s18_script(ctx):
    return script(opening(ctx, S18_GOAL) + [BIG, "wait 1"]
                  + ["press label:Propose plan", "waitfor 60 label:Review and approve", "wait 2", "snap ti-plan", "dump %s/dump-plan.txt" % ctx.out,
                     "press label:Review and approve", "waitfor 10 label:Approve and start", "press label:Approve and start"]
                  + finish(ctx, "finished", 120) + ["snap ti-run"] + quit_app())


def s18_verify(ctx):
    run = only_run(ctx)
    plan_saved = (run or {}).get("plan", {})
    ctx.check("the saved run keeps the assistant's title and the goal as the person typed it",
              plan_saved.get("title") == S18_TITLE and plan_saved.get("goal") == S18_GOAL, {k: plan_saved.get(k) for k in ("title", "goal")})
    ctx.check("the run finished", (run or {}).get("status") == "finished", (run or {}).get("status"))
    shown = ctx.dump("dump-plan.txt")
    ctx.check("the plan screen shows the proposed title", any(l.startswith("AXStaticText") and "value=" + S18_TITLE in l for l in shown.splitlines()), [l for l in shown.splitlines() if S18_TITLE in l][:3])
    end = ctx.dump("dump-end.txt")
    header = [l for l in end.splitlines() if l.startswith("AXStaticText") and "value=" + S18_TITLE in l]
    row = [l for l in end.splitlines() if l.startswith("AXButton") and S18_TITLE in l]
    ctx.check("the run header and the run list row both show the title", bool(header) and bool(row), (header[:1], row[:1]))
    goal_lines = [l for l in end.splitlines() if "Please check the greeting" in l]
    ctx.check("the goal the person typed is not written as the name of the run", not goal_lines, goal_lines[:3])
    for name in ("ti-plan", "ti-run"):
        ctx.check("picture " + name, os.path.exists(os.path.join(ctx.out, name + ".png")), "")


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


def s17_verify(ctx):
    steps = [
        ("dump-tb-none.txt", "nothing is open", {}),
        ("dump-tb-cockpit.txt", "the Cockpit tab is the current one", {"Copilot Cockpit": "current"}),
        ("dump-tb-git-cockpit.txt", "Git is current, the Cockpit tab stays open", {"Copilot Cockpit": "open", "Git": "current"}),
        ("dump-tb-tasks.txt", "the Tasks area hides both tabs: both are only open", {"Copilot Cockpit": "open", "Git": "open"}),
        ("dump-tb-git-again.txt", "choosing Git again shows its tab", {"Copilot Cockpit": "open", "Git": "current"}),
        ("dump-tb-cockpit-closed.txt", "closing the Cockpit tab clears its mark", {"Git": "current"}),
    ]
    for dump, title, want in steps:
        # "Tasks" is an area, not a tab: it has its own selected state and is not part of this mark.
        got = {label: toolbar_value(ctx, dump, label) for label in TOOLBAR if label != "Tasks"}
        ctx.check("%s (%s)" % (title, dump), all((got[label] or "") == want.get(label, "") for label in got), got)
    for name in ("tb-none", "tb-cockpit", "tb-git-cockpit", "tb-tasks", "tb-git-again", "tb-cockpit-closed"):
        ctx.check("picture " + name, os.path.exists(os.path.join(ctx.out, name + ".png")), "")


ALL.update({
    "S7": supervisor_scenario("S7", "an answered question is logged and shown", [S7_PLAN], verify=s7_verify),
    "S8": supervisor_scenario("S8", "a question about deploying is out of scope", [S8_PLAN], verify=s8_verify),
    "S9": supervisor_scenario("S9", "supervisor off", [S9_PLAN], controls=["press label:" + SUP_TOGGLE, "value label:" + SUP_TOGGLE], verify=s9_verify),
    "S10": supervisor_scenario("S10", "repeat, cap, a new step", [S10_PLAN], seconds=300, verify=s10_verify),
    "S11": supervisor_scenario("S11", "supervisor failures", [S11_PLAN], verify=s11_verify),
    "S12": supervisor_scenario("S12", "wrong tickets", [S12_PLAN], verify=s12_verify, during=s12_during),
    "S13": supervisor_scenario("S13", "a step's model and the run's timeline", [S13_PLAN], verify=s13_verify),
    "S14": {"name": "S14", "title": "pictures of both screens", "seconds": 220, "plans": [S14_PLAN], "script": s14_script, "verify": s14_verify, "during": None},
    "S15": {"name": "S15", "title": "levers and notes on the instrument panel", "seconds": 300, "plans": [S15_PLAN], "script": s15_script, "verify": s15_verify, "during": None},
    "S20": {"name": "S20", "title": "an agent command that ends without a report", "seconds": 260, "plans": [S20_PLAN], "script": s20_script, "verify": s20_verify, "during": None},
    "S21": not_started_scenario("S21", "an agent that never takes its step, silent terminal", S21_PLAN, 260, "nothing was printed in its terminal"),
    "S22": not_started_scenario("S22", "an agent that never takes its step, repainting screen", S22_PLAN, 1290, "it made no call to MarkView in the 2"),
    "S23": reminder_scenario("S23", "an agent that stopped reporting is asked in its terminal and goes on", S23_PLAN, 1330, s23_more),
    "S24": reminder_scenario("S24", "an agent that does not answer the question is interrupted and retried", S24_PLAN, 2560, s24_more),
    "S19": reminder_scenario("S19", "a silent agent that does not answer the question is interrupted and retried", S19_PLAN, 2560, s24_more),
    "S18": {"name": "S18", "title": "the assistant's title names the run", "seconds": 200, "plans": [S18_PLAN], "script": s18_script, "verify": s18_verify, "during": None},
    "S17": {"name": "S17", "title": "toolbar marks of the singleton tabs", "seconds": 120, "plans": [], "script": s17_script, "verify": s17_verify, "during": None},
    "S16": {"name": "S16", "title": "a failed step on the instrument panel", "seconds": 200, "plans": [S16_PLAN], "script": s16_script, "verify": s16_verify, "during": None},
    "S25": {"name": "S25", "title": "the supervisor decides in the owner's place and parks what spends money", "seconds": 220, "plans": [S25_PLAN],
            "decisions": S25_DECISIONS, "script": s25_script, "verify": s25_verify, "during": None},
    "S27": {"name": "S27", "title": "the real model decides in the owner's place", "seconds": 600, "plans": [S25_PLAN], "real_decider": True,
            "script": lambda ctx: script(opening(ctx, "Prepare backups, buy the domain and verify.") + [BIG, "wait 1"] + propose_and_approve(ctx)
                                         + finish(ctx, "finished", 540) + ["snap sd-real"] + quit_app()),
            "verify": s27_verify, "during": None},
    "S26": {"name": "S26", "title": "the supervisor cannot decide: the run waits for the owner", "seconds": 200, "plans": [S26_PLAN],
            "decisions": [], "script": s26_script, "verify": s26_verify, "during": None},
})
