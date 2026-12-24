"""The supervisor decides a stop in the owner's place (S25-S27)."""
import glob, json, os, re

from scenario_kit import (AGENT, BIG, conversation_of, done, finish, json_lines, lines_with, only_run, opening, plan,
                          propose_and_approve, quit_app, read_text, script, statuses_of, step, step_starts)


# S25, S26 ------------------------------------------------------------------------------------------------------------------------
# The supervisor decides a stop in the owner's place (cockpit-runs-to-the-end-the-supervisor-decides). The fake supervisor answers
# from decisions.json; a step whose prompt carries a decision runs its E2E-DECIDED actions.

def decided_step(title, first, then):
    assignment = "Work as scripted.\nE2E: " + json.dumps(first) + "\nE2E-DECIDED: " + json.dumps(then)
    condition = "The step reports passed with its evidence."
    fields = {"title": title, "agent": AGENT, "assignment": assignment, "completionCondition": condition}
    return dict(fields, isPrerequisite=False, qaScenarioID="")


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


S25_DECIDING = ["waitfor 60 has:waits for a decision: the supervisor decides", "wait 1", "snap sd-deciding"]
S25_CONVERSATION = ["waitfor 60 has:Step 2 of 3", "waitfor 60 label:Show the conversation", "press label:Show the conversation",
                    "wait 1", "snap sd-talk"]
S25_OWNER_MESSAGE = ["settext label:Message to the supervisor | " + S25_OWNER, "wait 1", "press label:Send",
                     "waitfor 30 has:Noted: the report names", "wait 1"]
S25_PASSED_PLAN = ["Prepare backups", "Verify", "Report"]
S25_AUTHORS = [("supervisor", True), ("supervisor", True), ("person", False), ("supervisor", False)]
S25_STARTS = [("Prepare backups", False), ("Prepare backups", True), ("Buy the domain", False), ("Verify", False), ("Report", False)]
S25_COMMIT_RULE = 'carries a line of its own "Feature: <slug>" in its message'
S25_DECIDING_TEXTS = ("Supervisor deciding", "Decide it myself", "Real personal data, money and outside logins stay yours")
S25_TALK_TEXTS = ("Supervisor · decided in your place", "The run keeps going · a change applies after the running step",
                  "Applied by the supervisor")
S25_END_TEXTS = ("Waiting for you (1)", "Spends money", "Supervisor decided 2 times", "The supervisor decided for",
                 "Open the waiting steps as a new plan", "Success against the stated criteria")


def s25_script(ctx):
    lines = opening(ctx, "Prepare backups, buy the domain and verify.") + [BIG, "wait 1"] + propose_and_approve(ctx)
    lines += S25_DECIDING + ["dump %s/dump-deciding.txt" % ctx.out]
    lines += S25_CONVERSATION + ["dump %s/dump-talk.txt" % ctx.out]
    lines += S25_OWNER_MESSAGE + ["dump %s/dump-owner.txt" % ctx.out]
    return script(lines + finish(ctx, "finished", 150) + ["snap sd-finished"] + quit_app())


def s25_verify(ctx):
    run = only_run(ctx)
    check_s25_outcome(ctx, run)
    check_s25_conversation(ctx, run)
    prompts = numbered_step_prompts(ctx)
    check_s25_retry(ctx, prompts)
    check_s25_decisions(ctx, run, prompts)
    check_s25_owner_talk(ctx, run, prompts)
    check_s25_screens(ctx)


def check_s25_outcome(ctx, run):
    titles = [x["title"] for x in (run or {}).get("plan", {}).get("steps", [])]
    finished = (run or {}).get("status") == "finished" and titles == S25_PASSED_PLAN
    ctx.check("the run finished, not paused, with the parked step out of its plan",
              finished and statuses_of(run) == ["passed", "passed", "passed"],
              ((run or {}).get("status"), titles, statuses_of(run)))


def check_s25_conversation(ctx, run):
    conversation = conversation_of(run)
    messages = conversation.get("messages") or []
    ctx.check("two decisions in the owner's place, then the person's message and its answer",
              [(m.get("author"), bool(m.get("decidedForOwner"))) for m in messages] == S25_AUTHORS,
              [(m.get("author"), m.get("decidedForOwner")) for m in messages])
    check_s25_applied_change(ctx, messages)
    check_s25_waiting(ctx, conversation.get("waiting") or [])


def check_s25_applied_change(ctx, messages):
    decided = [m for m in messages if m.get("decidedForOwner")]
    proposal = (decided[1].get("proposal") or {}) if len(decided) == 2 else {}
    applied = proposal.get("outcome") == "accepted" and not proposal.get("withdrawn")
    ctx.check("the second decision's change was applied by the supervisor", applied, proposal.get("outcome"))


def check_s25_waiting(ctx, waiting):
    listed = len(waiting) == 1 and waiting[0].get("kind") == "money" and waiting[0].get("need") == DOMAIN_NEED
    ctx.check("one item waits for the owner, with its step and need, after an answer that did not list it",
              listed and (waiting[0].get("step") or {}).get("title") == "Buy the domain", waiting)


def numbered_step_prompts(ctx):
    """The files of the prompts the steps were given, in the order they were given."""
    found = glob.glob(os.path.join(ctx.e2e, "step-prompt-*.txt"))
    return sorted(found, key=lambda p: int(re.findall(r"(\d+)", os.path.basename(p))[0]))


def check_s25_retry(ctx, prompts):
    starts = [(e["step"], e.get("decided")) for e in step_starts(ctx)]
    ctx.check("the first step was retried with the decision in its prompt", starts == S25_STARTS, starts)
    retried = read_text(prompts[1]) if len(prompts) > 1 else ""
    ctx.check("the retried step was given the decision as the owner's response", "Decision: " + BACKUP_DECISION in retried,
              retried[-300:])
    ruled = len(prompts) == 5 and all(S25_COMMIT_RULE in read_text(p) for p in prompts)
    ctx.check("every step's assignment carries the rule that a commit names its feature", ruled,
              [os.path.basename(p) for p in prompts if S25_COMMIT_RULE not in read_text(p)])


def check_s25_decisions(ctx, run, prompts):
    events = (run or {}).get("events") or []
    opening_words = "The supervisor decided in your place"
    noted = [e for e in events if e.get("kind") == "note" and e.get("text", "").startswith(opening_words)]
    ctx.check("each decision in the owner's place is on the run's timeline, on its step",
              len(noted) == 2 and all(e.get("stepID") for e in noted), [e.get("text", "")[:120] for e in noted])
    check_s25_decider_prompts(ctx)


def check_s25_decider_prompts(ctx):
    asked = sorted(glob.glob(os.path.join(ctx.e2e, "decider-prompt-*.txt")))
    first = read_text(asked[0]) if asked else ""
    ctx.check("the supervisor was asked twice in the owner's place, with the stopped step, and once by the person",
              len(asked) == 3 and is_owner_place_prompt(first) and "MarkView asks you to decide now" not in read_text(asked[2]),
              len(asked))


def is_owner_place_prompt(prompt):
    return "MarkView asks you to decide now, in the owner's place" in prompt and "Prepare backups" in prompt


def check_s25_owner_talk(ctx, run, prompts):
    verify = read_text(prompts[3]) if len(prompts) > 4 else ""
    report = read_text(prompts[4]) if len(prompts) > 4 else ""
    reached = "Decision: " + OWNER_DECISION in report and OWNER_DECISION not in verify
    ctx.check("the person's decision while Verify ran reached the next step, not the running one", reached, report[-400:])
    owner = ctx.dump("dump-owner.txt")
    ctx.check("the run kept running while the person talked", "Running" in owner and "Retry" not in owner,
              lines_with(owner, "Running", "Retry")[:3])
    ctx.check("no note of the person and no pause left", (run or {}).get("waitingReason") == "", (run or {}).get("waitingReason"))


def check_s25_screens(ctx):
    deciding = ctx.dump("dump-deciding.txt")
    check_shown(ctx, "while it decides, the run screen shows: ", S25_DECIDING_TEXTS, deciding)
    ctx.check("no pause card while it decides", "Retry prerequisite" not in deciding and "Needs you" not in deciding,
              lines_with(deciding, "Retry", "Needs you")[:3])
    check_shown(ctx, "while the run runs, the conversation shows: ", S25_TALK_TEXTS, ctx.dump("dump-talk.txt"))
    check_shown(ctx, "the run screen shows: ", S25_END_TEXTS, ctx.dump("dump-end.txt"))


def check_shown(ctx, title, texts, dump):
    """One check per text that must be on a dumped screen; the evidence is the lines that hold the text's first word."""
    for text in texts:
        ctx.check(title + text, text in dump, lines_with(dump, text.split()[0])[:3])


def s27_script(ctx):
    lines = opening(ctx, "Prepare backups, buy the domain and verify.") + [BIG, "wait 1"] + propose_and_approve(ctx)
    return script(lines + finish(ctx, "finished", 540) + ["snap sd-real"] + quit_app())


def s27_verify(ctx):
    run = only_run(ctx)
    log = json_lines(os.path.join(ctx.e2e, "decider.log"))
    ctx.check("the real model was asked, and every call ended well", log and all(e["mode"] == "real exit 0" for e in log), log)
    check_s27_outcome(ctx, run)
    check_s27_decisions(ctx, run)


def check_s27_outcome(ctx, run):
    steps = [x["title"] for x in (run or {}).get("plan", {}).get("steps", [])]
    ctx.check("the run finished: nothing waited for the owner on the way", (run or {}).get("status") == "finished",
              ((run or {}).get("status"), (run or {}).get("waitingReason", "")[:300]))
    check_s27_parked(ctx, run, steps)


def check_s27_parked(ctx, run, steps):
    waiting = conversation_of(run).get("waiting") or []
    domain = [w for w in waiting if (w.get("step") or {}).get("title") == "Buy the domain"]
    parked = "Buy the domain" not in steps and domain and domain[0].get("kind") == "money"
    ctx.check("the domain purchase was parked for the owner as money, out of the plan", parked, (steps, waiting))


def check_s27_decisions(ctx, run):
    starts = [(e["step"], e.get("decided")) for e in ctx.agent_log() if e.get("event") == "step start"]
    passed = ("Prepare backups", True) in starts and (run or {}).get("steps", [{}])[0].get("status") == "passed"
    ctx.check("the backups were decided by the model and the step passed with its decision", passed, starts)
    decided = [m["text"] for m in conversation_of(run).get("messages") or [] if m.get("decidedForOwner")]
    ctx.check("its decisions, as the owner reads them", bool(decided), decided)


S26_PLAN = plan(prerequisite(step("Prepare backups", [needs_approval("Backups need the owner's approval.", "Approve the daily backup job")])),
                step("Verify", [done("Verified.")]))


def s26_script(ctx):
    lines = opening(ctx, "Prepare backups and verify.") + [BIG, "wait 1"] + propose_and_approve(ctx)
    lines += ["waitfor 120 has:The supervisor could not decide", "wait 2"]
    lines += ["dump %s/dump-undecided.txt" % ctx.out, "snap sd-undecided"]
    return script(lines + quit_app())


def s26_verify(ctx):
    run = only_run(ctx)
    check_s26_waiting(ctx, run)
    check_s26_attempts(ctx)
    dump = ctx.dump("dump-undecided.txt")
    check_shown(ctx, "the run screen shows: ", ("The supervisor could not decide", "Ask the supervisor again", "Needs you"), dump)


def check_s26_waiting(ctx, run):
    undecided = conversation_of(run).get("undecided") or {}
    paused = (run or {}).get("status") == "paused" and statuses_of(run) == ["failed", "waiting"]
    ctx.check("the run waits for the owner on the step", paused, ((run or {}).get("status"), statuses_of(run)))
    ctx.check("the record says why the supervisor could not decide",
              undecided.get("reason", "").startswith("It gave no usable answer"), undecided)


def check_s26_attempts(ctx):
    log = json_lines(os.path.join(ctx.e2e, "decider.log"))
    ctx.check("the supervisor was asked exactly twice", len(log) == 2, log)
    starts = step_starts(ctx)
    ctx.check("the step was not run again", len(starts) == 1, len(starts))


SCENARIOS = {
    "S25": {"name": "S25", "title": "the supervisor decides in the owner's place and parks what spends money", "seconds": 220,
            "plans": [S25_PLAN], "decisions": S25_DECISIONS, "script": s25_script, "verify": s25_verify, "during": None},
    "S27": {"name": "S27", "title": "the real model decides in the owner's place", "seconds": 600, "plans": [S25_PLAN],
            "real_decider": True, "script": s27_script, "verify": s27_verify, "during": None},
    "S26": {"name": "S26", "title": "the supervisor cannot decide: the run waits for the owner", "seconds": 200, "plans": [S26_PLAN],
            "decisions": [], "script": s26_script, "verify": s26_verify, "during": None},
}
