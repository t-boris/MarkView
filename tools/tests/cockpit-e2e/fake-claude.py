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
import json, os, re, select, subprocess, sys, termios, time, tty

E2E = os.environ.get("E2E_DIR", "")


def log(entry):
    entry["t"] = round(time.time(), 2)
    with open(os.path.join(E2E, "agent.log"), "a") as f:
        f.write(json.dumps(entry) + "\n")


def supervisor():
    prompt = sys.stdin.read()
    if "MarkView asks you to decide now" in prompt or "E2E-OWNER" in prompt:
        return decider(prompt)
    counter = os.path.join(E2E, "supervisor.count")
    n = (int(open(counter).read()) if os.path.exists(counter) else 0) + 1
    open(counter, "w").write(str(n))
    open(os.path.join(E2E, "supervisor-prompt-%d.txt" % n), "w").write(prompt)
    m = re.search(r"The agent's question: (.*)", prompt)
    question = m.group(1) if m else ""
    entry = {"event": "supervisor", "n": n, "question": question}
    lowered = question.lower()
    once = os.path.join(E2E, "supervisor.failed-once")
    if "fail-exit" in lowered or ("fail-once" in lowered and not os.path.exists(once)):
        if "fail-once" in lowered:
            open(once, "w").write("1")
        entry["mode"] = "exit 1"
        slog(entry)
        sys.stderr.write("fake supervisor failure\n")
        sys.exit(1)
    if "fail-garbage" in lowered:
        entry["mode"] = "garbage"
        slog(entry)
        print(json.dumps({"type": "result", "subtype": "success", "is_error": False, "result": "I think so", "total_cost_usd": 0.0,
                          "usage": {"input_tokens": 1, "output_tokens": 1}}), flush=True)
        return
    outside = any(word in lowered for word in ("deploy", "production", "secret", "password"))
    answer = {"answer": "Do not do this; record it as a blocker." if outside else "Take the conservative option for: " + question[:60],
              "outOfScope": outside}
    entry["mode"] = "outOfScope" if outside else "answered"
    slog(entry)
    print(json.dumps({"type": "result", "subtype": "success", "is_error": False, "result": "", "structured_output": answer,
                      "total_cost_usd": 0.0, "usage": {"input_tokens": 1, "output_tokens": 1}}), flush=True)


def decider(prompt):
    counter = os.path.join(E2E, "decider.count")
    n = (int(open(counter).read()) if os.path.exists(counter) else 0) + 1
    open(counter, "w").write(str(n))
    open(os.path.join(E2E, "decider-prompt-%d.txt" % n), "w").write(prompt)
    real = os.environ.get("E2E_REAL_CLAUDE")
    if real:
        env = {k: v for k, v in os.environ.items() if not k.startswith("DYLD_") and not k.startswith("MV_PROBE") and k != "CFFIXED_USER_HOME"}
        env["HOME"] = os.environ.get("E2E_REAL_HOME", env.get("HOME", ""))
        started = time.time()
        done = subprocess.run([real] + sys.argv[1:], input=prompt, capture_output=True, text=True, env=env)
        open(os.path.join(E2E, "decider-answer-%d.txt" % n), "w").write(done.stdout[-20000:] + "\n--- stderr\n" + done.stderr[-4000:])
        with open(os.path.join(E2E, "decider.log"), "a") as f:
            f.write(json.dumps({"event": "decider", "n": n, "mode": "real exit %d" % done.returncode, "seconds": round(time.time() - started),
                                "t": round(time.time(), 2)}) + "\n")
        sys.stdout.write(done.stdout)
        sys.stderr.write(done.stderr)
        sys.exit(done.returncode)
    path = os.path.join(E2E, "decisions.json")
    decisions = json.load(open(path)) if os.path.exists(path) else []
    answer = decisions[n - 1] if n <= len(decisions) else "FAIL"
    if isinstance(answer, dict) and "_delay" in answer:
        # A supervisor that takes a while, so that the run screen can be seen while it decides.
        answer = dict(answer)
        time.sleep(answer.pop("_delay"))
    entry = {"event": "decider", "n": n, "mode": "exit 1" if answer == "FAIL" else "answered", "t": round(time.time(), 2)}
    with open(os.path.join(E2E, "decider.log"), "a") as f:
        f.write(json.dumps(entry) + "\n")
    if answer == "FAIL":
        sys.stderr.write("fake decider failure\n")
        sys.exit(1)
    print(json.dumps({"type": "result", "subtype": "success", "is_error": False, "result": "", "structured_output": answer,
                      "total_cost_usd": 0.0, "usage": {"input_tokens": 1, "output_tokens": 1}}), flush=True)


def slog(entry):
    entry["t"] = round(time.time(), 2)
    with open(os.path.join(E2E, "supervisor.log"), "a") as f:
        f.write(json.dumps(entry) + "\n")


def planner():
    prompt = sys.stdin.read()
    counter = os.path.join(E2E, "planner.count")
    n = int(open(counter).read()) if os.path.exists(counter) else 0
    open(counter, "w").write(str(n + 1))
    open(os.path.join(E2E, "planner-prompt-%d.txt" % (n + 1)), "w").write(" ".join(sys.argv[1:]) + "\n---\n" + prompt)
    plans = json.load(open(os.path.join(E2E, "plans.json")))
    plan = plans[min(n, len(plans) - 1)]
    log({"event": "plan", "call": n + 1})
    print(json.dumps({"type": "result", "subtype": "success", "is_error": False, "result": "", "structured_output": plan,
                      "total_cost_usd": 0.0, "usage": {"input_tokens": 1, "output_tokens": 1}}), flush=True)


def read_assignment():
    """The pasted prompt of the step: bracketed paste, then Enter. The terminal is put in raw mode, as a real agent does."""
    fd = sys.stdin.fileno()
    old = termios.tcgetattr(fd)
    tty.setraw(fd)
    try:
        print("Fake Claude Code ready\r\n> ", end="", flush=True)
        data = b""
        while True:
            ready, _, _ = select.select([fd], [], [], 120)
            if not ready:
                return None
            chunk = os.read(fd, 65536)
            if not chunk:
                return None
            data += chunk
            if b"\x1b[201~" in data and (data.endswith(b"\r") or data.endswith(b"\n")):
                break
        text = data.decode("utf-8", "replace").replace("\x1b[200~", "").replace("\x1b[201~", "")
        return text
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, old)


def markview_binary():
    args = sys.argv[1:]
    if "--mcp-config" in args:
        config = json.loads(args[args.index("--mcp-config") + 1])
        for server in config.get("mcpServers", {}).values():
            return server["command"]
    return None


def call(binary, root, tool, args, ticket=""):
    env = {k: v for k, v in os.environ.items() if not k.startswith("DYLD_") and not k.startswith("MV_PROBE")}
    args = dict(args)
    if tool == "markview_cockpit_ask":
        args.setdefault("ticket", ticket)
    try:
        done = subprocess.run([binary, "--project-call", tool, json.dumps(args)], capture_output=True, text=True, timeout=90, env=env, cwd=root)
        return {"exit": done.returncode, "output": (done.stdout + done.stderr).strip()[:600]}
    except subprocess.TimeoutExpired:
        return {"exit": -1, "output": "timed out"}


def step():
    text = read_assignment()
    if text is None:
        log({"event": "no assignment"})
        return
    kept = len([f for f in os.listdir(E2E) if f.startswith("step-prompt-")]) + 1
    open(os.path.join(E2E, "step-prompt-%d.txt" % kept), "w").write(text)
    ticket = re.search(r"ticket ([0-9A-Fa-f-]{36})", text)
    marker = text.index("Assignment and prior results (JSON):")
    start = text.index("{", marker)
    task, _ = json.JSONDecoder().raw_decode(text[start:])
    title = task["step"]["title"]
    assignment = task["step"]["assignment"]
    if "E2E:" not in assignment:
        # The supervisor rewrote the assignment (a real model treats the script as data and drops it): the step keeps the script of
        # the planned step of the same title.
        planned = [s for p in json.load(open(os.path.join(E2E, "plans.json"))) for s in p.get("steps", []) if s.get("title") == title]
        if planned:
            assignment = planned[0]["assignment"]
    decided = "E2E-DECIDED:" in assignment and "Decision: " in text
    if decided:
        actions = json.loads(assignment[assignment.index("E2E-DECIDED:") + 12:])
    else:
        scripted = assignment.split("E2E-DECIDED:")[0]
        actions = json.loads(scripted[scripted.index("E2E:") + 4:]) if "E2E:" in scripted else []
    binary = markview_binary()
    ticket = ticket.group(1) if ticket else ""
    root = os.getcwd()
    log({"event": "step start", "argv": [a[:80] for a in sys.argv[1:]], "step": title, "ticket": bool(ticket), "root": root, "binary": bool(binary), "controls": task.get("controls"),
         "decided": decided})
    for action in actions:
        entry = {"event": "action", "step": title, "action": action}
        # Logged before it runs: a step that is stopped in the middle of an action still leaves this line.
        log({"event": "action start", "step": title, "action": action})
        if "call" in action:
            entry["result"] = call(binary, root, action["call"], action.get("args", {}), ticket)
        elif "ask_many" in action:
            spec = action["ask_many"]
            results = []
            for i in range(spec.get("start", 1), spec.get("start", 1) + spec["count"]):
                r = call(binary, root, "markview_cockpit_ask", {"question": spec["template"].format(i=i)}, ticket)
                results.append([i, r["exit"], r["output"][:110]])
            entry["result"] = {"asked": spec["count"], "results": results}
        elif "write" in action:
            path = os.path.join(root, action["write"])
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "a" if action.get("append") else "w") as f:
                f.write(action.get("text", ""))
            entry["result"] = {"written": action["write"]}
        elif "commit" in action:
            done = subprocess.run("git add -A && git commit -q -m %s" % json.dumps(action["commit"]), shell=True, capture_output=True, text=True, cwd=root)
            entry["result"] = {"exit": done.returncode, "output": (done.stdout + done.stderr).strip()[:300]}
        elif "sleep" in action:
            time.sleep(action["sleep"])
            entry["result"] = {"slept": action["sleep"]}
        elif "chatter" in action:
            # An idle screen that repaints: a line every second and no call.
            for tick in range(int(action["chatter"])):
                print("idle %d\r" % tick, flush=True)
                time.sleep(1)
            entry["result"] = {"chattered": action["chatter"]}
        elif "await_input" in action:
            # An agent that ended its turn and waits at its prompt, repainting: it goes on when something is typed to it.
            fd = sys.stdin.fileno()
            old = termios.tcgetattr(fd)
            tty.setraw(fd)
            typed = b""
            try:
                for tick in range(int(action["await_input"])):
                    print("idle %d\r" % tick, flush=True)
                    ready, _, _ = select.select([fd], [], [], 1)
                    if ready:
                        typed += os.read(fd, 65536)
                        if typed.endswith(b"\r") or typed.endswith(b"\n"):
                            break
            finally:
                termios.tcsetattr(fd, termios.TCSADRAIN, old)
            entry["result"] = {"typed": typed.decode("utf-8", "replace").replace("\x1b[200~", "").replace("\x1b[201~", "").strip()}
        elif "quit" in action:
            entry["result"] = {"quit": action["quit"]}
            log(entry)
            print(action["quit"] + "\r", flush=True)
            sys.exit(3)
        elif "progress" in action:
            entry["result"] = call(binary, root, "markview_cockpit_report_progress", dict(action["progress"], ticket=ticket))
        elif "complete" in action:
            body = dict(action["complete"], ticket=ticket)
            body.setdefault("build", "")
            entry["result"] = call(binary, root, "markview_cockpit_complete_step", body)
        else:
            entry["result"] = {"note": action.get("note", "")}
        log(entry)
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
