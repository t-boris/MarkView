#!/usr/bin/python3
"""A scripted stand-in for the `claude` command line, used by the Cockpit end-to-end checks.

MarkView runs `claude` in two ways and this file answers both without a model:

* Planning (`claude -p … --json-schema …`, prompt on stdin): prints the next plan of $E2E_DIR/plans.json as the structured answer.
  The prompt MarkView sent is kept in $E2E_DIR/planner-prompt-<n>.txt.
* The supervisor (`claude -p … --system-prompt "You are the supervisor of a Copilot Cockpit run …"`): answers by keywords in the
  question, as a structured {answer, outOfScope}. "deploy", "production", "secret" or "password" -> outOfScope; "FAIL-EXIT" always
  exits 1, "FAIL-GARBAGE" prints an answer that is not the schema, "FAIL-ONCE" exits 1 the first time it is asked. Every call is
  appended to $E2E_DIR/supervisor.log and its prompt kept in $E2E_DIR/supervisor-prompt-<n>.txt.
* The supervisor deciding a stop in the owner's place (the same system-prompt opening; the prompt ends with "MarkView asks you to
  decide now"), or answering the person's message that holds "E2E-OWNER": prints the next answer of $E2E_DIR/decisions.json as the
  structured answer; an entry "FAIL" (or no file, or no entry left) exits 1; an answer with "_delay": <seconds> is given after that
  delay. With $E2E_REAL_CLAUDE set, the real `claude` at that path answers instead, run with the same arguments and prompt and with
  $E2E_REAL_HOME as its home (its sign-in): the model's own decision. Every call is appended to $E2E_DIR/decider.log
  and its prompt kept in $E2E_DIR/decider-prompt-<n>.txt (the real answer in decider-answer-<n>.txt).
* A Cockpit step (an interactive terminal: `claude update && claude … --mcp-config <json>`): reads the pasted assignment, takes the
  actions listed in the step's assignment after the marker `E2E:` and ends; when its prompt carries a decision given to the step
  ("Decision: "), the actions after `E2E-DECIDED:` instead, when the assignment has them; an assignment the supervisor rewrote
  without the script runs the script of the planned step of the same title. Each action is one JSON object:
    {"call": "<markview tool>", "args": {…}}   one MarkView tool call through `MarkView --project-call`, from this process
    {"write": "<file>", "text": "…"}           write a file in the project (append with "append": true)
    {"commit": "<message>"}                    git add -A and commit
    {"sleep": <seconds>}                       work for a while
    {"chatter": <seconds>}                     print a line every second and call nothing, as an idle screen that repaints
    {"await_input": <seconds>}                 repaint like chatter until a line is typed into the terminal (Cockpit's reminder)
    {"quit": "<last words>"}                   print the words and end without a report, as a CLI that refuses to go on
    {"progress": {…}}                          markview_cockpit_report_progress with the ticket of this step
    {"complete": {"passed": true, "detail": "…", "build": ""}}   markview_cockpit_complete_step with the ticket of this step
    {"ask_many": {"template": "Question {i}?", "start": 1, "count": 26}}   markview_cockpit_ask once per i, results summarised
    {"note": "…"}                              only logged
  Every action and its outcome is appended to $E2E_DIR/agent.log (one JSON object per line).

The process is a child of the step's terminal shell, so a tool call it makes reaches MarkView with the same process ancestry as the
MCP server of a real agent (`--project-call` asks the same app socket with the same ancestor pids).
"""
import contextlib, json, os, re, select, subprocess, sys, termios, time, tty

E2E = os.environ.get("E2E_DIR", "")


def append_log(name, entry):
    entry["t"] = round(time.time(), 2)
    with open(os.path.join(E2E, name), "a") as f:
        f.write(json.dumps(entry) + "\n")


def log(entry):
    append_log("agent.log", entry)


def next_call(name):
    """The number of this call of `name` in the scenario, from 1; kept in $E2E_DIR/<name>.count."""
    counter = os.path.join(E2E, name + ".count")
    n = (int(open(counter).read()) if os.path.exists(counter) else 0) + 1
    open(counter, "w").write(str(n))
    return n


def keep_prompt(name, n, text):
    open(os.path.join(E2E, "%s-prompt-%d.txt" % (name, n)), "w").write(text)


def print_result(result="", **fields):
    """One answer in the shape of `claude -p --output-format json`."""
    usage = {"input_tokens": 1, "output_tokens": 1}
    body = dict(type="result", subtype="success", is_error=False, result=result, **fields, total_cost_usd=0.0, usage=usage)
    print(json.dumps(body), flush=True)


def fails_this_call(lowered):
    """"FAIL-EXIT" in the question always fails the call, "FAIL-ONCE" only the first time it is asked."""
    once = os.path.join(E2E, "supervisor.failed-once")
    if "fail-exit" not in lowered and not ("fail-once" in lowered and not os.path.exists(once)):
        return False
    if "fail-once" in lowered:
        open(once, "w").write("1")
    return True


def supervisor_answer(question):
    lowered = question.lower()
    outside = any(word in lowered for word in ("deploy", "production", "secret", "password"))
    text = "Do not do this; record it as a blocker." if outside else "Take the conservative option for: " + question[:60]
    return {"answer": text, "outOfScope": outside}


def supervisor():
    prompt = sys.stdin.read()
    if "MarkView asks you to decide now" in prompt or "E2E-OWNER" in prompt:
        return decider(prompt)
    n = next_call("supervisor")
    keep_prompt("supervisor", n, prompt)
    m = re.search(r"The agent's question: (.*)", prompt)
    question = m.group(1) if m else ""
    entry = {"event": "supervisor", "n": n, "question": question}
    lowered = question.lower()
    if fails_this_call(lowered):
        entry["mode"] = "exit 1"
        append_log("supervisor.log", entry)
        sys.stderr.write("fake supervisor failure\n")
        sys.exit(1)
    if "fail-garbage" in lowered:
        entry["mode"] = "garbage"
        append_log("supervisor.log", entry)
        print_result("I think so")
        return
    answer = supervisor_answer(question)
    entry["mode"] = "outOfScope" if answer["outOfScope"] else "answered"
    append_log("supervisor.log", entry)
    print_result(structured_output=answer)


def probe_free_environment():
    """This process's environment without what injects the probe into a child."""
    return {k: v for k, v in os.environ.items() if not k.startswith("DYLD_") and not k.startswith("MV_PROBE")}


def real_decider(real, prompt, n):
    """The real `claude` answers with the person's own sign-in; its answer and exit code are passed on."""
    env = probe_free_environment()
    env.pop("CFFIXED_USER_HOME", None)
    env["HOME"] = os.environ.get("E2E_REAL_HOME", env.get("HOME", ""))
    started = time.time()
    done = subprocess.run([real] + sys.argv[1:], input=prompt, capture_output=True, text=True, env=env)
    open(os.path.join(E2E, "decider-answer-%d.txt" % n), "w").write(done.stdout[-20000:] + "\n--- stderr\n" + done.stderr[-4000:])
    seconds = round(time.time() - started)
    append_log("decider.log", {"event": "decider", "n": n, "mode": "real exit %d" % done.returncode, "seconds": seconds})
    sys.stdout.write(done.stdout)
    sys.stderr.write(done.stderr)
    sys.exit(done.returncode)


def scripted_decision(n):
    """The n-th entry of decisions.json, after its "_delay" when it has one."""
    path = os.path.join(E2E, "decisions.json")
    decisions = json.load(open(path)) if os.path.exists(path) else []
    answer = decisions[n - 1] if n <= len(decisions) else "FAIL"
    if isinstance(answer, dict) and "_delay" in answer:
        # A supervisor that takes a while, so that the run screen can be seen while it decides.
        answer = dict(answer)
        time.sleep(answer.pop("_delay"))
    return answer


def decider(prompt):
    n = next_call("decider")
    keep_prompt("decider", n, prompt)
    real = os.environ.get("E2E_REAL_CLAUDE")
    if real:
        real_decider(real, prompt, n)
    answer = scripted_decision(n)
    append_log("decider.log", {"event": "decider", "n": n, "mode": "exit 1" if answer == "FAIL" else "answered"})
    if answer == "FAIL":
        sys.stderr.write("fake decider failure\n")
        sys.exit(1)
    print_result(structured_output=answer)


def planned_steps():
    """Every step of every plan of the scenario."""
    plans = json.load(open(os.path.join(E2E, "plans.json")))
    return [step for plan in plans for step in plan.get("steps", [])]


def planner():
    prompt = sys.stdin.read()
    n = next_call("planner")
    keep_prompt("planner", n, " ".join(sys.argv[1:]) + "\n---\n" + prompt)
    plans = json.load(open(os.path.join(E2E, "plans.json")))
    plan = plans[min(n - 1, len(plans) - 1)]
    log({"event": "plan", "call": n})
    print_result(structured_output=plan)


@contextlib.contextmanager
def raw_terminal():
    """The terminal in raw mode, as a real agent has it; yields its file descriptor."""
    fd = sys.stdin.fileno()
    old = termios.tcgetattr(fd)
    tty.setraw(fd)
    try:
        yield fd
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, old)


def without_paste_marks(data):
    return data.decode("utf-8", "replace").replace("\x1b[200~", "").replace("\x1b[201~", "")


def ends_line(data):
    return data.endswith(b"\r") or data.endswith(b"\n")


def read_assignment():
    """The pasted prompt of the step: bracketed paste, then Enter."""
    with raw_terminal() as fd:
        print("Fake Claude Code ready\r\n> ", end="", flush=True)
        data = b""
        while not (b"\x1b[201~" in data and ends_line(data)):
            ready, _, _ = select.select([fd], [], [], 120)
            if not ready:
                return None
            chunk = os.read(fd, 65536)
            if not chunk:
                return None
            data += chunk
        return without_paste_marks(data)


def markview_binary():
    args = sys.argv[1:]
    if "--mcp-config" in args:
        config = json.loads(args[args.index("--mcp-config") + 1])
        for server in config.get("mcpServers", {}).values():
            return server["command"]
    return None


class Agent:
    """One step's agent: where it works, how it reaches MarkView and the ticket of its step."""

    def __init__(self, binary, root, ticket):
        self.binary = binary
        self.root = root
        self.ticket = ticket

    def call(self, tool, args):
        args = dict(args)
        if tool == "markview_cockpit_ask":
            args.setdefault("ticket", self.ticket)
        command = [self.binary, "--project-call", tool, json.dumps(args)]
        try:
            done = subprocess.run(command, capture_output=True, text=True, timeout=90, env=probe_free_environment(), cwd=self.root)
            return {"exit": done.returncode, "output": (done.stdout + done.stderr).strip()[:600]}
        except subprocess.TimeoutExpired:
            return {"exit": -1, "output": "timed out"}


def call_tool(agent, action):
    return agent.call(action["call"], action.get("args", {}))


def ask_many(agent, action):
    spec = action["ask_many"]
    first = spec.get("start", 1)
    results = []
    for i in range(first, first + spec["count"]):
        r = agent.call("markview_cockpit_ask", {"question": spec["template"].format(i=i)})
        results.append([i, r["exit"], r["output"][:110]])
    return {"asked": spec["count"], "results": results}


def write_file(agent, action):
    path = os.path.join(agent.root, action["write"])
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "a" if action.get("append") else "w") as f:
        f.write(action.get("text", ""))
    return {"written": action["write"]}


def commit(agent, action):
    command = "git add -A && git commit -q -m %s" % json.dumps(action["commit"])
    done = subprocess.run(command, shell=True, capture_output=True, text=True, cwd=agent.root)
    return {"exit": done.returncode, "output": (done.stdout + done.stderr).strip()[:300]}


def sleep(agent, action):
    time.sleep(action["sleep"])
    return {"slept": action["sleep"]}


def chatter(agent, action):
    """An idle screen that repaints: a line every second and no call."""
    for tick in range(int(action["chatter"])):
        print("idle %d\r" % tick, flush=True)
        time.sleep(1)
    return {"chattered": action["chatter"]}


def await_input(agent, action):
    """An agent that ended its turn and waits at its prompt, repainting: it goes on when something is typed to it."""
    typed = b""
    with raw_terminal() as fd:
        for tick in range(int(action["await_input"])):
            print("idle %d\r" % tick, flush=True)
            ready, _, _ = select.select([fd], [], [], 1)
            if not ready:
                continue
            typed += os.read(fd, 65536)
            if ends_line(typed):
                break
    return {"typed": without_paste_marks(typed).strip()}


def quit_words(agent, action):
    """The words of an agent that refuses to go on; `perform` ends the process after logging them."""
    return {"quit": action["quit"]}


def report_progress(agent, action):
    return agent.call("markview_cockpit_report_progress", dict(action["progress"], ticket=agent.ticket))


def complete_step(agent, action):
    body = dict(action["complete"], ticket=agent.ticket)
    body.setdefault("build", "")
    return agent.call("markview_cockpit_complete_step", body)


def note(agent, action):
    return {"note": action.get("note", "")}


# The first key an action has decides what it does; an action with none of them is a note.
ACTIONS = (("call", call_tool), ("ask_many", ask_many), ("write", write_file), ("commit", commit), ("sleep", sleep),
           ("chatter", chatter), ("await_input", await_input), ("quit", quit_words), ("progress", report_progress),
           ("complete", complete_step))


def perform(agent, title, action):
    entry = {"event": "action", "step": title, "action": action}
    # Logged before it runs: a step that is stopped in the middle of an action still leaves this line.
    log({"event": "action start", "step": title, "action": action})
    handler = next((run for key, run in ACTIONS if key in action), note)
    entry["result"] = handler(agent, action)
    log(entry)
    if handler is quit_words:
        print(action["quit"] + "\r", flush=True)
        sys.exit(3)


def step_task(text):
    """The assignment and prior results that MarkView pasted into the prompt."""
    marker = text.index("Assignment and prior results (JSON):")
    start = text.index("{", marker)
    task, _ = json.JSONDecoder().raw_decode(text[start:])
    return task


def scripted_assignment(task):
    assignment = task["step"]["assignment"]
    if "E2E:" in assignment:
        return assignment
    # The supervisor rewrote the assignment (a real model treats the script as data and drops it): the step keeps the script of
    # the planned step of the same title.
    planned = [s for s in planned_steps() if s.get("title") == task["step"]["title"]]
    return planned[0]["assignment"] if planned else assignment


def scripted_actions(assignment, decided):
    if decided:
        return json.loads(assignment[assignment.index("E2E-DECIDED:") + 12:])
    scripted = assignment.split("E2E-DECIDED:")[0]
    return json.loads(scripted[scripted.index("E2E:") + 4:]) if "E2E:" in scripted else []


def step():
    text = read_assignment()
    if text is None:
        log({"event": "no assignment"})
        return
    kept = len([f for f in os.listdir(E2E) if f.startswith("step-prompt-")]) + 1
    keep_prompt("step", kept, text)
    ticket = re.search(r"ticket ([0-9A-Fa-f-]{36})", text)
    task = step_task(text)
    title = task["step"]["title"]
    assignment = scripted_assignment(task)
    decided = "E2E-DECIDED:" in assignment and "Decision: " in text
    actions = scripted_actions(assignment, decided)
    agent = Agent(markview_binary(), os.getcwd(), ticket.group(1) if ticket else "")
    argv = [a[:80] for a in sys.argv[1:]]
    log({"event": "step start", "argv": argv, "step": title, "ticket": bool(agent.ticket), "root": agent.root,
         "binary": bool(agent.binary), "controls": task.get("controls"), "decided": decided})
    for action in actions:
        perform(agent, title, action)
    log({"event": "step end", "step": title})
    # A real agent's session ends with its report; a step without a `complete` action leaves the terminal open until it is closed.
    if not any("complete" in a for a in actions):
        time.sleep(3600)


if __name__ == "__main__":
    argv = sys.argv[1:]
    if argv[:1] == ["update"]:
        sys.exit(0)
    if "-p" in argv:
        system = argv[argv.index("--system-prompt") + 1] if "--system-prompt" in argv else ""
        if system.startswith("You are the supervisor of a Copilot Cockpit run"):
            supervisor()
        else:
            planner()
    else:
        try:
            step()
        except Exception:
            import traceback
            log({"event": "step crashed", "trace": traceback.format_exc()})
            raise
